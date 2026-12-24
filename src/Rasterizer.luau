--!strict
--!native
--!optimize 2

-- Converts closed polygons into an anti-aliased coverage mask.
-- Each edge adds its exact signed area to an accumulation buffer; a running sum along each row
-- is then the winding-weighted coverage. Only touched 16-pixel blocks are visited, and constant
-- runs are filled with buffer.fill, so cost follows the outline length rather than the area.
local Rasterizer = {}

local BLOCK = 16

local cells = buffer.create(0)
local touched = buffer.create(0)

local function reserve(cellBytes: number, blockBytes: number)
	if buffer.len(cells) < cellBytes then
		cells = buffer.create(cellBytes)
	end
	if buffer.len(touched) < blockBytes then
		touched = buffer.create(blockBytes)
	end
end

local function accumulate(points: { number }, ends: { number }, originX: number, originY: number, width: number, height: number)
	local cells, touched = cells, touched
	local readf32, writef32, writeu8 = buffer.readf32, buffer.writef32, buffer.writeu8
	local stride = (width + 2) * 4
	local blocks = (width + 2 + BLOCK - 1) // BLOCK

	local first = 1
	for _, last in ends do
		local px, py = points[last] - originX, points[last + 1] - originY
		for i = first, last, 2 do
			local qx, qy = points[i] - originX, points[i + 1] - originY
			if py ~= qy and (py > 0 or qy > 0) and (py < height or qy < height) then
				local direction, x, y0, y1
				if py < qy then
					direction, x, y0, y1 = 1, px, py, qy
				else
					direction, x, y0, y1 = -1, qx, qy, py
				end
				local slope = (qx - px) / (qy - py)
				if y0 < 0 then
					x -= y0 * slope
					y0 = 0
				end
				if y1 > height then
					y1 = height
				end

				for row = y0 // 1, math.ceil(y1) - 1 do
					local top = if row > y0 then row else y0
					local bottom = if row + 1 < y1 then row + 1 else y1
					local dy = bottom - top
					local nextX = x + slope * dy
					local d = dy * direction

					local xa, xb
					if x < nextX then
						xa, xb = x, nextX
					else
						xa, xb = nextX, x
					end
					xa = if xa < 0 then 0 elseif xa > width then width else xa
					xb = if xb < 0 then 0 elseif xb > width then width else xb

					local cell = xa // 1
					local cellEnd = math.ceil(xb)
					local at = row * stride + cell * 4
					local block = row * blocks + cell // BLOCK
					writeu8(touched, block, 1)

					if cellEnd <= cell + 1 then
						local share = d * ((xa + xb) * 0.5 - cell)
						writef32(cells, at, readf32(cells, at) + d - share)
						writef32(cells, at + 4, readf32(cells, at + 4) + share)
						writeu8(touched, row * blocks + (cell + 1) // BLOCK, 1)
					else
						local s = d / (xb - xa)
						local enter = 1 - (xa - cell)
						local area = 0.5 * s * enter * enter
						writef32(cells, at, readf32(cells, at) + area)
						-- `covered` is the coverage already emitted; each cell stores the difference.
						local covered = area
						local height0 = s * enter
						for c = cell + 1, cellEnd - 2 do
							at += 4
							local value = height0 + 0.5 * s
							writef32(cells, at, readf32(cells, at) + value - covered)
							covered = value
							height0 += s
						end
						local leave = xb - (cellEnd - 1)
						local value = height0 + s * leave * (1 - 0.5 * leave)
						at += 4
						writef32(cells, at, readf32(cells, at) + value - covered)
						writef32(cells, at + 4, readf32(cells, at + 4) + d - value)
						for b = block + 1, row * blocks + cellEnd // BLOCK do
							writeu8(touched, b, 1)
						end
					end
					x = nextX
				end
			end
			px, py = qx, qy
		end
		first = last + 2
	end
end

local function resolve(width: number, height: number, evenOdd: boolean): buffer
	local cells, touched = cells, touched
	local readf32, writef32, readu8, writeu8 = buffer.readf32, buffer.writef32, buffer.readu8, buffer.writeu8
	local writeu32, fill = buffer.writeu32, buffer.fill
	local stride = (width + 2) * 4
	local blocks = (width + 2 + BLOCK - 1) // BLOCK
	local out = buffer.create(width * height * 4)

	for row = 0, height - 1 do
		local cellRow = row * stride
		local outRow = row * width * 4
		local blockRow = row * blocks
		local sum = 0
		local runStart, runValue = 0, 0

		for b = 0, blocks - 1 do
			if readu8(touched, blockRow + b) ~= 0 then
				writeu8(touched, blockRow + b, 0)
				local x0 = b * BLOCK
				local x1 = if x0 + BLOCK - 1 < width + 1 then x0 + BLOCK - 1 else width + 1
				for x = x0, x1 do
					local delta = readf32(cells, cellRow + x * 4)
					if delta ~= 0 then
						writef32(cells, cellRow + x * 4, 0)
						sum += delta
						if x < width then
							local coverage = if sum < 0 then -sum else sum
							if evenOdd then
								coverage %= 2
								if coverage > 1 then
									coverage = 2 - coverage
								end
							elseif coverage > 1 then
								coverage = 1
							end
							local value = (coverage * 255 + 0.5) // 1
							if value ~= runValue then
								if runValue == 255 then
									fill(out, outRow + runStart * 4, 255, (x - runStart) * 4)
								elseif runValue > 0 then
									local pixel = runValue * 16777216 + 16777215
									for o = outRow + runStart * 4, outRow + x * 4 - 4, 4 do
										writeu32(out, o, pixel)
									end
								end
								runStart, runValue = x, value
							end
						end
					end
				end
			end
		end

		if runValue == 255 then
			fill(out, outRow + runStart * 4, 255, (width - runStart) * 4)
		elseif runValue > 0 then
			local pixel = runValue * 16777216 + 16777215
			for o = outRow + runStart * 4, outRow + width * 4 - 4, 4 do
				writeu32(out, o, pixel)
			end
		end
	end
	return out
end

-- `points` is a flat x, y list; `ends[i]` is the index of the last x of contour i.
-- Returns width * height RGBA pixels, white with alpha set to coverage.
function Rasterizer.fill(
	points: { number },
	ends: { number },
	originX: number,
	originY: number,
	width: number,
	height: number,
	evenOdd: boolean
): buffer
	reserve((width + 2) * height * 4, ((width + 2 + BLOCK - 1) // BLOCK) * height)
	accumulate(points, ends, originX, originY, width, height)
	return resolve(width, height, evenOdd)
end

return Rasterizer
