--!strict
--!native
--!optimize 2

-- Vector path made of lines, quadratic and cubic curves.
local Hash = require("./Hash")

local MOVE, LINE, QUAD, CUBIC, CLOSE = 1, 2, 3, 4, 5
local KAPPA = 0.5522847498307936

local Path = {}
Path.__index = Path

export type Path = typeof(setmetatable(
	{} :: {
		verbs: { number },
		coords: { number },
		evenOdd: boolean,
		version: number,
		startX: number,
		startY: number,
		lastX: number,
		lastY: number,
		hashVersion: number,
		hash1: number,
		hash2: number,
		boundsVersion: number,
		minX: number,
		minY: number,
		maxX: number,
		maxY: number,
	},
	Path
))

function Path.new(): Path
	return setmetatable({
		verbs = {},
		coords = {},
		evenOdd = false,
		version = 0,
		startX = 0,
		startY = 0,
		lastX = 0,
		lastY = 0,
		hashVersion = -1,
		hash1 = 0,
		hash2 = 0,
		boundsVersion = -1,
		minX = 0,
		minY = 0,
		maxX = 0,
		maxY = 0,
	}, Path)
end

function Path.reset(self: Path): Path
	table.clear(self.verbs)
	table.clear(self.coords)
	self.version += 1
	self.startX, self.startY, self.lastX, self.lastY = 0, 0, 0, 0
	return self
end

function Path.setEvenOdd(self: Path, evenOdd: boolean): Path
	self.evenOdd = evenOdd
	self.version += 1
	return self
end

function Path.moveTo(self: Path, x: number, y: number): Path
	local coords, n = self.coords, #self.coords
	table.insert(self.verbs, MOVE)
	coords[n + 1], coords[n + 2] = x, y
	self.startX, self.startY, self.lastX, self.lastY = x, y, x, y
	self.version += 1
	return self
end

function Path.lineTo(self: Path, x: number, y: number): Path
	if #self.verbs == 0 then
		return self:moveTo(x, y)
	end
	local coords, n = self.coords, #self.coords
	table.insert(self.verbs, LINE)
	coords[n + 1], coords[n + 2] = x, y
	self.lastX, self.lastY = x, y
	self.version += 1
	return self
end

function Path.quadTo(self: Path, cx: number, cy: number, x: number, y: number): Path
	if #self.verbs == 0 then
		self:moveTo(cx, cy)
	end
	local coords, n = self.coords, #self.coords
	table.insert(self.verbs, QUAD)
	coords[n + 1], coords[n + 2], coords[n + 3], coords[n + 4] = cx, cy, x, y
	self.lastX, self.lastY = x, y
	self.version += 1
	return self
end

function Path.cubicTo(self: Path, ax: number, ay: number, bx: number, by: number, x: number, y: number): Path
	if #self.verbs == 0 then
		self:moveTo(ax, ay)
	end
	local coords, n = self.coords, #self.coords
	table.insert(self.verbs, CUBIC)
	coords[n + 1], coords[n + 2], coords[n + 3], coords[n + 4], coords[n + 5], coords[n + 6] = ax, ay, bx, by, x, y
	self.lastX, self.lastY = x, y
	self.version += 1
	return self
end

function Path.close(self: Path): Path
	if #self.verbs > 0 and self.verbs[#self.verbs] ~= CLOSE then
		table.insert(self.verbs, CLOSE)
		self.lastX, self.lastY = self.startX, self.startY
		self.version += 1
	end
	return self
end

-- Elliptical arc in radians, clockwise for a positive sweep (y points down).
function Path.arc(
	self: Path,
	cx: number,
	cy: number,
	rx: number,
	ry: number,
	start: number,
	sweep: number,
	rotation: number?
): Path
	local cosR, sinR = math.cos(rotation or 0), math.sin(rotation or 0)
	local steps = math.max(1, math.ceil(math.abs(sweep) / (math.pi / 2) - 1e-9))
	local delta = sweep / steps
	local k = 4 / 3 * math.tan(delta / 4)

	local function place(ux: number, uy: number): (number, number)
		local x, y = ux * rx, uy * ry
		return cx + x * cosR - y * sinR, cy + x * sinR + y * cosR
	end

	local angle = start
	local x0, y0 = place(math.cos(angle), math.sin(angle))
	if #self.verbs == 0 or self.verbs[#self.verbs] == CLOSE then
		self:moveTo(x0, y0)
	elseif math.abs(x0 - self.lastX) + math.abs(y0 - self.lastY) > 1e-6 then
		self:lineTo(x0, y0)
	end
	for _ = 1, steps do
		local c0, s0 = math.cos(angle), math.sin(angle)
		angle += delta
		local c1, s1 = math.cos(angle), math.sin(angle)
		local ax, ay = place(c0 - k * s0, s0 + k * c0)
		local bx, by = place(c1 + k * s1, s1 - k * c1)
		local x, y = place(c1, s1)
		self:cubicTo(ax, ay, bx, by, x, y)
	end
	return self
