--!strict
--!native
--!optimize 2

-- The dolphin. It steers underwater and flies as thrown in the air. Its body follows the path of its
-- head, so it bends through turns on its own.
local Waves = require("./Waves")

local GRAVITY = 640
local CRUISE = 560
local TOP_SPEED = 1080
local DIVE_LIMIT = 610
local TRAIL = 96

-- Body radius by distance from the snout.
local SPINE = { 0, 20, 38, 62, 92, 122, 150, 176 }
local RADII = { 4.5, 8.5, 20, 27.5, 28.5, 21, 11.5, 6 }

local Dolphin = {}
Dolphin.__index = Dolphin

-- Tapered capsules of the body: ax, ay, radius, bx, by, radius as f32.
Dolphin.STRIDE = 24
Dolphin.PARTS = 14

export type Dolphin = typeof(setmetatable(
	{} :: {
		x: number,
		y: number,
		speedX: number,
		speedY: number,
		angle: number,
		airborne: boolean,
		-- Highest point of the current leap, as a positive height.
		peak: number,
		airTime: number,
		phase: number,
		trailX: { number },
		trailY: { number },
		body: buffer,
		eyeX: number,
		eyeY: number,
	},
	Dolphin
))

export type Event = "leap" | "land" | nil

function Dolphin.new(x: number, y: number): Dolphin
	local self = setmetatable({
		x = x,
		y = y,
		speedX = CRUISE,
		speedY = 0,
		angle = 0,
		airborne = false,
		peak = 0,
		airTime = 0,
		phase = 0,
		trailX = table.create(TRAIL, 0),
		trailY = table.create(TRAIL, y),
		body = buffer.create(Dolphin.PARTS * Dolphin.STRIDE),
		eyeX = 0,
		eyeY = 0,
	}, Dolphin)
	for i = 1, TRAIL do
		self.trailX[i] = x - (i - 1) * 6
	end
	return self
end

function Dolphin.speed(self: Dolphin): number
	return math.sqrt(self.speedX ^ 2 + self.speedY ^ 2)
end

function Dolphin.update(self: Dolphin, dt: number, waves: Waves.Waves, diving: boolean): Event
	local event: Event = nil
	local depth = self.y - waves:height(self.x)
	if self.airborne then
		self.speedY += GRAVITY * dt
		self.airTime += dt
		self.peak = math.max(self.peak, -self.y)
		self.angle = math.atan2(self.speedY, self.speedX)
		if depth > 6 and self.speedY > 0 then
			self.airborne = false
			event = "land"
		end
	else
		local speed = Dolphin.speed(self)
		-- Holding noses down; letting go turns up towards the surface, more steeply from deeper water.
		local target = if diving then 0.98 else -0.45 - math.clamp(depth / 260, 0, 1) * 0.6
		if diving and depth > DIVE_LIMIT - 200 then
			target *= math.clamp((DIVE_LIMIT - depth) / 200, -0.2, 1)
		end
		local turn = target - self.angle
		self.angle += math.clamp(turn * 6.5, -3.1, 3.1) * dt
		-- Going down gathers speed and coming up keeps it, so a deeper dive makes a higher leap.
		local push = if diving then 460 else 300
		speed += (push * math.abs(math.sin(self.angle)) - (speed - CRUISE) * 0.55) * dt
		speed = math.clamp(speed, CRUISE * 0.8, TOP_SPEED)
		self.speedX, self.speedY = math.cos(self.angle) * speed, math.sin(self.angle) * speed
		if depth < -8 and self.speedY < 0 then
			self.airborne = true
			self.airTime, self.peak = 0, 0
			event = "leap"
		end
	end
	self.x += self.speedX * dt
	self.y += self.speedY * dt
	self.phase += dt * (if self.airborne then 7 else 6 + Dolphin.speed(self) * 0.012)

	-- Remember the path of the head every few units.
	local trailX, trailY = self.trailX, self.trailY
	if (self.x - trailX[2]) ^ 2 + (self.y - trailY[2]) ^ 2 >= 36 then
		table.move(trailX, 1, TRAIL - 1, 2)
		table.move(trailY, 1, TRAIL - 1, 2)
	end
	trailX[1], trailY[1] = self.x, self.y
	return event
