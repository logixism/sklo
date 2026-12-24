--!strict
--!native
--!optimize 2

-- Everything that moves around the dolphin: fish to catch, boats, a tram, the ferris wheel, birds, and
-- the quieter residents of the Lopan. All of it is flat shapes in the inks of the current print.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Inks = require("./Inks")
local Look = require("./Look")
local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))
local Waves = require("./Waves")

type Canvas = Sklo.Canvas
type Bitmap = Sklo.Bitmap

local WHITE: Sklo.Paint = { color = Color3.new(1, 1, 1) }
local TAU = math.pi * 2
-- Boats are nearer than the city and scroll faster.
local BOATS = 0.6
local QUAY = 16
local WHEEL_X, WHEEL_RADIUS, WHEEL_HEIGHT = 2548, 122, 150
local MAX_PARTICLES = 160

type Particle = { bubble: boolean, x: number, y: number, speedX: number, speedY: number, size: number, life: number, span: number }
export type Catch = { x: number, y: number, phase: number, tilt: number }
type Boat = { x: number, speed: number, pedal: boolean }
type Minnow = { x: number, y: number, speedX: number, speedY: number, offsetX: number, offsetY: number, phase: number }
type Bite = { x: number, y: number, age: number }

local World = {}
World.__index = World

export type World = typeof(setmetatable(
	{} :: {
		waves: Waves.Waves,
		random: Random,
		time: number,
		particles: { Particle },
		catches: { Catch },
		nextCatches: number,
		bites: { Bite },
		boats: { Boat },
		minnows: { Minnow },
		shoalX: number,
		shoalY: number,
		birds: { { x: number, y: number, phase: number } },
		turtle: { x: number, y: number },
		pike: { x: number, y: number },
		tramX: number,
		sprites: { [string]: Bitmap },
	},
	World
))

local function sprite(width: number, height: number, scale: number, paint: (canvas: Canvas) -> ()): Bitmap
	local bitmap = Sklo.Bitmap.new(width, height, scale)
	bitmap:draw(function(canvas)
		canvas:clear()
		paint(canvas)
	end)
	bitmap:bleed()
	return bitmap
end

-- One ink per fish: the eye and gill are holes.
local function fish(scale: number): Bitmap
	return sprite(58, 30, scale, function(canvas)
		canvas:drawPath(Sklo.Path.new():moveTo(56, 15):cubicTo(46, 2, 28, 1, 15, 12):lineTo(2, 2):lineTo(6, 15):lineTo(2, 28):lineTo(15, 18):cubicTo(28, 29, 46, 28, 56, 15):close(), WHITE)
		canvas:drawCircle(46, 12, 2.6, { color = WHITE.color, blend = "erase" })
		canvas:drawRect(37, 5, 2.6, 19, { color = WHITE.color, blend = "erase" })
	end)
end

local function pike(scale: number): Bitmap
	return sprite(210, 52, scale, function(canvas)
		canvas:drawPath(
			Sklo.Path.new():moveTo(208, 27):lineTo(168, 18):cubicTo(130, 8, 80, 12, 44, 21):lineTo(34, 2):lineTo(24, 22):lineTo(2, 8):lineTo(12, 27):lineTo(2, 46):lineTo(26, 33):lineTo(38, 50):lineTo(48, 34):cubicTo(84, 42, 130, 44, 168, 35):close(),
			WHITE
		)
		canvas:drawCircle(172, 23, 2.4, { color = WHITE.color, blend = "erase" })
		for spot = 0, 6 do
			canvas:drawCircle(66 + spot * 14, 25 + spot % 2 * 6, 2.6, { color = WHITE.color, blend = "erase" })
		end
	end)
end