end

function Path.addRect(self: Path, x: number, y: number, width: number, height: number): Path
	return self:moveTo(x, y):lineTo(x + width, y):lineTo(x + width, y + height):lineTo(x, y + height):close()
end

-- `radius` is one number, or { topLeft, topRight, bottomRight, bottomLeft }.
function Path.addRoundRect(
	self: Path,
	x: number,
	y: number,
	width: number,
	height: number,
	radius: number | { number }
): Path
	local limit = math.min(width, height) / 2
	local tl, tr, br, bl
	if type(radius) == "table" then
		tl, tr, br, bl = radius[1], radius[2], radius[3], radius[4]
	else
		tl, tr, br, bl = radius, radius, radius, radius
	end
	tl, tr, br, bl = math.min(tl, limit), math.min(tr, limit), math.min(br, limit), math.min(bl, limit)
	local k = 1 - KAPPA
	local right, bottom = x + width, y + height
	self:moveTo(x + tl, y):lineTo(right - tr, y)
	self:cubicTo(right - tr * k, y, right, y + tr * k, right, y + tr):lineTo(right, bottom - br)
	self:cubicTo(right, bottom - br * k, right - br * k, bottom, right - br, bottom):lineTo(x + bl, bottom)
	self:cubicTo(x + bl * k, bottom, x, bottom - bl * k, x, bottom - bl):lineTo(x, y + tl)
	return self:cubicTo(x, y + tl * k, x + tl * k, y, x + tl, y):close()
end

function Path.addOval(self: Path, cx: number, cy: number, rx: number, ry: number): Path
	return self:moveTo(cx + rx, cy):arc(cx, cy, rx, ry, 0, 2 * math.pi):close()
end

function Path.addCircle(self: Path, cx: number, cy: number, radius: number): Path
	return self:addOval(cx, cy, radius, radius)
end

-- Flat list of x, y pairs.
function Path.addPolygon(self: Path, points: { number }, open: boolean?): Path
	self:moveTo(points[1], points[2])
	for i = 3, #points, 2 do
		self:lineTo(points[i], points[i + 1])
	end
	return if open then self else self:close()
end

local function svgArc(
	path: Path,
	rx: number,
	ry: number,
	degrees: number,
	largeArc: boolean,
	sweepFlag: boolean,
	x: number,
	y: number
)
	local x0, y0 = path.lastX, path.lastY
	rx, ry = math.abs(rx), math.abs(ry)
	if rx == 0 or ry == 0 then
		path:lineTo(x, y)
		return
	end
	-- Endpoint to centre conversion, SVG 1.1 appendix F.6.
	local phi = math.rad(degrees)
	local cosP, sinP = math.cos(phi), math.sin(phi)
	local hx, hy = (x0 - x) / 2, (y0 - y) / 2
	local ux, uy = cosP * hx + sinP * hy, cosP * hy - sinP * hx
	local grow = ux * ux / (rx * rx) + uy * uy / (ry * ry)
	if grow > 1 then
		rx *= math.sqrt(grow)
		ry *= math.sqrt(grow)
	end
	local denominator = rx * rx * uy * uy + ry * ry * ux * ux
	if denominator == 0 then
		return
	end
	local factor = math.sqrt(math.max(0, rx * rx * ry * ry / denominator - 1))
	if largeArc == sweepFlag then
		factor = -factor
	end
	local cxp, cyp = factor * rx * uy / ry, -factor * ry * ux / rx
	local start = math.atan2((uy - cyp) / ry, (ux - cxp) / rx)
	local sweep = math.atan2((-uy - cyp) / ry, (-ux - cxp) / rx) - start
	if sweepFlag and sweep < 0 then
		sweep += 2 * math.pi
	elseif not sweepFlag and sweep > 0 then
		sweep -= 2 * math.pi
	end
	path:arc(
		cosP * cxp - sinP * cyp + (x0 + x) / 2,
		sinP * cxp + cosP * cyp + (y0 + y) / 2,
		rx,
		ry,
		start,
		sweep,
		phi
	)
