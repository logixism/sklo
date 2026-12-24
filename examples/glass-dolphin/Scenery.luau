--!strict

-- Kharkiv, drawn once in white. Every picture is split into plates, one per ink, like a real print;
-- the plates are coloured when they are shown, so one drawing serves every time of day.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Look = require("./Look")
local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))

type Canvas = Sklo.Canvas
type Bitmap = Sklo.Bitmap
type Draw = (canvas: Canvas) -> ()

-- Walls, shaded sides, colour, and windows.
type Plates = { body: { Draw }, shade: { Draw }, accent: { Draw }, light: { Draw } }

local TILE = Look.TILE
local WHITE: Sklo.Paint = { color = Color3.new(1, 1, 1) }

local Scenery = {}

Scenery.CITY_HEIGHT = Look.CITY_HEIGHT
Scenery.FAR_HEIGHT = 170
Scenery.CLOUD_WIDTH, Scenery.CLOUD_HEIGHT = 1900, 300
Scenery.BED_HEIGHT = 250
-- Top of the embankment above the river.
Scenery.QUAY = 16

export type Textures = {
	body: Bitmap,
	shade: Bitmap,
	accent: Bitmap,
	light: Bitmap,
	far: Bitmap,
	-- The city for the shaders, see Look.
	codes: Bitmap,
	clouds: Bitmap,
	rain: Bitmap,
	disc: Bitmap,
	beds: { Bitmap },
}

local function rect(list: { Draw }, x: number, y: number, width: number, height: number)
	table.insert(list, function(canvas: Canvas)
		canvas:drawRect(x, y, width, height, WHITE)
	end)
end

local function shape(list: { Draw }, points: { number })
	local path = Sklo.Path.new():addPolygon(points)
	table.insert(list, function(canvas: Canvas)
		canvas:drawPath(path, WHITE)
	end)
end

local function line(list: { Draw }, x0: number, y0: number, x1: number, y1: number, width: number)
	table.insert(list, function(canvas: Canvas)
		canvas:drawLine(x0, y0, x1, y1, { style = "stroke", strokeWidth = width, color = WHITE.color })
	end)
end

local function disc(list: { Draw }, x: number, y: number, radius: number)
	table.insert(list, function(canvas: Canvas)
		canvas:drawCircle(x, y, radius, WHITE)
	end)
end

-- Half an onion or helmet dome standing on y.
local function dome(list: { Draw }, x: number, y: number, radius: number, height: number)
	local path = Sklo.Path.new():moveTo(x - radius, y):cubicTo(x - radius * 1.1, y - height * 0.8, x - radius * 0.35, y - height * 0.86, x, y - height * 1.18):cubicTo(x + radius * 0.35, y - height * 0.86, x + radius * 1.1, y - height * 0.8, x + radius, y):close()
	table.insert(list, function(canvas: Canvas)
		canvas:drawPath(path, WHITE)
	end)
end

local function cross(list: { Draw }, x: number, y: number, size: number)
	rect(list, x - 1, y - size, 2, size)
	rect(list, x - size * 0.28, y - size * 0.7, size * 0.56, 2)
end

-- A wall with its right side in shade.
local function block(p: Plates, x: number, y: number, width: number, height: number, shaded: number)
	rect(p.body, x, y - height, width, height)
	rect(p.shade, x + width - shaded, y - height, shaded, height)
end

-- Derzhprom, 1928: concrete towers in three groups, tied together by bridges high above the street.
local function derzhprom(p: Plates, x: number, y: number)
	local towers = {
		{ 0, 74, 98 }, { 74, 50, 146 }, { 124, 46, 118 },
		{ 226, 54, 158 }, { 280, 96, 212 }, { 376, 54, 158 },
		{ 486, 46, 118 }, { 532, 50, 146 }, { 582, 74, 98 },
	}
	for _, tower in towers do
		local left, width, height = x + tower[1], tower[2], tower[3]
		block(p, left, y, width, height, width * 0.3)
		-- Ribbon windows, broken only by thin mullions.
		local panes = math.floor((width * 0.7 - 8) / 9)
		for floor = 0, math.floor((height - 18) / 12) - 1 do
			for pane = 0, panes - 1 do
				rect(p.light, left + 5 + pane * 9, y - height + 8 + floor * 12, 7.4, 6)
			end
		end
	end
	for _, gap in { { 170, 56 }, { 430, 56 } } do
		for _, level in { 62, 92, 112 } do
			rect(p.body, x + gap[1], y - level, gap[2], 14)
			rect(p.light, x + gap[1] + 3, y - level + 4, gap[2] - 6, 5)
			rect(p.shade, x + gap[1], y - level + 11, gap[2], 3)
		end
	end
	block(p, x + 300, y - 212, 56, 20, 16)
	line(p.shade, x + 328, y - 232, x + 328, y - 322, 3)
	for _, level in { 252, 270, 286 } do
		rect(p.shade, x + 328 - (322 - level) * 0.13, y - level, (322 - level) * 0.26, 2)
	end
