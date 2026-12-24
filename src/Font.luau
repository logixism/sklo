--!strict
--!native
--!optimize 2

-- Outline font produced by tools/build_font.py. Glyphs are rasterized on demand at the exact pixel
-- size and cached; kerning stays in the packed buffer and is found by binary search.
local EncodingService = game:GetService("EncodingService")

local Cache = require("./Cache")
local Hash = require("./Hash")
local Rasterizer = require("./Rasterizer")

local HEADER, GLYPH, KERN = 18, 10, 6
local MAX_LAYOUTS = 2048

export type Layout = {
	id: number,
	glyphs: { number },
	-- Pen position of each glyph and total advance, in font units.
	positions: { number },
	width: number,
}

local Font = {}
Font.__index = Font

export type Font = typeof(setmetatable(
	{} :: {
		id: number,
		data: buffer,
		unitsPerEm: number,
		ascent: number,
		descent: number,
		lineGap: number,
		top: number,
		bottom: number,
		kernCount: number,
		kernBase: number,
		outlineBase: number,
		glyphOf: { [number]: number },
		layouts: { [string]: Layout },
		layoutCount: number,
	},
	Font
))

-- `packed` is the string returned by a generated font module.
function Font.load(packed: string): Font
	local data = EncodingService:DecompressBuffer(
		EncodingService:Base64Decode(buffer.fromstring(packed)),
		Enum.CompressionAlgorithm.Zstd
	)
	local glyphCount = buffer.readu16(data, 12)
	local kernCount = buffer.readu32(data, 14)
	local glyphOf: { [number]: number } = {}
	for i = 0, glyphCount - 1 do
		glyphOf[buffer.readu32(data, HEADER + i * GLYPH)] = i
	end
	return setmetatable({
		id = Cache.nextId(),
		data = data,
		unitsPerEm = buffer.readu16(data, 0),
		ascent = buffer.readi16(data, 2),
		descent = buffer.readi16(data, 4),
		lineGap = buffer.readi16(data, 6),
		top = buffer.readi16(data, 8),
		bottom = buffer.readi16(data, 10),
		kernCount = kernCount,
		kernBase = HEADER + glyphCount * GLYPH,
		outlineBase = HEADER + glyphCount * GLYPH + kernCount * KERN,
		glyphOf = glyphOf,
		layouts = {},
		layoutCount = 0,
	}, Font)
end

local function kerning(self: Font, left: number, right: number): number
	local data, base = self.data, self.kernBase
	local wanted = left * 65536 + right
	local low, high = 0, self.kernCount - 1
	while low <= high do
		local middle = (low + high) // 2
		local at = base + middle * KERN
		local pair = buffer.readu16(data, at) * 65536 + buffer.readu16(data, at + 2)
		if pair == wanted then
			return buffer.readi16(data, at + 4)
		elseif pair < wanted then
			low = middle + 1
		else
			high = middle - 1
		end
	end
	return 0
end

function Font.layout(self: Font, text: string): Layout
	local known = self.layouts[text]
	if known then
		return known
	end
	local glyphs: { number }, positions: { number } = {}, {}
	local pen, previous = 0, nil :: number?
	for _, code in utf8.codes(text) do
		local glyph = self.glyphOf[code] or 0
		if previous then
			pen += kerning(self, previous, glyph)
		end
		table.insert(glyphs, glyph)
		table.insert(positions, pen)
		pen += buffer.readu16(self.data, HEADER + glyph * GLYPH + 4)
		previous = glyph
	end
	if self.layoutCount >= MAX_LAYOUTS then
		table.clear(self.layouts)
		self.layoutCount = 0
	end
	local layout = { id = Cache.nextId(), glyphs = glyphs, positions = positions, width = pen }
	self.layouts[text] = layout
	self.layoutCount += 1
	return layout
end

-- Width in pixels at the given size.
function Font.measure(self: Font, text: string, size: number): number
	return self:layout(text).width * size / self.unitsPerEm
end

-- Ascent above the baseline, descent below it, and the recommended line height, all positive.
function Font.metrics(self: Font, size: number): (number, number, number)
	local unit = size / self.unitsPerEm
	return self.ascent * unit, -self.descent * unit, (self.ascent - self.descent + self.lineGap) * unit
end

-- Greedy word wrap. Explicit newlines are kept.
function Font.wrap(self: Font, text: string, size: number, width: number): { string }
	local lines: { string } = {}
	for _, paragraph in string.split(text, "\n") do
		local line = ""
		for word in string.gmatch(paragraph, "%S+") do
			local candidate = if line == "" then word else line .. " " .. word
			if line ~= "" and self:measure(candidate, size) > width then
				table.insert(lines, line)
				line = word
			else
				line = candidate
			end
		end
		table.insert(lines, line)
	end
	return lines
end

