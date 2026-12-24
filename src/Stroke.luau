--!strict
--!native
--!optimize 2

-- Turns polylines into fillable outlines. Every segment, join and cap becomes its own polygon with
-- the same winding direction; the rasterizer clamps the summed winding, which unions them.
local Stroke = {}

export type Join = "miter" | "round" | "bevel"
export type Cap = "butt" | "round" | "square"

local function splitDashes(
	points: { number },
	ends: { number },
	closed: { boolean },
	dash: { number },
	phase: number
): ({ number }, { number }, { boolean })
	local total = 0
	for _, length in dash do
		total += length
	end
	if total <= 0 then
		return points, ends, closed
	end

	local out: { number }, outEnds: { number }, outClosed: { boolean } = {}, {}, {}
	local first = 1
	for contour, last in ends do
		local index, remaining = 1, phase % total
		while remaining >= dash[index] do
			remaining -= dash[index]
			index = index % #dash + 1
		end
		remaining = dash[index] - remaining
		-- Odd-length patterns alternate on and off each time they repeat.
		local on = index % 2 == 1
		local start = #out + 1

		local px, py = points[first], points[first + 1]
		if on then
			table.insert(out, px)
			table.insert(out, py)
		end
		local stop = if closed[contour] then last + 2 else last
		for i = first + 2, stop, 2 do
			local j = if i > last then first else i
			local qx, qy = points[j], points[j + 1]
			local dx, dy = qx - px, qy - py
			local length = math.sqrt(dx * dx + dy * dy)
			local travelled = 0
			while length - travelled > remaining do
				travelled += remaining
				local t = travelled / length
				table.insert(out, px + dx * t)
				table.insert(out, py + dy * t)
				if on then
					table.insert(outEnds, #out - 1)
					table.insert(outClosed, false)
				end
				start = if on then #out + 1 else #out - 1
				on = not on
				index = index % #dash + 1
				remaining = math.max(dash[index], 1e-4)
			end
			remaining -= length - travelled
			if on then
				table.insert(out, qx)
				table.insert(out, qy)
			end
			px, py = qx, qy
		end
		if on and #out - start + 1 >= 4 then
			table.insert(outEnds, #out - 1)
			table.insert(outClosed, false)
		else
			for i = #out, start, -1 do
				out[i] = nil
			end
		end
		first = last + 2
	end
	return out, outEnds, outClosed
end

function Stroke.outline(
	points: { number },
	ends: { number },
	closed: { boolean },
	width: number,
	join: Join,
	cap: Cap,
	miterLimit: number,
	tolerance: number,
	dash: { number }?,
	dashPhase: number?
): ({ number }, { number })
	if dash and #dash > 0 then
		points, ends, closed = splitDashes(points, ends, closed, dash, dashPhase or 0)
	end

	local out: { number }, outEnds: { number } = {}, {}
	local half = width / 2
	local n = 0
	local arcStep = 2 * math.acos(math.clamp(1 - tolerance / math.max(half, tolerance), -1, 1))

	local function push(x: number, y: number)
		out[n + 1], out[n + 2] = x, y
		n += 2
	end
	local function seal()
		table.insert(outEnds, n - 1)
	end

	-- Fan from (ax, ay) to (bx, by), both offsets of length `half` around (x, y).
	local function roundFan(x: number, y: number, ax: number, ay: number, bx: number, by: number)
		local start = math.atan2(ay, ax)
		local sweep = math.atan2(ax * by - ay * bx, ax * bx + ay * by)
		if sweep < 0 then
			-- A full reversal may round to -pi; the fan must still wind positively.
			sweep += 2 * math.pi
		end
		push(x, y)
		push(x + ax, y + ay)
		local steps = math.ceil(math.abs(sweep) / arcStep)
		for i = 1, steps - 1 do
			local angle = start + sweep * i / steps
			push(x + math.cos(angle) * half, y + math.sin(angle) * half)
		end
		push(x + bx, y + by)
		seal()
	end

	local function joinAt(x: number, y: number, ux: number, uy: number, vx: number, vy: number)
		local cross = ux * vy - uy * vx
		local dot = ux * vx + uy * vy
		if math.abs(cross) < 1e-9 and dot > 0 then
			return
		end
		-- The gap opens on the outside of the turn. Offsets are ordered to keep positive winding.
		local side = if cross > 0 then half else -half
		local ax, ay = uy * side, -ux * side
		local bx, by = vy * side, -vx * side
		if cross <= 0 then
			ax, ay, bx, by = bx, by, ax, ay
		end
		if join == "round" then
			roundFan(x, y, ax, ay, bx, by)
			return
		end
		push(x, y)
		push(x + ax, y + ay)
		if join == "miter" then
			-- Miter length over stroke width is 1 / sin(theta / 2) = sqrt(2 / (1 + dot)).
			local ratio = 2 / math.max(1 + dot, 1e-9)
			if ratio <= miterLimit * miterLimit then
				push(x + (ax + bx) * ratio / 2, y + (ay + by) * ratio / 2)
			end
		end
		push(x + bx, y + by)
		seal()
	end

	local function capAt(x: number, y: number, ux: number, uy: number)
		-- (ux, uy) points out of the line.
		local nx, ny = uy * half, -ux * half
		if cap == "round" then
			roundFan(x, y, nx, ny, ux * half, uy * half)
			roundFan(x, y, ux * half, uy * half, -nx, -ny)
		elseif cap == "square" then
			local ex, ey = ux * half, uy * half
			push(x + nx, y + ny)
			push(x + nx + ex, y + ny + ey)
			push(x - nx + ex, y - ny + ey)
			push(x - nx, y - ny)
			seal()
		end
	end

	-- Both sides of a run of segments. The second side is added backwards when the run ends, which
	-- makes one long polygon out of a smooth curve.
	local back: { number } = {}
	local pending = 0
	local function pair(x: number, y: number, ox: number, oy: number)
		push(x + ox, y + oy)
		back[pending + 1], back[pending + 2] = x - ox, y - oy
		pending += 2
	end
	local function finishRun()
		for i = pending - 1, 1, -2 do
			push(back[i], back[i + 1])
		end
		pending = 0
		seal()
	end

	local first = 1
	for contour, last in ends do
		local isClosed = closed[contour]
		local px, py = points[first], points[first + 1]
		local firstUx: number?, firstUy: number, lastUx: number?, lastUy: number = nil, 0, nil, 0
		local lastLength = 0
		local stop = if isClosed then last + 2 else last
		for i = first + 2, stop, 2 do
			local j = if i > last then first else i
			local qx, qy = points[j], points[j + 1]
			local dx, dy = qx - px, qy - py
			local length = math.sqrt(dx * dx + dy * dy)
			if length > 1e-6 then
				local ux, uy = dx / length, dy / length
				if lastUx then
					local dot = lastUx * ux + lastUy * uy
					local bend = math.abs(lastUx * uy - lastUy * ux) / math.max(1 + dot, 1e-9)
					-- A gentle turn just shares its two corner points, as long as the inner one stays
					-- within both segments and the outer one matches the requested join.
					local cut = half * bend
					if
						dot > 0.5
						and cut < math.min(length, lastLength) / 2
						and (cut * bend / 2 < tolerance or (join == "miter" and 2 / (1 + dot) <= miterLimit * miterLimit))
					then
						local scale = half / (1 + dot)
						pair(px, py, (lastUy + uy) * scale, -(lastUx + ux) * scale)
					else
						pair(px, py, lastUy * half, -lastUx * half)
						finishRun()
						joinAt(px, py, lastUx, lastUy, ux, uy)
						pair(px, py, uy * half, -ux * half)
					end
				else
					firstUx, firstUy = ux, uy
					pair(px, py, uy * half, -ux * half)
				end
				lastUx, lastUy, lastLength = ux, uy, length
				px, py = qx, qy
			end
		end
		if lastUx then
			pair(px, py, lastUy * half, (lastUx :: number) * -half)
			finishRun()
		end
		if firstUx then
			if isClosed then
				joinAt(px, py, lastUx, lastUy, firstUx, firstUy)
			elseif cap ~= "butt" then
				capAt(points[first], points[first + 1], -(firstUx :: number), -firstUy)
				capAt(px, py, lastUx, lastUy)
			end
		elseif cap == "round" then
			-- A zero-length round-capped line is a dot.
			capAt(px, py, 1, 0)
			capAt(px, py, -1, 0)
		end
		first = last + 2
	end
	return out, outEnds
end

return Stroke
