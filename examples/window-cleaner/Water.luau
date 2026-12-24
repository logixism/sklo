--!strict
--!native
--!optimize 2

-- Drops on the glass. Positions are simulated here and stamped into a map with one sprite;
-- WaterShader turns that map into refracted water.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))

type Drop = {
	x: number,
	y: number,
	radius: number,
	speed: number,
	trail: number,
	wander: number,
	stretch: number,
}

local Water = {}
Water.__index = Water

local SPRITE = 64

export type Water = typeof(setmetatable(
	{} :: {
		width: number,
		height: number,
		unit: number,
		limit: number,
		-- Drops per second.
		rain: number,
		drops: { Drop },
		-- Beads left behind by running drops; they dry up slowly.
		beads: Sklo.Bitmap,
		map: Sklo.Bitmap,
		sprite: Sklo.Bitmap,
		random: Random,
		time: number,
		pending: number,
		drying: number,
	},
	Water
))

-- One lens-shaped drop. Normals continue past the edge so that filtering never sees a hole.
local function createSprite(): Sklo.Bitmap
	local pixels = buffer.create(SPRITE * SPRITE * 4)
	local half = SPRITE / 2
	for y = 0, SPRITE - 1 do
		for x = 0, SPRITE - 1 do
			local dx, dy = (x + 0.5 - half) / (half - 1), (y + 0.5 - half) / (half - 1)
			local distance = math.sqrt(dx * dx + dy * dy)
			local limit = math.min(1, 1 / math.max(distance, 1e-3))
			local steep = math.min(distance, 1) ^ 1.6
			local nx, ny = dx * limit * steep, dy * limit * steep
			local depth = math.sqrt(math.max(0, 1 - distance * distance))
			local at = (y * SPRITE + x) * 4
			buffer.writeu8(pixels, at, 128 + nx * 127)
			buffer.writeu8(pixels, at + 1, 128 + ny * 127)
			buffer.writeu8(pixels, at + 2, depth * 255)
			buffer.writeu8(pixels, at + 3, math.clamp((1 - distance) * 2.6, 0, 1) * 255)
		end
	end
	return Sklo.Bitmap.fromPixels(pixels, SPRITE, SPRITE)
end

function Water.new(width: number, height: number, unit: number, limit: number): Water
	return setmetatable({
		width = width,
		height = height,
		unit = unit,
		limit = limit,
		rain = 7,
		drops = {},
		beads = Sklo.Bitmap.new(1, 1),
		map = Sklo.Bitmap.new(1, 1),
		sprite = createSprite(),
		random = Random.new(),
		time = 0,
		pending = 0,
		drying = 0,
	}, Water)
end

-- Matches the maps to the shader's resolution. Returns true when they were rebuilt.
function Water.fit(self: Water, pixelWidth: number, pixelHeight: number): boolean
	if self.map.width == pixelWidth and self.map.height == pixelHeight then
		return false
	end
	local beads = self.beads:resized(pixelWidth, pixelHeight)
	beads.scale = 1
	self.beads:destroy()
	self.map:destroy()
	self.beads = beads
	self.map = Sklo.Bitmap.new(pixelWidth, pixelHeight)
	return true
end

function Water.add(self: Water, x: number, y: number, radius: number)
	if #self.drops < self.limit then
		table.insert(self.drops, {
			x = x,
			y = y,
			radius = radius,
			speed = 0,
			trail = 0,
			wander = self.random:NextNumber() * 100,
			stretch = 1,
		})
	end
end

local function stamp(self: Water, canvas: Sklo.Canvas, x: number, y: number, radius: number, stretch: number)
	canvas:drawImage(self.sprite, x - radius, y - radius * stretch, radius * 2, radius * 2 * stretch)
end