-- Appends one glyph's flattened outline, mapped through (a, b, c, d, e, f) from font units with y up.
local function appendOutline(
	self: Font,
	glyph: number,
	a: number,
	b: number,
	c: number,
	d: number,
	e: number,
	f: number,
	points: { number },
	ends: { number }
)
	local data = self.data
	local readi16 = buffer.readi16
	local at = self.outlineBase + buffer.readu32(data, HEADER + glyph * GLYPH + 6)
	local contours = buffer.readu8(data, at)
	at += 1
	local n = #points
	for _ = 1, contours do
		local count = buffer.readu16(data, at)
		at += 2
		local base = at
		at += count * 4

		local function read(i: number): (number, number, boolean)
			local o = base + i % count * 4
			local packedX = readi16(data, o)
			local x, y = packedX // 2, readi16(data, o + 2)
			return a * x - c * y + e, b * x - d * y + f, packedX % 2 == 1
		end

		-- Start on the curve: at an on-curve point, or midway between two control points.
		local startIndex = 0
		local px, py, on = read(0)
		if not on then
			local qx, qy, nextOn = read(count - 1)
			if nextOn then
				px, py, startIndex = qx, qy, count - 1
			else
				px, py, startIndex = (px + qx) / 2, (py + qy) / 2, -1
			end
		end
		points[n + 1], points[n + 2] = px, py
		n += 2
		local cx, cy, hasControl = 0, 0, false
		local startX, startY = px, py

		local function curveTo(qx: number, qy: number)
			local bendX, bendY = px - 2 * cx + qx, py - 2 * cy + qy
			-- Quarter-pixel flatness is invisible at glyph sizes once coverage is exact.
			local steps = math.clamp(math.ceil(math.sqrt(math.sqrt(bendX * bendX + bendY * bendY) * 2)), 1, 24)
			for i = 1, steps do
				local t = i / steps
				local u = 1 - t
				points[n + 1] = u * u * px + 2 * u * t * cx + t * t * qx
				points[n + 2] = u * u * py + 2 * u * t * cy + t * t * qy
				n += 2
			end
			px, py = qx, qy
		end

		for i = 1, if startIndex == -1 then count else count - 1 do
			local x, y, isOn = read(startIndex + i)
			if isOn then
				if hasControl then
					curveTo(x, y)
					hasControl = false
				else
					points[n + 1], points[n + 2] = x, y
					n += 2
					px, py = x, y
				end
			else
				if hasControl then
					curveTo((cx + x) / 2, (cy + y) / 2)
				end
				cx, cy, hasControl = x, y, true
			end
		end
		if hasControl then
			curveTo(startX, startY)
		end
		table.insert(ends, n - 1)
	end
end

-- Outline of a whole run through an arbitrary matrix, for skewed or stroked text.
function Font.outline(
	self: Font,
	layout: Layout,
	size: number,
	a: number,
	b: number,
	c: number,
	d: number,
	e: number,
	f: number
): ({ number }, { number })
	local points: { number }, ends: { number } = {}, {}
	local unit = size / self.unitsPerEm
	for i, glyph in layout.glyphs do
		local x = layout.positions[i] * unit
		appendOutline(self, glyph, a * unit, b * unit, c * unit, d * unit, a * x + e, b * x + f, points, ends)
	end
	return points, ends
end

-- Coverage of one glyph at `size` pixels per em, shifted right by `phase` pixels.
-- Returns nil for blank glyphs. The texture origin is relative to the pen position.
function Font.glyph(self: Font, glyph: number, size: number, phase: number): Cache.Texture?
	local h1, h2 = Hash.mix(Hash.SEED1, Hash.SEED2, self.id)
	h1, h2 = Hash.mix(h1, h2, glyph)
	h1, h2 = Hash.mix(h1, h2, size * 64)
	h1, h2 = Hash.mix(h1, h2, phase)
	local key = Hash.key(h1, h2)
	local cached = Cache.get(key, true)
	if cached then
		return cached
	end
	if buffer.readu8(self.data, self.outlineBase + buffer.readu32(self.data, HEADER + glyph * GLYPH + 6)) == 0 then
		return nil
	end
	local points: { number }, ends: { number } = {}, {}
	local unit = size / self.unitsPerEm
	appendOutline(self, glyph, unit, 0, 0, unit, phase, 0, points, ends)
	local minX: number, minY: number, maxX: number, maxY: number = math.huge, math.huge, -math.huge, -math.huge
	for i = 1, #points, 2 do
		minX = math.min(minX, points[i])
		maxX = math.max(maxX, points[i])
		minY = math.min(minY, points[i + 1])
		maxY = math.max(maxY, points[i + 1])
	end
	local x0, y0 = math.floor(minX), math.floor(minY)
	local width, height = math.max(1, math.ceil(maxX) - x0), math.max(1, math.ceil(maxY) - y0)
	local image = Cache.createImage(width, height)
	image:WritePixelsBuffer(
		Vector2.zero,
		Vector2.new(width, height),
		Rasterizer.fill(points, ends, x0, y0, width, height, false)
	)
	return Cache.put(key, image, width, height, x0, y0, true)
end

return Font
