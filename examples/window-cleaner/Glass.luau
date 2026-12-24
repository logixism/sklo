--!strict
--!native
--!optimize 2

-- The grime and soap on the window. Both are ordinary bitmaps that tools paint on with the
-- "erase" blend, so cleaning costs a few engine draws no matter how large the window is.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))

local Glass = {}
Glass.__index = Glass

local CELL = 14
local BLADE_PARTS = 12
local NOISE = 128
local WHITE = Color3.new(1, 1, 1)

export type Glass = typeof(setmetatable(
	{} :: {
		width: number,
		height: number,
		unit: number,
		grime: Sklo.Bitmap,
		soap: Sklo.Bitmap,
		-- Soap per cell, 0 to 1. Decides how well the squeegee works.
		wet: { number },
		columns: number,
		rows: number,
		random: Random,
		foam: { Sklo.Bitmap },
		brush: Sklo.Bitmap,
		initial: number,
		-- 0 to 1.
		cleaned: number,
		changed: boolean,
		-- Water carried by each part of the squeegee, 0 to 1.
		blade: { number },
	},
	Glass
))

-- Tileable fractal noise, 0 to 1.
local function noiseTile(seed: number): { number }
	local tile = table.create(NOISE * NOISE, 0)
	local low, high = math.huge, -math.huge
	for y = 0, NOISE - 1 do
		for x = 0, NOISE - 1 do
			local value, size, weight = 0, 4, 1
			for octave = 1, 5 do
				-- Blending four shifted copies makes the pattern wrap.
				local fx, fy = x / NOISE, y / NOISE
				local z = seed + octave * 7.3
				local a = math.noise(fx * size, fy * size, z)
				local b = math.noise((fx - 1) * size, fy * size, z)
				local c = math.noise(fx * size, (fy - 1) * size, z)
				local d = math.noise((fx - 1) * size, (fy - 1) * size, z)
				value += ((a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy) * weight
				size *= 2
				weight *= 0.62
			end
			tile[y * NOISE + x + 1] = value
			low = math.min(low, value)
			high = math.max(high, value)
		end
	end
	for i, value in tile do
		tile[i] = (value - low) / (high - low)
	end
	return tile
end

-- A flat colour whose alpha follows the noise between `low` and `high`.
local function noiseBitmap(tile: { number }, color: Color3, low: number, high: number): Sklo.Bitmap
	local pixels = buffer.create(NOISE * NOISE * 4)
	local base = math.floor(color.R * 255) + math.floor(color.G * 255) * 256 + math.floor(color.B * 255) * 65536
	for i, value in tile do
		local alpha = math.clamp((value - low) / (high - low), 0, 1)
		buffer.writeu32(pixels, (i - 1) * 4, base + math.floor(alpha * 255) * 16777216)
	end
	return Sklo.Bitmap.fromPixels(pixels, NOISE, NOISE)
end

-- Frosted view under layers of dust; alpha is how dirty each pixel is.
local function paintGrime(grime: Sklo.Bitmap, view: Sklo.Bitmap, color: Color3, seed: number, unit: number)
	local random = Random.new(seed)
	local tile = noiseTile(seed)
	local pale, dark = color:Lerp(WHITE, 0.45), color:Lerp(Color3.new(), 0.62)
	local dust = noiseBitmap(tile, pale, 0.3, 0.95)
	local dirt = noiseBitmap(tile, dark, 0.45, 1)
	local frosted = view:blurred(8 * unit)

	grime:draw(function(canvas, w, h)
		local function layer(bitmap: Sklo.Bitmap, scaleX: number, scaleY: number, alpha: number, blend: any?)
			canvas:save()
			canvas:scale(scaleX * unit, scaleY * unit)
			canvas:drawRect(0, 0, w / scaleX / unit, h / scaleY / unit, {
				shader = Sklo.Gradient.image(bitmap, 0, 0, 1, true),
				alpha = alpha,
				blend = blend,
			})
			canvas:restore()
		end

		canvas:drawImage(frosted, 0, 0, w, h)
		canvas:drawRect(0, 0, w, h, { color = color, alpha = 0.3 })
		layer(dust, 6.5, 6.5, 0.38)
		layer(dirt, 4.1, 4.1, 0.34)
		-- The same noise stretched downwards reads as old rain runs.
		layer(dust, 0.75, 11, 0.2)
		layer(dirt, 1.3, 17, 0.2)
		-- Dirt gathers along the frame.
		canvas:drawRect(-20 * unit, -20 * unit, w + 40 * unit, h + 40 * unit, {
			style = "stroke",
			strokeWidth = 74 * unit,
			color = dark,
			alpha = 0.62,
			blur = 22 * unit,
		})
		canvas:drawRect(0, 0, w, h, { blend = "erase", alpha = 0.05 })
		-- Loose flecks. A few fixed sizes share their sprites.
		for i = 1, 420 do
			local size = (0.5 + i % 5 * 0.35) * unit
			canvas:drawOval(random:NextNumber() * w, random:NextNumber() * h, size * 1.3, size, {
				color = if i % 3 == 0 then pale else dark,
				alpha = 0.5,
			})
		end
		-- Splats, then finger marks someone left while looking outside.
		for _ = 1, 16 do
			local x, y = random:NextNumber() * w, random:NextNumber() * h
			local size = random:NextNumber(5, 15) * unit
			for _ = 1, 7 do
				local angle, distance = random:NextNumber() * 6.28, random:NextNumber() * size
				canvas:drawCircle(x + math.cos(angle) * distance, y + math.sin(angle) * distance, random:NextNumber(0.15, 0.5) * size, {
					color = color:Lerp(Color3.new(), 0.5),
					alpha = 0.4,
				})
			end
		end
		for hand = 1, 2 do
			local x, y = random:NextNumber(0.15, 0.85) * w, random:NextNumber(0.3, 0.8) * h
			for finger = -2, 2 do
				canvas:save()
				canvas:translate(x + finger * 17 * unit, y - (6 - finger * finger * 2.4) * 4 * unit)
				canvas:rotate(finger * 0.12 + hand * 0.2 - 0.3)
				canvas:drawOval(0, 0, 7 * unit, 11 * unit, { blend = "erase", alpha = 0.45, blur = 1.5 * unit })
				canvas:restore()
			end
		end
	end)
	for _, bitmap in { dust, dirt, frosted } do
		bitmap:destroy()
	end
end

local function foamSprite(size: number, random: Random): Sklo.Bitmap
	local sprite = Sklo.Bitmap.new(size, size)
	sprite:draw(function(canvas)
		local center = size / 2
		canvas:drawCircle(center, center, size * 0.3, { color = WHITE, alpha = 0.16, blur = size * 0.09 })
		for i = 1, 34 do
			local distance = math.sqrt(random:NextNumber()) * size * 0.4
			local angle = i * 2.39996
			local x, y = center + math.cos(angle) * distance, center + math.sin(angle) * distance
			local radius = random:NextNumber(0.022, 0.1) * size * (1.2 - distance / size)
			canvas:drawCircle(x, y, radius, { color = Color3.fromRGB(214, 232, 250), alpha = 0.13 })
			canvas:drawCircle(x, y, radius, { style = "stroke", strokeWidth = math.max(0.7, radius * 0.14), color = WHITE, alpha = 0.5 })
			canvas:drawArc(x, y, radius * 0.66, 3.5, 1.1, { style = "stroke", strokeWidth = math.max(0.7, radius * 0.2), cap = "round", color = WHITE, alpha = 0.85 })
		end
	end)
	sprite:bleed()
	return sprite
end

local function averageAlpha(bitmap: Sklo.Bitmap): number
	local small = bitmap:resized(math.min(48, bitmap.width), math.min(27, bitmap.height))
	local pixels = small:getPixels()
	small:destroy()
	local total, count = 0, buffer.len(pixels) // 4
	for i = 0, count - 1 do
		total += buffer.readu8(pixels, i * 4 + 3)
	end
	return total / count / 255
end

function Glass.new(width: number, height: number, unit: number, scale: number, view: Sklo.Bitmap, color: Color3, seed: number): Glass
	local grime = Sklo.Bitmap.new(width, height, scale)
	paintGrime(grime, view, color, seed, unit)
	local random = Random.new(seed)
	local foam: { Sklo.Bitmap } = {}
	for i = 1, 5 do
		foam[i] = foamSprite(math.round(76 * unit * scale), random)
	end
	local brush = Sklo.Bitmap.new(64, 64)
	brush:draw(function(canvas)
		canvas:drawCircle(32, 32, 32, {
			shader = Sklo.Gradient.radial(32, 32, 31, {
				{ offset = 0, color = WHITE, alpha = 1 },
				{ offset = 0.55, color = WHITE, alpha = 0.8 },
				{ offset = 1, color = WHITE, alpha = 0 },
			}),
		})
	end)
	local columns, rows = math.ceil(width / CELL), math.ceil(height / CELL)
	return setmetatable({
		width = width,
		height = height,
		unit = unit,
		grime = grime,
		soap = Sklo.Bitmap.new(width, height, scale),
		wet = table.create(columns * rows, 0),
		columns = columns,
		rows = rows,
		random = random,
		foam = foam,
		brush = brush,
		initial = averageAlpha(grime),
		cleaned = 0,
		changed = false,
		blade = table.create(BLADE_PARTS, 0),
	}, Glass)
end

local function cellAt(self: Glass, x: number, y: number): number?
	local column, row = x // CELL, y // CELL
	if column < 0 or row < 0 or column >= self.columns or row >= self.rows then
		return nil
	end
	return row * self.columns + column + 1
end

-- Average soap between two points, 0 to 1.
function Glass.soapAlong(self: Glass, x0: number, y0: number, x1: number, y1: number): number
	local total = 0
	for i = 0, 4 do
		local t = i / 4
		local cell = cellAt(self, x0 + (x1 - x0) * t, y0 + (y1 - y0) * t)
		total += if cell then self.wet[cell] else 0
	end
	return total / 5
end

-- Adds a puff of foam around a point.
function Glass.spray(self: Glass, x: number, y: number, radius: number)
	local random = self.random
	-- Spots that are already covered take no more foam, so holding the trigger never piles up.
	self.soap:draw(function(canvas)
		for _ = 1, 5 do
			local angle, distance = random:NextNumber() * 6.283, math.sqrt(random:NextNumber()) * radius
			local px, py = x + math.cos(angle) * distance, y + math.sin(angle) * distance
			local cell = cellAt(self, px, py)
			if cell and self.wet[cell] < 0.95 then
				local size = 84 * self.unit * random:NextNumber(0.6, 1.1)
				canvas:save()
				canvas:translate(px, py)
				canvas:rotate(random:NextNumber() * 6.283)
				canvas:drawImage(self.foam[random:NextInteger(1, #self.foam)], -size / 2, -size / 2, size, size)
				canvas:restore()
			end
		end
	end)
	local reach = radius + 26 * self.unit
	for row = (y - reach) // CELL, (y + reach) // CELL do
		for column = (x - reach) // CELL, (x + reach) // CELL do
			local dx, dy = (column + 0.5) * CELL - x, (row + 0.5) * CELL - y
			local cell = cellAt(self, (column + 0.5) * CELL, (row + 0.5) * CELL)
			local distance = math.sqrt(dx * dx + dy * dy)
			if cell and distance < reach then
				self.wet[cell] = math.min(1, self.wet[cell] + 0.35 * (1.3 - distance / reach))
			end
		end
	end
end

-- Pulls a blade of the given length from one position and angle to another.
-- Returns how much soap it pushed along, for spawning drips.
function Glass.squeegee(self: Glass, x0: number, y0: number, a0: number, x1: number, y1: number, a1: number, length: number): number
	local cos0, sin0, cos1, sin1 = math.cos(a0), math.sin(a0), math.cos(a1), math.sin(a1)
	local function edge(t: number): (number, number, number, number)
		local offset = (t - 0.5) * length
		return x0 + cos0 * offset, y0 + sin0 * offset, x1 + cos1 * offset, y1 + sin1 * offset
	end

	-- A wet blade keeps cleaning for a while after it leaves the soap, then starts to smear.
	local travelled = math.sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2)
	local strengths: { number } = {}
	local pushed = 0
	for part = 1, BLADE_PARTS do
		local ax, ay, bx, by = edge((part - 0.5) / BLADE_PARTS)
		local soap = math.max(self:soapAlong(ax, ay, bx, by), self:soapAlong(bx, by, bx, by))
		local water = math.max(soap * 1.6, self.blade[part] - travelled / (190 * self.unit))
		self.blade[part] = math.clamp(water, 0, 1)
		pushed += soap / BLADE_PARTS
	end
	-- Neighbouring parts with the same strength merge into one polygon. Coverage is exact, so
	-- polygons that share an edge erase it exactly once and leave no seam.
	for part = 1, BLADE_PARTS do
		local before, after = self.blade[math.max(part - 1, 1)], self.blade[math.min(part + 1, BLADE_PARTS)]
		local water = math.max(self.blade[part], (before + after) / 2)
		local clean = Sklo.Shading.smoothstep(0, 0.4, water)
		strengths[part] = math.round((0.14 + 0.86 * clean) * 8) / 8
	end
	local polygons: { { path: Sklo.Path, strength: number } } = {}
	local start = 1
	for part = 1, BLADE_PARTS do
		if part == BLADE_PARTS or strengths[part + 1] ~= strengths[start] then
			local ax, ay, bx, by = edge((start - 1) / BLADE_PARTS)
			local cx, cy, dx, dy = edge(part / BLADE_PARTS)
			table.insert(polygons, {
				path = Sklo.Path.new():addPolygon({ ax, ay, bx, by, dx, dy, cx, cy }),
				strength = strengths[start],
			})
			start = part + 1
		end
	end
	self.grime:draw(function(canvas)
		for _, polygon in polygons do
			canvas:drawPath(polygon.path, { blend = "erase", alpha = polygon.strength })
		end
	end)
	-- The blade pushes off any foam it crosses, even where the soap grid is already empty.
	local ax, ay, bx, by = edge(0)
	local cx, cy, dx, dy = edge(1)
	local swept = Sklo.Path.new():addPolygon({ ax, ay, bx, by, dx, dy, cx, cy })
	self.soap:draw(function(canvas)
		canvas:drawPath(swept, { blend = "erase" })
	end)
	local steps = math.max(1, math.ceil(travelled / CELL * 1.5))
	local across = math.ceil(length / CELL * 1.5)
	for i = 0, steps do
		for j = 0, across do
			local px0, py0, px1, py1 = edge(j / across)
			local cell = cellAt(self, px0 + (px1 - px0) * i / steps, py0 + (py1 - py0) * i / steps)
			if cell then
				self.wet[cell] = 0
			end
		end
	end
	self.changed = true
	return pushed
end

-- Takes the blade off the glass: the next stroke starts dry.
function Glass.lift(self: Glass)
	for part = 1, BLADE_PARTS do
		self.blade[part] = 0
	end
end

-- Rubs with a soft round cloth: slower than the squeegee but needs no soap.
function Glass.polish(self: Glass, x0: number, y0: number, x1: number, y1: number, radius: number)
	local travel = math.sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2)
	local steps = math.max(1, math.ceil(travel / (radius * 0.35)))
	local function rub(alpha: number)
		return function(canvas: Sklo.Canvas)
			for i = 1, steps do
				local x, y = x0 + (x1 - x0) * i / steps, y0 + (y1 - y0) * i / steps
				canvas:drawImage(self.brush, x - radius, y - radius, radius * 2, radius * 2, { blend = "erase", alpha = alpha })
			end
		end
	end
	self.grime:draw(rub(0.13))
	self.soap:draw(rub(0.3))
	for i = 1, steps do
		local cell = cellAt(self, x0 + (x1 - x0) * i / steps, y0 + (y1 - y0) * i / steps)
		if cell then
			self.wet[cell] *= 0.5
		end
	end
	self.changed = true
end

-- Dissolves what is left once the window counts as clean.
function Glass.fade(self: Glass, amount: number)
	local function wash(canvas: Sklo.Canvas, width: number, height: number)
		canvas:drawRect(0, 0, width, height, { blend = "erase", alpha = amount })
	end
	self.grime:draw(wash)
	self.soap:draw(wash)
	table.clear(self.wet)
	for i = 1, self.columns * self.rows do
		self.wet[i] = 0
	end
end

-- Measures the real remaining dirt from a small average of the bitmap.
function Glass.measure(self: Glass): number
	if self.changed then
		self.changed = false
		self.cleaned = math.clamp(1 - averageAlpha(self.grime) / self.initial, 0, 1)
	end
	return self.cleaned
end

function Glass.destroy(self: Glass)
	self.grime:destroy()
	self.soap:destroy()
	self.brush:destroy()
	for _, sprite in self.foam do
		sprite:destroy()
	end
end

return Glass