function World.new(waves: Waves.Waves, scale: number): World
	local self = setmetatable({
		waves = waves,
		random = Random.new(),
		time = 0,
		particles = {},
		catches = {},
		nextCatches = 700,
		bites = {},
		boats = {},
		minnows = {},
		shoalX = 1200,
		shoalY = 320,
		birds = {},
		turtle = { x = 1500, y = 250 },
		pike = { x = 2600, y = 520 },
		tramX = 300,
		sprites = {
			fish = fish(scale),
			pike = pike(scale * 0.8),
			dot = sprite(30, 30, scale, function(canvas)
				canvas:drawCircle(15, 15, 14, WHITE)
			end),
			ring = sprite(30, 30, scale, function(canvas)
				canvas:drawCircle(15, 15, 12, { style = "stroke", strokeWidth = 3.4, color = WHITE.color })
			end),
			minnow = sprite(30, 11, scale, function(canvas)
				canvas:drawPath(Sklo.Path.new():moveTo(29, 5.5):cubicTo(20, 0, 12, 1, 7, 5):lineTo(1, 1):lineTo(1, 10):lineTo(7, 6):cubicTo(12, 10, 20, 11, 29, 5.5):close(), WHITE)
			end),
			wheel = sprite(WHEEL_RADIUS * 2 + 8, WHEEL_RADIUS * 2 + 8, scale * 0.8, function(canvas)
				local c = WHEEL_RADIUS + 4
				canvas:drawCircle(c, c, WHEEL_RADIUS, { style = "stroke", strokeWidth = 4, color = WHITE.color })
				canvas:drawCircle(c, c, WHEEL_RADIUS - 14, { style = "stroke", strokeWidth = 2, color = WHITE.color })
				for spoke = 0, 8 do
					local x, y = math.cos(spoke * TAU / 18) * WHEEL_RADIUS, math.sin(spoke * TAU / 18) * WHEEL_RADIUS
					canvas:drawLine(c - x, c - y, c + x, c + y, { style = "stroke", strokeWidth = 2, color = WHITE.color })
				end
				canvas:drawCircle(c, c, 11, WHITE)
			end),
		},
	}, World) :: any
	for i = 1, 3 do
		table.insert(self.boats, { x = 300 + i * 700, speed = 16 + i * 7, pedal = i % 2 == 0 })
	end
	for i = 1, 18 do
		local ring = math.sqrt(i / 18)
		table.insert(self.minnows, {
			x = 1200, y = 320, speedX = 0, speedY = 0,
			offsetX = math.cos(i * 2.4) * ring * 190, offsetY = math.sin(i * 2.4) * ring * 60, phase = i * 1.7,
		})
	end
	for i = 1, 5 do
		table.insert(self.birds, { x = 200 + i * 90 + i % 2 * 40, y = -560 + i % 3 * 34, phase = i * 1.3 })
	end
	return self
end

local function emit(self: World, bubble: boolean, x: number, y: number, speedX: number, speedY: number, size: number, span: number)
	if #self.particles < MAX_PARTICLES then
		table.insert(self.particles, { bubble = bubble, x = x, y = y, speedX = speedX, speedY = speedY, size = size, life = 0, span = span })
	end
end

-- Drops thrown up where the dolphin breaks the surface: a few big ones, not a mist.
function World.splash(self: World, x: number, speedX: number, power: number)
	local random = self.random
	local y = self.waves:height(x)
	local count = math.floor(7 + power * 15)
	for i = 1, count do
		local spread = (i - 0.5) / count * 2 - 1
		emit(self, false, x + spread * 30, y, spread * 210 + speedX * 0.2, -(170 + power * 420) * (1.05 - spread * spread * 0.7) * random:NextNumber(0.7, 1), random:NextNumber(0.28, 0.95), 3)
	end
	for _ = 1, math.floor(3 + power * 7) do
		emit(self, true, x + random:NextNumber(-40, 40), y + random:NextNumber(20, 90), speedX * 0.12, random:NextNumber(20, 130), random:NextNumber(0.3, 0.9), random:NextNumber(0.9, 2))
	end
end

local function spawnCatches(self: World)
	local random = self.random
	local x = self.nextCatches
	local kind = random:NextInteger(1, 5)
	if kind <= 3 then
		-- Fish jumping out of the river in one arc.
		local width, height = random:NextNumber(360, 500), random:NextNumber(150, 320)
		for i = 0, 5 do
			local t = i / 5 * 2 - 1
			table.insert(self.catches, { x = x + (t + 1) / 2 * width, y = -30 - height * (1 - t * t), phase = i * 0.5, tilt = math.atan2(height * 4 * t, width) })
		end
		x += width
	elseif kind == 4 then
		local depth = random:NextNumber(150, 320)
		for i = 0, 5 do
			local t = i / 2.5 - 1
			table.insert(self.catches, { x = x + i * 74, y = 70 + depth * (1 - t * t), phase = i * 0.5, tilt = -t * 0.7 })
		end
		x += 380
	else
		for row = 0, 1 do
			for i = 0, 3 do
				table.insert(self.catches, { x = x + i * 84 + row * 42, y = 150 + row * 56, phase = i * 0.7 + row, tilt = 0 })
			end
		end
		x += 340
	end
	self.nextCatches = x + random:NextNumber(260, 440)
end

type Body = { x: number, y: number, airborne: boolean, speedX: number, speedY: number }

