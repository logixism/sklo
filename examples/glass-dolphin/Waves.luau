--!strict
--!native
--!optimize 2

-- The water surface: slow waves plus a row of springs that anything can hit. World y grows downwards
-- and calm water is at 0. Columns live in a ring, so the river never ends.
local STEP = 10
local COUNT = 512
local TENSION = 26
local DAMPING = 1.5
local SPREAD = 900

local Waves = {}
Waves.__index = Waves

export type Waves = typeof(setmetatable(
	{} :: {
		offset: { number },
		velocity: { number },
		foam: { number },
		time: number,
		first: number,
		last: number,
	},
	Waves
))

function Waves.new(): Waves
	return setmetatable({
		offset = table.create(COUNT, 0),
		velocity = table.create(COUNT, 0),
		foam = table.create(COUNT, 0),
		time = 0,
		first = 0,
		last = -1,
	}, Waves)
end

local function swell(x: number, time: number): number
	return math.sin(x * 0.0041 - time * 0.85) * 6 + math.sin(x * 0.0097 + time * 1.3) * 3.6 + math.sin(x * 0.0231 - time * 2.2) * 1.6
end

-- Surface height at `x`.
function Waves.height(self: Waves, x: number): number
	local column = x / STEP
	local left = column // 1
	local offset = self.offset
	local a = offset[left % COUNT + 1]
	return a + (offset[(left + 1) % COUNT + 1] - a) * (column - left) + swell(x, self.time)
end

function Waves.slope(self: Waves, x: number): number
	return (self:height(x + 14) - self:height(x - 14)) / 28
end

-- Pushes the surface. Positive speeds push down.
function Waves.splash(self: Waves, x: number, speed: number, radius: number)
	local reach = math.ceil(radius / STEP)
	local center = math.round(x / STEP)
	for i = -reach, reach do
		local column = center + i
		if column >= self.first and column <= self.last then
			local fall = 1 - (i / (reach + 1)) ^ 2
			local at = column % COUNT + 1
			self.velocity[at] += speed * fall
			self.foam[at] = math.min(1, self.foam[at] + math.abs(speed) * fall * 0.0022)
		end
	end
end

-- Simulates the columns between `left` and `right`.
function Waves.update(self: Waves, dt: number, left: number, right: number)
	self.time += dt
	local offset, velocity, foam = self.offset, self.velocity, self.foam
	local first, last = left // STEP, right // STEP
	last = math.min(last, first + COUNT - 2)
	-- Columns that just came into range start calm.
	for column = first, last do
		if column < self.first or column > self.last then
			local at = column % COUNT + 1
			offset[at], velocity[at], foam[at] = 0, 0, 0
		end
	end
	self.first, self.last = first, last

	local steps = math.clamp(math.ceil(dt * 120), 1, 4)
	local h = math.min(dt, 1 / 30) / steps
	local fade = math.exp(-h * DAMPING)
	for _ = 1, steps do
		local previous = 0
		for column = first, last do
			local at = column % COUNT + 1
			local value = offset[at]
			local following = if column < last then offset[(column + 1) % COUNT + 1] else 0
			velocity[at] = (velocity[at] + ((previous + following - 2 * value) * SPREAD - value * TENSION) * h) * fade
			previous = value
		end
		for column = first, last do
			local at = column % COUNT + 1
			offset[at] += velocity[at] * h
		end
	end
	local foamFade = math.exp(-dt * 1.3)
	for column = first, last do
		foam[column % COUNT + 1] *= foamFade
	end
end

-- Heights and foam for the shader: `columns` pairs of f32 across `width` units from `left`.
-- Returns the highest and lowest point as well.
function Waves.pack(self: Waves, out: buffer, columns: number, left: number, width: number): (number, number)
	local highest, lowest = math.huge, -math.huge
	local step = width / (columns - 1)
	for i = 0, columns - 1 do
		local x = left + i * step
		local y = self:height(x)
		highest = math.min(highest, y)
		lowest = math.max(lowest, y)
		buffer.writef32(out, i * 8, y)
		buffer.writef32(out, i * 8 + 4, self.foam[(x / STEP) // 1 % COUNT + 1])
	end
	return highest, lowest
end

return Waves
