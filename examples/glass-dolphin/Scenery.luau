--!strict

-- Kharkiv, drawn once in white. Every picture is split into plates, one per ink, like a real print;
-- the plates are coloured when they are shown, so one drawing serves every time of day.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Landmarks = require("./Landmarks")
local Look = require("./Look")
local Pen = require("./Pen")
local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))

type Canvas = Sklo.Canvas
type Bitmap = Sklo.Bitmap
type Draw = (canvas: Canvas) -> ()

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

local function trees(pen: Pen.Pen, random: Random, from: number, to: number, size: number)
	local x = from
	while x < to do
		local radius = size * random:NextNumber(0.62, 1.2)
		pen:disc("shade", x, radius * random:NextNumber(0.9, 1.5), radius)
		x += radius * random:NextNumber(0.9, 1.3)
	end
	pen:box("shade", from - 6, 0, to - from + 12, 16)
end

local function city(): Pen.Plates
	local plates = Pen.plates()
	local random = Random.new(1929)
	local street = Pen.new(plates, 0, -Scenery.QUAY)
	local function stand(x: number, draw: (pen: Pen.Pen) -> ())
		draw(Pen.new(plates, x, -Scenery.QUAY))
	end
	stand(40, Landmarks.derzhprom)
	trees(street, random, 758, 812, 25)
	stand(836, Landmarks.spire)
	trees(street, random, 1212, 1262, 24)
	stand(1282, Landmarks.annunciation)
	-- The white pavilion stands out against a dark park.
	trees(street, random, 1566, 1870, 46)
	stand(1650, Landmarks.mirror)
	stand(1900, Landmarks.dormition)
	trees(street, random, 2222, 2262, 24)
	stand(2312, Landmarks.tower)
	trees(street, random, 2356, 2408, 26)
	-- Room for the ferris wheel, which turns and is drawn by World.
	trees(street, random, 2690, 2836, 30)

	-- The embankment and its railing.
	street:box("shade", -20, -Scenery.QUAY - 2, TILE + 40, Scenery.QUAY + 2)
	street:box("shade", -20, 10.5, TILE + 40, 2.5)
	for post = 0, TILE / 20 - 1 do
		street:box("shade", post * 20, 0, 2, 13)
	end
	for lamp = 0, 11 do
		local x = 30 + lamp * TILE / 12
		street:line("shade", x, 0, x, 46, 2.6)
		street:disc("light", x, 49, 4.6)
	end
	return plates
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

-- One picture of plate numbers, so shaders can look the city up. Blue is the same without the windows.
local function encode(plates: { Bitmap }, far: Bitmap): Bitmap
	local width, height = math.floor(TILE * Look.DENSITY), math.floor(Scenery.CITY_HEIGHT * Look.DENSITY)
	local out = buffer.create(width * height * 4)
	for number, source in plates do
		local small = source:resized(width, height)
		local pixels = small:getPixels()
		for at = 0, width * height * 4 - 4, 4 do
			if buffer.readu8(pixels, at + 3) > 120 then
				buffer.writeu8(out, at, number)
				if number < 4 then
					buffer.writeu8(out, at + 2, number)
				end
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