function World.update(self: World, dt: number, body: Body, cameraX: number, viewWidth: number, onCatch: () -> ())
	self.time += dt
	local random, waves, time = self.random, self.waves, self.time
	local right = cameraX + viewWidth

	while self.nextCatches < right + 500 do
		spawnCatches(self)
	end
	for i = #self.catches, 1, -1 do
		local item = self.catches[i]
		if (item.x - body.x) ^ 2 + (item.y - body.y) ^ 2 < 58 * 58 then
			table.remove(self.catches, i)
			table.insert(self.bites, { x = item.x, y = item.y, age = 0 })
			onCatch()
		elseif item.x < cameraX - 80 then
			table.remove(self.catches, i)
		end
	end
	for i = #self.bites, 1, -1 do
		self.bites[i].age += dt
		if self.bites[i].age > 0.24 then
			table.remove(self.bites, i)
		end
	end

	if not body.airborne and random:NextNumber() < dt * 9 then
		emit(self, true, body.x - random:NextNumber(20, 150), body.y + random:NextNumber(-12, 12), body.speedX * 0.16, 0, random:NextNumber(0.25, 0.7), random:NextNumber(0.9, 2))
	end
	local particles = self.particles
	for i = #particles, 1, -1 do
		local p = particles[i]
		p.life += dt
		local gone = p.life >= p.span or p.x < cameraX - 60
		if p.bubble then
			p.speedY += (-95 - p.speedY) * math.min(dt * 2.4, 1)
			p.speedX *= math.exp(-dt * 1.6)
			gone = gone or p.y < waves:height(p.x) + 8
		else
			p.speedY += 640 * dt
			if p.speedY > 0 and p.y > waves:height(p.x) then
				gone = true
				waves:splash(p.x, 30 * p.size, 8)
			end
		end
		p.x += p.speedX * dt
		p.y += p.speedY * dt
		if gone then
			particles[i] = particles[#particles]
			particles[#particles] = nil
		end
	end

	for _, boat in self.boats do
		boat.x += boat.speed * dt
		if boat.x - cameraX * BOATS < -170 then
			boat.x = cameraX * BOATS + viewWidth + random:NextNumber(150, 1100)
		end
	end
	self.tramX += 74 * dt
	if self.tramX - cameraX * Look.CITY_SCROLL < -300 then
		self.tramX = cameraX * Look.CITY_SCROLL + viewWidth + random:NextNumber(200, 1500)
	end
	for _, bird in self.birds do
		bird.x += 30 * dt
		if bird.x - cameraX * 0.2 < -60 then
			bird.x += viewWidth + 500
		end
	end
	local turtle, pikeAt = self.turtle, self.pike
	turtle.x += 34 * dt
	turtle.y += math.sin(time * 0.8) * 10 * dt
	if turtle.x < cameraX - 120 then
		turtle.x, turtle.y = right + random:NextNumber(400, 2200), random:NextNumber(150, 380)
	end
	pikeAt.x += 70 * dt
	if pikeAt.x < cameraX - 260 then
		pikeAt.x, pikeAt.y = right + random:NextNumber(500, 2600), random:NextNumber(440, 600)
	end

	self.shoalX += 120 * dt
	if self.shoalX < cameraX - 400 then
		self.shoalX, self.shoalY = right + random:NextNumber(400, 1400), random:NextNumber(200, 470)
		for _, minnow in self.minnows do
			minnow.x, minnow.y = self.shoalX + minnow.offsetX, self.shoalY + minnow.offsetY
			minnow.speedX, minnow.speedY = 120, 0
		end
	end
	for _, minnow in self.minnows do
		local wantX = self.shoalX + minnow.offsetX + math.sin(time * 0.9 + minnow.phase) * 26
		local wantY = self.shoalY + minnow.offsetY + math.cos(time * 1.2 + minnow.phase) * 14
		local pushX, pushY = (wantX - minnow.x) * 1.6, (wantY - minnow.y) * 1.6
		local dx, dy = minnow.x - body.x, minnow.y - body.y
		local far = dx * dx + dy * dy
		if far < 200 * 200 then
			local force = 1040 / math.max(math.sqrt(far), 24)
			pushX += dx * force
			pushY += dy * force
		end
		minnow.speedX += (pushX + (120 - minnow.speedX) * 1.8) * dt
		minnow.speedY += (pushY - minnow.speedY * 2.4) * dt
		minnow.x += minnow.speedX * dt
		minnow.y = math.max(minnow.y + minnow.speedY * dt, 50)
	end
end

local function drawWheel(self: World, canvas: Canvas, x: number, inks: Inks.Inks)
	local y = -QUAY - WHEEL_HEIGHT
	local shade, accent, body = Inks.color(inks.shade), Inks.color(inks.accent), Inks.color(inks.body)
	for _, foot in { -62, 62 } do
		canvas:drawLine(x + foot, -QUAY, x, y, { style = "stroke", strokeWidth = 7, color = shade })
	end
	local turn = self.time * 0.16
	local size = WHEEL_RADIUS * 2 + 8
	canvas:save()
	canvas:translate(x, y)
	canvas:rotate(turn % (TAU / 18))
	canvas:drawImage(self.sprites.wheel, -size / 2, -size / 2, size, size, { tint = accent })
	canvas:restore()
	for cabin = 0, 17 do
		local angle = turn + cabin * TAU / 18
		canvas:drawRect(x + math.cos(angle) * WHEEL_RADIUS - 7, y + math.sin(angle) * WHEEL_RADIUS - 2, 14, 13, { color = if cabin % 2 == 0 then body else shade })
	end
end

-- A red Tatra on the embankment.
local function drawTram(canvas: Canvas, x: number, inks: Inks.Inks)
	local accent, body, light, shade = Inks.color(inks.accent), Inks.color(inks.body), Inks.color(inks.light), Inks.color(inks.shade)
	local y = -QUAY
	canvas:drawLine(x + 52, y - 46, x + 70, y - 64, { style = "stroke", strokeWidth = 2.4, color = shade })
	canvas:drawRoundRect(x, y - 48, 132, 42, 9, { color = body })
	canvas:drawRect(x, y - 25, 132, 17, { color = accent })
	for window = 0, 5 do
		canvas:drawRect(x + 8 + window * 20, y - 42, 15, 14, { color = light })
	end
	for _, wheel in { 24, 42, 92, 110 } do
		canvas:drawCircle(x + wheel, y - 5, 5.5, { color = shade })
	end
end

local rowHull = Sklo.Path.new():moveTo(-64, -16):lineTo(66, -18):lineTo(50, 12):lineTo(-48, 12):close()

local function drawBoat(self: World, canvas: Canvas, boat: Boat, x: number, at: number, inks: Inks.Inks)
	local accent, body, shade = Inks.color(inks.accent), Inks.color(inks.body), Inks.color(inks.shade)
	local pull = math.sin(self.time * 2.1 + boat.x * 0.01)
	canvas:save()
	canvas:translate(x, self.waves:height(at))
	canvas:rotate(math.atan(self.waves:slope(at)) * 0.7)
	if boat.pedal then
		-- A pedal boat: two floats, a seat, two people and a flat roof.
		canvas:drawRoundRect(-62, -10, 124, 18, 9, { color = accent })
		canvas:drawRect(-46, -20, 92, 11, { color = body })
		for _, rider in { -18, 14 } do
			canvas:drawRect(rider - 9, -46, 18, 28, { color = shade })
			canvas:drawCircle(rider, -56, 8.5, { color = shade })
		end
		canvas:drawRect(-44, -84, 88, 7, { color = accent })
		canvas:drawRect(-42, -84, 4, 66, { color = shade })
		canvas:drawRect(38, -84, 4, 66, { color = shade })
	else
		canvas:drawRect(-14 + pull * 4, -46, 19, 32, { color = body })
		canvas:drawCircle(-4 + pull * 7, -56, 9, { color = shade })
		canvas:drawPath(rowHull, { color = shade })
		canvas:drawRect(-57, -14, 116, 6, { color = accent })
		canvas:drawLine(-2 + pull * 6, -28, 40 - pull * 30, 13, { style = "stroke", strokeWidth = 3.6, color = body })
	end
	canvas:restore()
end

-- Between the city and the river. The canvas origin is the left of the screen at the waterline.
function World.drawShore(self: World, canvas: Canvas, cameraX: number, viewWidth: number, inks: Inks.Inks)
	local city = cameraX * Look.CITY_SCROLL
	local wheel = (WHEEL_X - city) % Look.TILE
	if wheel > viewWidth + 200 then
		wheel -= Look.TILE
	end
	if wheel > -200 then
		drawWheel(self, canvas, wheel, inks)
	end
	local tram = self.tramX - city
	if tram > -300 and tram < viewWidth + 40 then
		drawTram(canvas, tram, inks)
		drawTram(canvas, tram - 140, inks)
	end
	for _, boat in self.boats do
		local x = boat.x - cameraX * BOATS
		if x > -120 and x < viewWidth + 120 then
			drawBoat(self, canvas, boat, x, x + cameraX, inks)
		end
	end
end

local function drawTurtle(canvas: Canvas, x: number, y: number, time: number, color: Color3)
	local stroke = math.sin(time * 3) * 12
	canvas:drawPath(Sklo.Path.new():moveTo(x - 40, y):cubicTo(x - 34, y - 36, x + 26, y - 36, x + 34, y):lineTo(x + 58, y - 10):lineTo(x + 66, y):lineTo(x + 56, y + 8):lineTo(x + 28, y + 7):lineTo(x - 48, y + 7):close(), { color = color })
	canvas:drawLine(x + 18, y + 4, x + 6, y + 26 + stroke, { style = "stroke", strokeWidth = 9, color = color })
	canvas:drawLine(x - 24, y + 4, x - 40, y + 20 - stroke * 0.6, { style = "stroke", strokeWidth = 8, color = color })
end

-- Over the river, in world coordinates between `top` and `bottom`.
function World.drawFront(self: World, canvas: Canvas, cameraX: number, viewWidth: number, top: number, bottom: number, inks: Inks.Inks)
	local time, sprites = self.time, self.sprites
	local right = cameraX + viewWidth
	local bed, crest, prey = Inks.color(inks.bed), Inks.color(inks.crest), Inks.color(inks.fish)

	if not inks.raining and top < -330 then
		for _, bird in self.birds do
			local x = bird.x + cameraX * 0.8
			if x > cameraX - 40 and x < right + 40 then
				local lift = math.round(math.sin(time * 7 + bird.phase) * 3) * 2.4
				canvas:drawPath(Sklo.Path.new():moveTo(x - 17, bird.y - lift):lineTo(x, bird.y + 4):lineTo(x + 17, bird.y - lift), { style = "stroke", strokeWidth = 4.4, color = Inks.color(inks.text) })
			end
		end
	end

	local turtle, pikeAt = self.turtle, self.pike
	if pikeAt.x > cameraX - 220 and pikeAt.x < right + 20 and pikeAt.y < bottom + 40 then
		canvas:drawImage(sprites.pike, pikeAt.x, pikeAt.y + math.sin(time) * 6, 210, 52, { tint = bed, snap = true })
	end
	if turtle.x > cameraX - 90 and turtle.x < right + 60 and turtle.y < bottom + 50 then
		drawTurtle(canvas, turtle.x, turtle.y, time, bed)
	end
	for _, minnow in self.minnows do
		if minnow.x > cameraX - 30 and minnow.x < right + 30 and minnow.y < bottom + 20 then
			canvas:save()
			canvas:translate(minnow.x, minnow.y)
			canvas:rotate(math.clamp(math.atan2(minnow.speedY, math.abs(minnow.speedX) + 40), -1, 1))
			canvas:scale(if minnow.speedX < -20 then -1 else 1, 1)
			canvas:drawImage(sprites.minnow, -15, -5.5, 30, 11, { tint = bed })
			canvas:restore()
		end
	end

	for _, item in self.catches do
		if item.x > cameraX - 40 and item.x < right + 40 and item.y > top - 40 and item.y < bottom + 40 then
			canvas:save()
			canvas:translate(item.x, item.y + math.sin(time * 2.4 + item.phase) * 6)
			canvas:rotate(item.tilt + math.sin(time * 6 + item.phase * 2) * 0.12)
			canvas:drawImage(sprites.fish, -29, -15, 58, 30, { tint = prey })
			canvas:restore()
		end
	end
	for _, bite in self.bites do
		-- Short bars fly outwards, thinner as they go.
		local t = bite.age / 0.24
		for ray = 0, 5 do
			local angle = ray / 6 * TAU + 0.3
			local dx, dy = math.cos(angle), math.sin(angle)
			local near, reach = 16 + t * 34, 30 + t * 44
			canvas:drawLine(bite.x + dx * near, bite.y + dy * near, bite.x + dx * reach, bite.y + dy * reach, { style = "stroke", strokeWidth = 7 * (1 - t) + 1, color = prey })
		end
	end
	for _, p in self.particles do
		local size = 30 * p.size
		if p.bubble then
			canvas:drawImage(sprites.ring, p.x - size / 2, p.y - size / 2, size, size, { tint = crest })
		else
			canvas:drawImage(sprites.dot, p.x - size / 2, p.y - size / 2, size, size, { tint = crest })
		end
	end
end

return World