end

-- The House with the Spire on Constitution Square.
local function spire(p: Plates, x: number, y: number)
	for _, wing in { { 0, 92 }, { 158, 92 } } do
		block(p, x + wing[1], y, wing[2], 128, 22)
		rect(p.shade, x + wing[1] - 3, y - 132, wing[2] + 6, 5)
		for column = 0, 4 do
			for floor = 0, 6 do
				rect(p.light, x + wing[1] + 8 + column * 13, y - 116 + floor * 16, 6, 9)
			end
		end
	end
	block(p, x + 80, y, 90, 214, 28)
	for column = 0, 3 do
		rect(p.light, x + 88 + column * 14, y - 196, 6, 120)
	end
	rect(p.shade, x + 74, y - 219, 102, 6)
	for _, peak in { 80, 98, 146, 164 } do
		shape(p.body, { x + peak - 5, y - 219, x + peak, y - 246, x + peak + 5, y - 219 })
	end
	block(p, x + 108, y - 219, 34, 46, 11)
	rect(p.light, x + 113, y - 258, 5, 30)
	rect(p.light, x + 122, y - 258, 5, 30)
	rect(p.shade, x + 104, y - 269, 42, 5)
	disc(p.shade, x + 125, y - 275, 7)
	shape(p.shade, { x + 121, y - 278, x + 125, y - 352, x + 129, y - 278 })
end

-- Striped brickwork of the Annunciation Cathedral.
local function stripes(p: Plates, x: number, y: number, width: number, height: number, shaded: number)
	block(p, x, y, width, height, shaded)
	for level = 8, height - 6, 13 do
		rect(p.accent, x, y - level - 6, width - shaded, 6)
	end
end

local function annunciation(p: Plates, x: number, y: number)
	stripes(p, x + 196, y, 50, 214, 15)
	rect(p.shade, x + 192, y - 219, 58, 6)
	stripes(p, x + 203, y - 219, 36, 44, 11)
	rect(p.light, x + 210, y - 254, 6, 22)
	rect(p.light, x + 220, y - 254, 6, 22)
	shape(p.shade, { x + 199, y - 262, x + 221, y - 334, x + 243, y - 262 })
	cross(p.shade, x + 221, y - 332, 24)

	stripes(p, x, y, 200, 86, 34)
	for _, arch in { 14, 40, 66, 96, 126 } do
		table.insert(p.light, function(canvas: Canvas)
			canvas:drawRoundRect(x + arch, y - 62, 13, 40, 6.5, WHITE)
		end)
	end
	stripes(p, x + 58, y - 86, 82, 52, 24)
	for column = 0, 4 do
		rect(p.light, x + 64 + column * 11, y - 128, 5, 26)
	end
	dome(p.shade, x + 99, y - 138, 45, 46)
	cross(p.shade, x + 99, y - 188, 24)
	for _, side in { 22, 172 } do
		stripes(p, x + side - 15, y - 86, 30, 24, 9)
		dome(p.shade, x + side, y - 110, 17, 20)
		cross(p.shade, x + side, y - 132, 15)
	end
end