end

local SVG_ARGUMENTS = { M = 2, L = 2, H = 1, V = 1, C = 6, S = 4, Q = 4, T = 2, A = 7, Z = 0 }

-- Parses an SVG path string ("M0 0 L10 10 Z").
function Path.fromSVG(data: string): Path
	local path = Path.new()
	local position, length = 1, #data
	local controlX, controlY, previous = 0, 0, ""

	local function number(): number?
		local _, stop, text = string.find(data, "^[%s,]*([+-]?%d*%.?%d*[eE][+-]?%d+)", position)
		if not text then
			_, stop, text = string.find(data, "^[%s,]*([+-]?%d*%.?%d*)", position)
		end
		local value = tonumber(text)
		if value then
			position = stop :: number + 1
		end
		return value
	end
	-- Arc flags may be written without separators ("a1 1 0 01 5 5").
	local function flag(): number?
		local _, stop, text = string.find(data, "^[%s,]*([01])", position)
		if text then
			position = stop :: number + 1
		end
		return tonumber(text)
	end

	local command = ""
	while true do
		position = string.find(data, "[^%s,]", position) or length + 1
		if position > length then
			break
		end
		local letter = string.match(data, "^%a", position)
		if letter then
			command = letter
			position += 1
		end
		local upper = string.upper(command)
		local count = SVG_ARGUMENTS[upper]
		if not count or (not letter and count == 0) then
			error(string.format("Path.fromSVG: unexpected %q at character %d", string.sub(data, position, position), position), 2)
		end

		local a: { number } = {}
		for i = 1, count do
			local value = if upper == "A" and (i == 4 or i == 5) then flag() else number()
			if not value then
				error(string.format("Path.fromSVG: expected a number at character %d", position), 2)
			end
			a[i] = value
		end
		local ox, oy = 0, 0
		if command ~= upper then
			ox, oy = path.lastX, path.lastY
		end

		if upper == "M" then
			path:moveTo(ox + a[1], oy + a[2])
			command = if command == "m" then "l" else "L"
		elseif upper == "L" then
			path:lineTo(ox + a[1], oy + a[2])
		elseif upper == "H" then
			path:lineTo(ox + a[1], path.lastY)
		elseif upper == "V" then
			path:lineTo(path.lastX, oy + a[1])
		elseif upper == "C" then
			controlX, controlY = ox + a[3], oy + a[4]
			path:cubicTo(ox + a[1], oy + a[2], controlX, controlY, ox + a[5], oy + a[6])
		elseif upper == "S" then
			local ax, ay = path.lastX, path.lastY
			if previous == "C" or previous == "S" then
				ax, ay = 2 * ax - controlX, 2 * ay - controlY
			end
			controlX, controlY = ox + a[1], oy + a[2]
			path:cubicTo(ax, ay, controlX, controlY, ox + a[3], oy + a[4])
		elseif upper == "Q" then
			controlX, controlY = ox + a[1], oy + a[2]
			path:quadTo(controlX, controlY, ox + a[3], oy + a[4])
		elseif upper == "T" then
			if previous == "Q" or previous == "T" then
				controlX, controlY = 2 * path.lastX - controlX, 2 * path.lastY - controlY
			else
				controlX, controlY = path.lastX, path.lastY
			end
			path:quadTo(controlX, controlY, ox + a[1], oy + a[2])
		elseif upper == "A" then
			svgArc(path, a[1], a[2], a[3], a[4] ~= 0, a[5] ~= 0, ox + a[6], oy + a[7])
		else
			path:close()
		end
		previous = upper
	end
	return path
end

-- Identifies the path by its contents, so rebuilding the same path every frame stays cheap.
function Path.hash(self: Path): (number, number)
	if self.hashVersion ~= self.version then
		local h1, h2 = Hash.mix(Hash.SEED1, Hash.SEED2, if self.evenOdd then 1 else 0)
		for _, verb in self.verbs do
			h1, h2 = Hash.mix(h1, h2, verb)
		end
		for _, value in self.coords do
			h1, h2 = Hash.mix(h1, h2, value)
		end
		self.hash1, self.hash2 = h1, h2
		self.hashVersion = self.version
	end
	return self.hash1, self.hash2
end