end

-- Point on the remembered path `distance` units behind the head.
local function along(self: Dolphin, distance: number): (number, number)
	local trailX, trailY = self.trailX, self.trailY
	local x, y = trailX[1], trailY[1]
	for i = 2, TRAIL do
		local nx, ny = trailX[i], trailY[i]
		local step = math.sqrt((nx - x) ^ 2 + (ny - y) ^ 2)
		if step >= distance then
			local t = if step > 0 then distance / step else 0
			return x + (nx - x) * t, y + (ny - y) * t
		end
		distance -= step
		x, y = nx, ny
	end
	return x, y
end

-- Rebuilds the body relative to `originX`, `originY`.
function Dolphin.pose(self: Dolphin, originX: number, originY: number)
	local body = self.body
	local part = 0
	local function add(ax: number, ay: number, ar: number, bx: number, by: number, br: number)
		local at = part * Dolphin.STRIDE
		buffer.writef32(body, at, ax - originX)
		buffer.writef32(body, at + 4, ay - originY)
		buffer.writef32(body, at + 8, ar)
		buffer.writef32(body, at + 12, bx - originX)
		buffer.writef32(body, at + 16, by - originY)
		buffer.writef32(body, at + 20, br)
		part += 1
	end

	local count = #SPINE
	local px, py = table.create(count, 0), table.create(count, 0)
	for i, distance in SPINE do
		px[i], py[i] = along(self, distance)
	end
	-- Swimming sways the tail.
	local nx, ny = table.create(count, 0), table.create(count, 0)
	for i = 1, count do
		local a, b = math.max(i - 1, 1), math.min(i + 1, count)
		local dx, dy = px[a] - px[b], py[a] - py[b]
		local length = math.max(math.sqrt(dx * dx + dy * dy), 0.001)
		-- Points out of the dolphin's back.
		nx[i], ny[i] = dy / length, -dx / length
	end
	for i, distance in SPINE do
		local sway = math.sin(self.phase - distance * 0.022) * 15 * (distance / 176) ^ 2
		px[i] += nx[i] * sway
		py[i] += ny[i] * sway
	end
	for i = 1, count - 1 do
		add(px[i], py[i], RADII[i], px[i + 1], py[i + 1], RADII[i + 1])
	end

	-- A point `back` units behind joint `i` and `out` units along its back.
	local function at(i: number, back: number, out: number): (number, number)
		return px[i] + ny[i] * back + nx[i] * out, py[i] - nx[i] * back + ny[i] * out
	end
	local ax, ay = at(5, -10, 20)
	local bx, by = at(5, 14, 42)
	local cx, cy = at(5, 31, 51)
	add(ax, ay, 10, bx, by, 5)
	add(bx, by, 5, cx, cy, 1.6)

	local flap = math.sin(self.phase * 0.5) * 6
	ax, ay = at(4, -2, -16)
	bx, by = at(4, 20, -40 + flap)
	cx, cy = at(4, 38, -50 + flap * 1.6)
	add(ax, ay, 9, bx, by, 6)
	add(bx, by, 6, cx, cy, 1.8)

	local beat = math.sin(self.phase - 4.4) * 9
	ax, ay = at(count, 2, 0)
	bx, by = at(count, 30, 25 + beat)
	add(ax, ay, 6, bx, by, 2.4)
	bx, by = at(count, 32, -19 + beat)
	add(ax, ay, 6, bx, by, 2.4)
	-- The brow gives the head its shape.
	ax, ay = at(3, 0, 5)
	bx, by = at(3, 14, 6)
	add(ax, ay, 17, bx, by, 21)

	self.eyeX, self.eyeY = at(3, -1, 3)
	self.eyeX -= originX
	self.eyeY -= originY
end

return Dolphin