-- Clears water under a moving blade described by the same corners the squeegee uses.
function Water.wipe(self: Water, corners: { number }, reach: number)
	local scale = self.beads.width / self.width
	self.beads:draw(function(canvas)
		canvas:scale(scale)
		canvas:drawPath(Sklo.Path.new():addPolygon(corners), { blend = "erase" })
	end)
	-- Distance from each drop to the blade's final edge.
	local ax, ay, bx, by = corners[3], corners[4], corners[5], corners[6]
	local ex, ey = bx - ax, by - ay
	local lengthSquared = math.max(ex * ex + ey * ey, 1)
	for i = #self.drops, 1, -1 do
		local drop = self.drops[i]
		local t = math.clamp(((drop.x - ax) * ex + (drop.y - ay) * ey) / lengthSquared, 0, 1)
		local dx, dy = drop.x - ax - ex * t, drop.y - ay - ey * t
		if dx * dx + dy * dy < (reach + drop.radius) ^ 2 then
			self.drops[i] = self.drops[#self.drops]
			self.drops[#self.drops] = nil
		end
	end
end

function Water.dab(self: Water, x: number, y: number, radius: number)
	self:wipe({ x - radius, y - radius, x - radius * 0.7, y, x + radius * 0.7, y, x + radius, y - radius }, radius * 0.7)
end

-- Mostly small drops with the occasional heavy one, in units.
function Water.randomRadius(random: Random): number
	return random:NextNumber() ^ 2.6 * 9 + 3
end

function Water.update(self: Water, dt: number)
	dt = math.min(dt, 1 / 20)
	self.time += dt
	local random, unit, drops = self.random, self.unit, self.drops

	self.pending += dt * self.rain
	while self.pending >= 1 do
		self.pending -= 1
		self:add(random:NextNumber() * self.width, random:NextNumber() ^ 1.4 * self.height, Water.randomRadius(random) * unit)
	end

	local scale = self.map.width / self.width
	local heavy = 9 * unit
	local trails: { number } = {}
	for i = #drops, 1, -1 do
		local drop = drops[i]
		if drop and drop.radius > heavy then
			-- Heavy drops creep, stick, and run in bursts.
			local grip = 0.5 + 0.5 * math.noise(self.time * 0.9, drop.wander)
			local pull = (drop.radius - heavy * 0.9) * 42 * math.max(0, grip * 1.9 - 0.55)
			drop.speed += (pull - drop.speed) * math.min(1, dt * 5)
			local move = drop.speed * dt
			drop.y += move
			drop.x += math.noise(drop.y * 0.02 / unit, drop.wander) * move * 0.55
			drop.stretch = 1 + math.min(0.55, drop.speed / (260 * unit))
			drop.trail += move
			if drop.trail > drop.radius * 1.5 then
				drop.trail = 0
				local size = drop.radius * random:NextNumber(0.24, 0.46)
				table.insert(trails, drop.x + random:NextNumber(-0.3, 0.3) * drop.radius)
				table.insert(trails, drop.y - drop.radius * drop.stretch)
				table.insert(trails, size)
				drop.radius *= 0.985
			end
			-- Swallow smaller drops on the way down.
			for j = #drops, 1, -1 do
				local other = drops[j]
				if j ~= i and other and other.radius <= drop.radius then
					local dx, dy = other.x - drop.x, other.y - drop.y
					local touch = (drop.radius + other.radius) * 0.82
					if dx * dx + dy * dy < touch * touch then
						drop.radius = math.min(19 * unit, math.sqrt(drop.radius ^ 2 + other.radius ^ 2 * 0.55))
						other.radius = 0
					end
				end
			end
		elseif drop then
			drop.radius -= dt * 0.16 * unit
		end
	end
	for i = #drops, 1, -1 do
		local drop = drops[i]
		if drop.radius < 2 * unit or drop.y > self.height + drop.radius * 2 then
			drops[i] = drops[#drops]
			drops[#drops] = nil
		end
	end

	self.drying += dt
	local dry = self.drying > 0.25
	if dry or #trails > 0 then
		self.beads:draw(function(canvas, width, height)
			if dry then
				self.drying = 0
				canvas:drawRect(0, 0, width, height, { blend = "erase", alpha = 4 / 255 })
			end
			canvas:scale(scale)
			for i = 1, #trails, 3 do
				stamp(self, canvas, trails[i], trails[i + 1], trails[i + 2], 1)
			end
		end)
	end
	self.map:clear()
	self.map:draw(function(canvas)
		canvas:drawImage(self.beads, 0, 0, nil, nil, { blend = "src", snap = true })
		canvas:scale(scale)
		for _, drop in drops do
			stamp(self, canvas, drop.x, drop.y, drop.radius, drop.stretch)
		end
	end)
end

function Water.destroy(self: Water)
	self.beads:destroy()
	self.map:destroy()
	self.sprite:destroy()
end

return Water