-- The Dormition bell tower, ninety metres of it, with the long white church behind.
local function dormition(p: Plates, x: number, y: number)
	block(p, x + 100, y, 190, 74, 26)
	for column = 0, 8 do
		rect(p.light, x + 116 + column * 17, y - 56, 7, 34)
	end
	block(p, x + 196, y - 74, 44, 34, 14)
	dome(p.shade, x + 218, y - 108, 24, 28)
	cross(p.shade, x + 218, y - 138, 18)

	block(p, x, y, 112, 82, 30)
	shape(p.body, { x - 6, y - 82, x + 56, y - 108, x + 118, y - 82 })
	rect(p.shade, x - 6, y - 84, 124, 4)
	for _, tier in { { 16, 80, 82, 66 }, { 26, 60, 148, 54 }, { 34, 44, 202, 42 } } do
		local left, width, base, height = x + tier[1], tier[2], y - tier[3], tier[4]
		block(p, left, base, width, height, width * 0.28)
		rect(p.shade, left - 4, base - height, width + 8, 4)
		for column = 0, 2 do
			rect(p.light, left + width * (0.1 + column * 0.2), base - height + 12, width * 0.1, height - 20)
		end
	end
	dome(p.accent, x + 56, y - 246, 22, 30)
	rect(p.accent, x + 51, y - 294, 10, 14)
	cross(p.accent, x + 56, y - 292, 26)
end

-- The Mirror Stream pavilion among the trees.
local function mirror(p: Plates, x: number, y: number)
	local tiers = { { 0, 104, 0, 88, 30 }, { 18, 68, 88, 44, 19 }, { 33, 38, 132, 28, 10 } }
	for _, tier in tiers do
		local left, width, base, height, opening = x + tier[1], tier[2], y - tier[3], tier[4], tier[5]
		local middle = left + width / 2
		local arch = Sklo.Path.new():setEvenOdd(true):addRect(left, base - height, width, height)
		arch:moveTo(middle - opening, base):lineTo(middle - opening, base - height * 0.42):cubicTo(middle - opening, base - height * 0.98, middle + opening, base - height * 0.98, middle + opening, base - height * 0.42):lineTo(middle + opening, base):close()
		table.insert(p.body, function(canvas: Canvas)
			canvas:drawPath(arch, WHITE)
		end)
		rect(p.shade, left + width - width * 0.09, base - height, width * 0.09, height)
		rect(p.shade, left - 3, base - height - 3, width + 6, 4)
	end
	dome(p.shade, x + 52, y - 162, 15, 18)
	line(p.shade, x + 52, y - 180, x + 52, y - 216, 2.5)
	-- Steps the water runs down.
	for step = 0, 2 do
		rect(p.body, x - 8 - step * 8, y - 9 + step * 3, 120 + step * 16, 2)
	end
end

local function tower(p: Plates, x: number, y: number)
	shape(p.shade, { x - 34, y, x - 26, y, x - 4, y - 96, x - 10, y - 96 })
	shape(p.shade, { x + 34, y, x + 26, y, x + 4, y - 96, x + 10, y - 96 })
	rect(p.shade, x - 4, y - 96, 8, 96)
	line(p.shade, x - 9, y - 90, x - 9, y - 262, 2.4)
	line(p.shade, x + 9, y - 90, x + 9, y - 262, 2.4)
	for level = 0, 9 do
		local base = y - 92 - level * 17
		line(p.shade, x - 9, base, x + 9, base - 17, 1.8)
		line(p.shade, x + 9, base, x - 9, base - 17, 1.8)
	end
	rect(p.shade, x - 17, y - 156, 34, 6)
	rect(p.shade, x - 15, y - 266, 30, 6)
	for level = 0, 5 do
		rect(if level % 2 == 0 then p.accent else p.body, x - 4 + level * 0.3, y - 266 - (level + 1) * 17, 8 - level * 0.6, 17)
	end
end

local function trees(p: Plates, random: Random, from: number, to: number, y: number)
	local x = from
	while x < to do
		local radius = random:NextNumber(17, 34)
		disc(p.shade, x, y - radius * random:NextNumber(0.9, 1.5), radius)
		x += radius * random:NextNumber(0.9, 1.3)
	end
	rect(p.shade, from - 6, y - 16, to - from + 12, 16)
end

local function city(): Plates
	local p: Plates = { body = {}, shade = {}, accent = {}, light = {} }
	local random = Random.new(1929)
	local y = -Scenery.QUAY
	derzhprom(p, 70, y)
	trees(p, random, 770, 860, y)
	spire(p, 890, y)
	annunciation(p, 1210, y)
	trees(p, random, 1482, 1560, y)
	mirror(p, 1590, y)
	trees(p, random, 1712, 1800, y)
	dormition(p, 1830, y)
	trees(p, random, 2140, 2230, y)
	tower(p, 2290, y)
	trees(p, random, 2346, 2400, y)
	-- Room for the ferris wheel, which turns and is drawn by World.
	trees(p, random, 2690, 2860, y)

	-- The embankment and its railing.
	rect(p.shade, -20, y, TILE + 40, Scenery.QUAY + 2)
	rect(p.shade, -20, y - 13, TILE + 40, 2.5)
	for post = 0, TILE / 20 - 1 do
		rect(p.shade, post * 20, y - 13, 2, 13)
	end
	for lamp = 0, 11 do
		local x = 30 + lamp * TILE / 12
		line(p.shade, x, y, x, y - 46, 2.6)
		disc(p.light, x, y - 49, 4.6)
	end
	return p
