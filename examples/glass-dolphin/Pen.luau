--!strict

-- Draws onto the four plates of a print at once. Later shapes cover earlier ones, as if everything were
-- painted on one sheet: putting an ink down also cuts its shape out of the plates printed above it.
-- Heights count upwards from the ground.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))

type Canvas = Sklo.Canvas

export type Ink = "body" | "shade" | "accent" | "light"
export type Draw = (canvas: Canvas) -> ()
export type Plates = { [Ink]: { Draw } }

-- In printing order: what comes later lies on top.
local ORDER: { Ink } = { "body", "shade", "accent", "light" }
local WHITE = Color3.new(1, 1, 1)
local FILL: Sklo.Paint = { color = WHITE }
local CUT: Sklo.Paint = { color = WHITE, blend = "erase" }

local Pen = {}
Pen.__index = Pen

export type Pen = typeof(setmetatable({} :: { plates: Plates, x: number, ground: number }, Pen))

function Pen.plates(): Plates
	return { body = {}, shade = {}, accent = {}, light = {} }
end

-- A pen whose x = 0 is at `x`, standing on canvas height `ground`.
function Pen.new(plates: Plates, x: number, ground: number): Pen
	return setmetatable({ plates = plates, x = x, ground = ground }, Pen)
end

local function put(self: Pen, ink: Ink, draw: (canvas: Canvas, cut: boolean) -> ())
	local reached = false
	for _, name in ORDER do
		if name == ink or reached then
			local cut = reached
			reached = true
			table.insert(self.plates[name], function(canvas: Canvas)
				canvas:save()
				canvas:translate(self.x, self.ground)
				draw(canvas, cut)
				canvas:restore()
			end)
		end
	end
end

function Pen.path(self: Pen, ink: Ink, path: Sklo.Path)
	put(self, ink, function(canvas, cut)
		canvas:drawPath(path, if cut then CUT else FILL)
	end)
end

-- `bottom` is the height the box stands at.
function Pen.box(self: Pen, ink: Ink, x: number, bottom: number, width: number, height: number)
	put(self, ink, function(canvas, cut)
		canvas:drawRect(x, -bottom - height, width, height, if cut then CUT else FILL)
	end)
end

-- Pairs of x and height.
function Pen.poly(self: Pen, ink: Ink, points: { number })
	local flipped = table.clone(points)
	for i = 2, #flipped, 2 do
		flipped[i] = -flipped[i]
	end
	Pen.path(self, ink, Sklo.Path.new():addPolygon(flipped))
end

function Pen.line(self: Pen, ink: Ink, x0: number, h0: number, x1: number, h1: number, width: number)
	put(self, ink, function(canvas, cut)
		canvas:drawLine(x0, -h0, x1, -h1, { style = "stroke", strokeWidth = width, color = WHITE, blend = if cut then "erase" else nil })
	end)
end

function Pen.disc(self: Pen, ink: Ink, x: number, height: number, radius: number)
	put(self, ink, function(canvas, cut)
		canvas:drawCircle(x, -height, radius, if cut then CUT else FILL)
	end)
end

local function arch(path: Sklo.Path, left: number, bottom: number, width: number, height: number)
	local r = width / 2
	local top = -bottom - height
	-- 0.5523 makes a cubic follow a quarter circle.
	local k = r * 0.5523
	path:moveTo(left, -bottom)
		:lineTo(left, top + r)
		:cubicTo(left, top + r - k, left + r - k, top, left + r, top)
		:cubicTo(left + r + k, top, left + width, top + r - k, left + width, top + r)
		:lineTo(left + width, -bottom)
		:close()
end

-- A round-topped window or door.
function Pen.arch(self: Pen, ink: Ink, left: number, bottom: number, width: number, height: number)
	local path = Sklo.Path.new()
	arch(path, left, bottom, width, height)
	Pen.path(self, ink, path)
end

-- A round-topped gateway you can see through.
function Pen.gateway(self: Pen, ink: Ink, middle: number, bottom: number, width: number, height: number, openWidth: number, openHeight: number)
	local path = Sklo.Path.new():setEvenOdd(true)
	arch(path, middle - width / 2, bottom, width, height)
	arch(path, middle - openWidth / 2, bottom, openWidth, openHeight)
	Pen.path(self, ink, path)
end

-- A helmet dome: a full, round half.
function Pen.helmet(self: Pen, ink: Ink, middle: number, bottom: number, radius: number, height: number)
	local y = -bottom
	Pen.path(
		self,
		ink,
		Sklo.Path.new():moveTo(middle - radius, y):cubicTo(middle - radius * 1.02, y - height * 0.6, middle - radius * 0.58, y - height, middle, y - height):cubicTo(middle + radius * 0.58, y - height, middle + radius * 1.02, y - height * 0.6, middle + radius, y):close()
	)
end

-- An onion dome: narrow neck, wide belly, drawn-out tip.
function Pen.onion(self: Pen, ink: Ink, middle: number, bottom: number, radius: number, height: number)
	local y = -bottom
	Pen.path(
		self,
		ink,
		Sklo.Path.new()
			:moveTo(middle - radius * 0.62, y)
			:cubicTo(middle - radius * 1.25, y - height * 0.26, middle - radius * 1.02, y - height * 0.58, middle - radius * 0.34, y - height * 0.76)
			:cubicTo(middle - radius * 0.12, y - height * 0.84, middle, y - height * 0.92, middle, y - height)
			:cubicTo(middle, y - height * 0.92, middle + radius * 0.12, y - height * 0.84, middle + radius * 0.34, y - height * 0.76)
			:cubicTo(middle + radius * 1.02, y - height * 0.58, middle + radius * 1.25, y - height * 0.26, middle + radius * 0.62, y)
			:close()
	)
end

function Pen.cross(self: Pen, ink: Ink, middle: number, bottom: number, size: number)
	local thick = math.max(size * 0.085, 1.5)
	Pen.box(self, ink, middle - thick / 2, bottom, thick, size)
	Pen.box(self, ink, middle - size * 0.27, bottom + size * 0.6, size * 0.54, thick)
	Pen.box(self, ink, middle - size * 0.14, bottom + size * 0.8, size * 0.28, thick)
end

return Pen