-- Bounds of the control polygon: always contains the path, tight for lines.
function Path.bounds(self: Path): (number, number, number, number)
	if self.boundsVersion ~= self.version then
		local coords = self.coords
		local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
		for i = 1, #coords, 2 do
			local x, y = coords[i], coords[i + 1]
			minX = if x < minX then x else minX
			maxX = if x > maxX then x else maxX
			minY = if y < minY then y else minY
			maxY = if y > maxY then y else maxY
		end
		if minX > maxX then
			minX, minY, maxX, maxY = 0, 0, 0, 0
		end
		self.minX, self.minY, self.maxX, self.maxY = minX, minY, maxX, maxY
		self.boundsVersion = self.version
	end
	return self.minX, self.minY, self.maxX, self.maxY
end

-- Maps the path through x' = a*x + c*y + e, y' = b*x + d*y + f and flattens curves to within
-- `tolerance` output units. Returns flat points, contour ends, and which contours were closed.
function Path.flatten(
	self: Path,
	a: number,
	b: number,
	c: number,
	d: number,
	e: number,
	f: number,
	tolerance: number
): ({ number }, { number }, { boolean })
	local points: { number }, ends: { number }, closed: { boolean } = {}, {}, {}
	local coords = self.coords
	local n, contourStart = 0, 1
	local px, py = 0, 0
	local at = 1

	local function finish(isClosed: boolean)
		if n - contourStart + 1 >= 4 then
			table.insert(ends, n - 1)
			table.insert(closed, isClosed)
		else
			n = contourStart - 1
		end
		contourStart = n + 1
	end

	local pendingX, pendingY, pending = 0, 0, false
	local function begin()
		if pending then
			points[n + 1], points[n + 2] = pendingX, pendingY
			n += 2
			pending = false
		end
	end

	for _, verb in self.verbs do
		if verb == MOVE then
			finish(false)
			local x, y = coords[at], coords[at + 1]
			at += 2
			px, py = a * x + c * y + e, b * x + d * y + f
			pendingX, pendingY, pending = px, py, true
		elseif verb == LINE then
			begin()
			local x, y = coords[at], coords[at + 1]
			at += 2
			px, py = a * x + c * y + e, b * x + d * y + f
			points[n + 1], points[n + 2] = px, py
			n += 2
		elseif verb == QUAD then
			begin()
			local x1, y1, x2, y2 = coords[at], coords[at + 1], coords[at + 2], coords[at + 3]
			at += 4
			local cx, cy = a * x1 + c * y1 + e, b * x1 + d * y1 + f
			local qx, qy = a * x2 + c * y2 + e, b * x2 + d * y2 + f
			local bendX, bendY = px - 2 * cx + qx, py - 2 * cy + qy
			local steps = math.max(1, math.ceil(math.sqrt(math.sqrt(bendX * bendX + bendY * bendY) / (4 * tolerance))))
			for i = 1, steps do
				local t = i / steps
				local u = 1 - t
				points[n + 1] = u * u * px + 2 * u * t * cx + t * t * qx
				points[n + 2] = u * u * py + 2 * u * t * cy + t * t * qy
				n += 2
			end
			px, py = qx, qy
		elseif verb == CUBIC then
			begin()
			local x1, y1, x2, y2, x3, y3 =
				coords[at], coords[at + 1], coords[at + 2], coords[at + 3], coords[at + 4], coords[at + 5]
			at += 6
			local ax, ay = a * x1 + c * y1 + e, b * x1 + d * y1 + f
			local bx, by = a * x2 + c * y2 + e, b * x2 + d * y2 + f
			local qx, qy = a * x3 + c * y3 + e, b * x3 + d * y3 + f
			local ux, uy = px - 2 * ax + bx, py - 2 * ay + by
			local vx, vy = ax - 2 * bx + qx, ay - 2 * by + qy
			local bend = math.sqrt(math.max(ux * ux + uy * uy, vx * vx + vy * vy))
			local steps = math.max(1, math.ceil(math.sqrt(0.75 * bend / tolerance)))
			for i = 1, steps do
				local t = i / steps
				local u = 1 - t
				local w0, w1, w2, w3 = u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t
				points[n + 1] = w0 * px + w1 * ax + w2 * bx + w3 * qx
				points[n + 2] = w0 * py + w1 * ay + w2 * by + w3 * qy
				n += 2
			end
			px, py = qx, qy
		else
			begin()
			px, py = points[contourStart] or px, points[contourStart + 1] or py
			finish(true)
			-- Drawing may continue from the start point after a close.
			pendingX, pendingY, pending = px, py, true
		end
	end
	finish(false)
	for i = #points, n + 1, -1 do
		points[i] = nil
	end
	return points, ends, closed
end

return Path