end

-- Housing blocks on the edge of the city: one ink, no detail.
local function outskirts(): { Draw }
	local list: { Draw } = {}
	local random = Random.new(61)
	local x = -10
	while x < TILE do
		local width, height = random:NextNumber(46, 150), random:NextNumber(46, 128)
		rect(list, x, -height, width, height)
		if random:NextNumber() < 0.4 then
			rect(list, x + width * 0.2, -height - 10, 16, 10)
		end
		x += width + (if random:NextNumber() < 0.35 then random:NextNumber(8, 40) else 0)
	end
	rect(list, -20, -30, TILE + 40, 30)
	return list
end

local function plate(list: { Draw }, height: number, scale: number): Bitmap
	local bitmap = Sklo.Bitmap.new(TILE, height, scale)
	bitmap:draw(function(canvas)
		canvas:clear()
		-- Drawn once more a tile to the left, so shapes that cross the edge meet themselves.
		for _, shift in { 0, -TILE } do
			canvas:save()
			canvas:translate(shift, height)
			for _, draw in list do
				draw(canvas)
			end
			canvas:restore()
		end
	end)
	bitmap:bleed()
	return bitmap
end

-- One picture of plate numbers, so shaders can look the city up.
local function encode(plates: { Bitmap }, far: Bitmap): Bitmap
	local width, height = math.floor(TILE * Look.DENSITY), math.floor(Scenery.CITY_HEIGHT * Look.DENSITY)
	local out = buffer.create(width * height * 4)
	for number, source in plates do
		local small = source:resized(width, height)
		local pixels = small:getPixels()
		for at = 0, width * height * 4 - 4, 4 do
			if buffer.readu8(pixels, at + 3) > 120 then
				buffer.writeu8(out, at, number)
			end
		end
		small:destroy()
	end
	-- The outskirts scroll at their own speed, so they get their own channel.
	local rows = math.floor(Scenery.FAR_HEIGHT * Look.DENSITY)
	local small = far:resized(width, rows)
	local pixels = small:getPixels()
	for row = 0, rows - 1 do
		for x = 0, width - 1 do
			if buffer.readu8(pixels, (row * width + x) * 4 + 3) > 120 then
				buffer.writeu8(out, ((height - rows + row) * width + x) * 4 + 1, 1)
			end
		end
	end
	small:destroy()
	return Sklo.Bitmap.fromPixels(out, width, height)
end

-- Clouds as stacks of bars with round ends.
local function clouds(scale: number): Bitmap
	local width, height = Scenery.CLOUD_WIDTH, Scenery.CLOUD_HEIGHT
	local bitmap = Sklo.Bitmap.new(width, height, scale)
	local random = Random.new(12)
	bitmap:draw(function(canvas)
		canvas:clear()
		for cloud = 0, 4 do
			local x, y = 60 + cloud * width / 5, 40 + (cloud * 97) % 170
			local bars = random:NextInteger(2, 4)
			for bar = 0, bars - 1 do
				local length = random:NextNumber(90, 250)
				local left = x + random:NextNumber(0, 70)
				for _, shift in { 0, -width } do
					canvas:drawRoundRect(left + shift, y + bar * 24, length, 18, 9, WHITE)
				end
			end
		end
	end)
	bitmap:bleed()
	return bitmap
end

local function rain(): Bitmap
	local size = 480
	local bitmap = Sklo.Bitmap.new(size, size, 1)
	local random = Random.new(7)
	bitmap:draw(function(canvas)
		canvas:clear()
		for _ = 1, 26 do
			local x, y, length = random:NextNumber(0, size), random:NextNumber(0, size), random:NextNumber(50, 120)
			for _, shift in { { 0, 0 }, { size, 0 }, { 0, -size }, { size, -size } } do
				canvas:drawLine(x + shift[1], y + shift[2], x + shift[1] - length * 0.45, y + shift[2] + length, { style = "stroke", strokeWidth = 3, color = WHITE.color })
			end
		end
	end)
	bitmap:bleed()
	return bitmap
end

-- Reeds, stones, and things people have dropped in the Lopan.
local function bed(scale: number, seed: number, near: boolean): Bitmap
	local random = Random.new(seed)
	local list: { Draw } = {}
	local base = if near then 30 else 62
	local ground = Sklo.Path.new():moveTo(-10, 10)
	local function top(x: number): number
		return -base - math.sin(x / TILE * math.pi * 6) * 12 - math.sin(x / TILE * math.pi * 14 + 1) * 7
	end
	for x = -10, TILE + 10, 40 do
		ground:lineTo(x, top(x))
	end
	ground:lineTo(TILE + 10, 10):close()
	table.insert(list, function(canvas: Canvas)
		canvas:drawPath(ground, WHITE)
	end)

	local function reeds(x: number, y: number)
		for stem = 0, random:NextInteger(3, 6) do
			local sx, tall, lean = x + stem * 13, random:NextNumber(70, 170), random:NextNumber(-14, 14)
			line(list, sx, y + 10, sx + lean, y - tall, 3.4)
			if random:NextNumber() < 0.55 then
				table.insert(list, function(canvas: Canvas)
					canvas:drawRoundRect(sx + lean - 5, y - tall - 6, 10, 34, 5, WHITE)
				end)
			end
		end
	end
	local function bicycle(x: number, y: number)
		table.insert(list, function(canvas: Canvas)
			local stroke: Sklo.Paint = { style = "stroke", strokeWidth = 4, color = WHITE.color }
			canvas:save()
			canvas:translate(x, y)
			canvas:rotate(-0.22)
			canvas:drawCircle(0, -26, 25, stroke)
			canvas:drawCircle(84, -26, 25, stroke)
			canvas:drawPath(Sklo.Path.new():moveTo(0, -26):lineTo(28, -64):lineTo(66, -64):lineTo(38, -26):lineTo(0, -26):moveTo(28, -64):lineTo(38, -26):moveTo(84, -26):lineTo(64, -76):lineTo(74, -80):moveTo(20, -72):lineTo(38, -72), stroke)
			canvas:restore()
		end)
	end
	local function tyre(x: number, y: number)
		table.insert(list, function(canvas: Canvas)
			canvas:drawCircle(x, y - 14, 22, { style = "stroke", strokeWidth = 13, color = WHITE.color })
		end)
	end
	for spot = 0, 13 do
		local x = 60 + spot * (TILE - 120) / 14 + random:NextNumber(0, 60)
		if not near and spot == 5 then
			bicycle(x, top(x) + 4)
		elseif near and spot % 6 == 3 then
			tyre(x, top(x))
		elseif spot % 3 == 2 then
			disc(list, x, top(x) + 6, random:NextNumber(18, 40))
			disc(list, x + 40, top(x + 40) + 8, random:NextNumber(12, 26))
		else
			reeds(x, top(x))
		end
	end
	return plate(list, Scenery.BED_HEIGHT, scale)
end

function Scenery.build(scale: number): Textures
	scale = math.min(scale, 1)
	local plates = city()
	local body, shade = plate(plates.body, Scenery.CITY_HEIGHT, scale), plate(plates.shade, Scenery.CITY_HEIGHT, scale)
	local accent, light = plate(plates.accent, Scenery.CITY_HEIGHT, scale), plate(plates.light, Scenery.CITY_HEIGHT, scale)
	local far = plate(outskirts(), Scenery.FAR_HEIGHT, scale)
	local round = Sklo.Bitmap.new(320, 320, scale)
	round:draw(function(canvas)
		canvas:clear()
		canvas:drawCircle(160, 160, 158, WHITE)
	end)
	round:bleed()
	return {
		body = body,
		shade = shade,
		accent = accent,
		light = light,
		far = far,
		codes = encode({ body, shade, accent, light }, far),
		clouds = clouds(math.min(scale, 0.8)),
		rain = rain(),
		disc = round,
		beds = { bed(math.min(scale, 0.8), 4, false), bed(math.min(scale, 0.8), 9, true) },
	}
end

return Scenery
