--!strict
--!native
--!optimize 2

-- Paint shaders: linear, radial and sweep gradients, plus image fills.
-- Linear and radial gradients are drawn by the engine from a small strip or disc. Dithered and
-- sweep gradients are evaluated per pixel, so keep those for artwork that is cached.
local Cache = require("./Cache")
local Hash = require("./Hash")

export type Stop = { offset: number, color: Color3, alpha: number? }

local LINEAR, RADIAL, SWEEP, IMAGE = 1, 2, 3, 4
local OVERWRITE = Enum.ImageCombineType.Overwrite
local MAX_SIZE = 1024

local Gradient = {}
Gradient.__index = Gradient

export type Gradient = typeof(setmetatable(
	{} :: {
		kind: number,
		id: number,
		dither: boolean,
		offsets: { number },
		colors: { vector },
		alphas: { number },
		stopsHash1: number,
		stopsHash2: number,
		x0: number,
		y0: number,
		x1: number,
		y1: number,
		source: any,
		tile: boolean,
	},
	Gradient
))

-- 8x8 Bayer matrix, scaled to -0.5..0.5 of one 8-bit step.
local BAYER: { number } = {}
for y = 0, 7 do
	for x = 0, 7 do
		local value, q = 0, bit32.bxor(x, y)
		for bit = 0, 2 do
			value = value * 4 + bit32.extract(q, bit) * 2 + bit32.extract(y, bit)
		end
		BAYER[y * 8 + x + 1] = (value + 0.5) / 64 - 0.5
	end
end

local function create(kind: number, stops: { Stop }?, x0: number, y0: number, x1: number, y1: number, dither: boolean?): Gradient
	local offsets: { number }, colors: { vector }, alphas: { number } = {}, {}, {}
	local h1, h2 = Hash.SEED1, Hash.SEED2
	for i, stop in stops or {} do
		offsets[i] = stop.offset
		colors[i] = vector.create(stop.color.R * 255, stop.color.G * 255, stop.color.B * 255)
		alphas[i] = (stop.alpha or 1) * 255
		h1, h2 = Hash.mix(h1, h2, stop.offset)
		h1, h2 = Hash.mix(h1, h2, colors[i].x)
		h1, h2 = Hash.mix(h1, h2, colors[i].y)
		h1, h2 = Hash.mix(h1, h2, colors[i].z)
		h1, h2 = Hash.mix(h1, h2, alphas[i])
	end
	return setmetatable({
		kind = kind,
		id = Cache.nextId(),
		dither = dither == true,
		offsets = offsets,
		colors = colors,
		alphas = alphas,
		stopsHash1 = h1,
		stopsHash2 = h2,
		x0 = x0,
		y0 = y0,
		x1 = x1,
		y1 = y1,
		source = nil,
		tile = false,
	}, Gradient)
end

local function checkStops(stops: { Stop })
	if #stops < 2 then
		error("Sklo gradients need at least two stops", 3)
	end
end

-- Colour runs from (x0, y0) to (x1, y1), in the canvas coordinates active when drawing.
function Gradient.linear(x0: number, y0: number, x1: number, y1: number, stops: { Stop }, dither: boolean?): Gradient
	checkStops(stops)
	return create(LINEAR, stops, x0, y0, x1, y1, dither)
end

function Gradient.radial(cx: number, cy: number, radius: number, stops: { Stop }, dither: boolean?): Gradient
	checkStops(stops)
	return create(RADIAL, stops, cx, cy, radius, 0, dither)
end

-- Sweeps clockwise around (cx, cy), starting at `startAngle` radians.
function Gradient.sweep(cx: number, cy: number, startAngle: number, stops: { Stop }): Gradient
	checkStops(stops)
	return create(SWEEP, stops, cx, cy, startAngle, 0, false)
end

-- Fills with a Bitmap whose top-left sits at (x, y), scaled by `scale` and optionally repeated.
function Gradient.image(bitmap: any, x: number?, y: number?, scale: number?, tile: boolean?): Gradient
	local self = create(IMAGE, nil, x or 0, y or 0, scale or 1, 0, false)
	self.source = bitmap
	self.tile = tile == true
	return self
end

function Gradient.hash(self: Gradient, h1: number, h2: number): (number, number)
	h1, h2 = Hash.fold(h1, h2, self.stopsHash1, self.stopsHash2)
	h1, h2 = Hash.mix(h1, h2, self.kind + (if self.dither then 8 else 0) + (if self.tile then 16 else 0))
	h1, h2 = Hash.mix(h1, h2, self.x0)
	h1, h2 = Hash.mix(h1, h2, self.y0)
	h1, h2 = Hash.mix(h1, h2, self.x1)
	h1, h2 = Hash.mix(h1, h2, self.y1)
	if self.source then
		h1, h2 = Hash.mix(h1, h2, self.source.id)
		h1, h2 = Hash.mix(h1, h2, self.source.version)
	end
	return h1, h2
end

-- Colour in 0..255 and alpha in 0..255 at position t, clamped to the end stops.
function Gradient.sample(self: Gradient, t: number): (vector, number)
	local offsets, colors, alphas = self.offsets, self.colors, self.alphas
	local n = #offsets
	if t <= offsets[1] then
		return colors[1], alphas[1]
	end
	for i = 2, n do
		if t < offsets[i] then
			local mixAmount = (t - offsets[i - 1]) / (offsets[i] - offsets[i - 1])
			return colors[i - 1] + (colors[i] - colors[i - 1]) * mixAmount,
				alphas[i - 1] + (alphas[i] - alphas[i - 1]) * mixAmount
		end
	end
	return colors[n], alphas[n]
end

local function pack(color: vector, alpha: number): number
	return (color.x + 0.5) // 1
		+ (color.y + 0.5) // 1 * 256
		+ (color.z + 0.5) // 1 * 65536
		+ (alpha + 0.5) // 1 * 16777216
end

local function fillSolid(image: EditableImage, color: vector, alpha: number)
	image:DrawRectangle(
		Vector2.zero,
		image.Size,
		Color3.fromRGB(color.x + 0.5, color.y + 0.5, color.z + 0.5),
		1 - alpha / 255,
		OVERWRITE
	)
end

-- Evaluates t(x, y) for every pixel and writes dithered colours.
local function perPixel(self: Gradient, image: EditableImage, width: number, height: number, evaluate: (number, number) -> number)
	local pixels = buffer.create(width * height * 4)
	local lutColor: { vector } = table.create(1025, vector.zero)
	local lutAlpha: { number } = table.create(1025, 0)
	for i = 0, 1024 do
		lutColor[i + 1], lutAlpha[i + 1] = self:sample(i / 1024)
	end
	local writeu8 = buffer.writeu8
	for y = 0, height - 1 do
		local row = y * width * 4
		local bayerRow = y % 8 * 8 + 1
		for x = 0, width - 1 do
			local t = evaluate(x + 0.5, y + 0.5)
			local at = (t < 0 and 0 or t > 1 and 1 or t) * 1024
			local index = at // 1
			local color, alpha = lutColor[index + 1], lutAlpha[index + 1]
			if index < 1024 then
				local part = at - index
				color += (lutColor[index + 2] - color) * part
				alpha += (lutAlpha[index + 2] - alpha) * part
			end
			local noise = BAYER[bayerRow + x % 8] + 0.5
			local o = row + x * 4
			writeu8(pixels, o, math.min(color.x + noise, 255))
			writeu8(pixels, o + 1, math.min(color.y + noise, 255))
			writeu8(pixels, o + 2, math.min(color.z + noise, 255))
			writeu8(pixels, o + 3, math.min(alpha + 0.5, 255))
		end
	end
	image:WritePixelsBuffer(Vector2.zero, Vector2.new(width, height), pixels)
end

-- Vertical and horizontal gradients. The dither pattern repeats every 8 pixels, so 8 pixels per
-- step are computed and the rest are copies: smoother than a plain strip and just as cheap.
local function axisAligned(self: Gradient, image: EditableImage, width: number, height: number, gx: number, gy: number, g0: number)
	local stride = width * 4
	local pixels = buffer.create(stride * height)
	local writeu8, copy = buffer.writeu8, buffer.copy
	local vertical = math.abs(gy) > math.abs(gx)
	local steps, across = height, math.min(8, width)
	local stepBytes, acrossBytes = stride, 4
	if not vertical then
		steps, across = width, math.min(8, height)
		stepBytes, acrossBytes = 4, stride
	end
	for i = 0, steps - 1 do
		local color, alpha = self:sample((if vertical then gy else gx) * (i + 0.5) + g0)
		for j = 0, across - 1 do
			local noise = BAYER[i % 8 * 8 + j + 1] + 0.5
			local at = i * stepBytes + j * acrossBytes
			writeu8(pixels, at, math.min(color.x + noise, 255))
			writeu8(pixels, at + 1, math.min(color.y + noise, 255))
			writeu8(pixels, at + 2, math.min(color.z + noise, 255))
			writeu8(pixels, at + 3, math.min(alpha + 0.5, 255))
		end
		if vertical then
			local row, filled = i * stride, across * 4
			while filled < stride do
				local count = math.min(filled, stride - filled)
				copy(pixels, row + filled, pixels, row, count)
				filled += count
			end
		end
	end
	if not vertical then
		local filled, total = across * stride, stride * height
		while filled < total do
			local count = math.min(filled, total - filled)
			copy(pixels, filled, pixels, 0, count)
			filled += count
		end
	end
	image:WritePixelsBuffer(Vector2.zero, Vector2.new(width, height), pixels)
end

local function radialDisc(self: Gradient, deviceRadius: number): EditableImage
	-- Smooth gradients survive upscaling, so discs are capped at 256 pixels and shared by size.
	local size = 16
	while size < deviceRadius * 2 and size < 256 do
		size *= 2
	end
	local h1, h2 = Hash.fold(Hash.SEED1, Hash.SEED2, self.stopsHash1, self.stopsHash2)
	h1, h2 = Hash.mix(h1, h2, size)
	local key = Hash.key(h1, h2)
	local cached = Cache.get(key, true)
	if cached then
		return cached.image
	end
	local pixels = buffer.create(size * size * 4)
	local half = size / 2
	-- One quadrant is evaluated and mirrored.
	for y = 0, half - 1 do
		local dy = (half - 0.5 - y) / half
		for x = 0, half - 1 do
			local dx = (half - 0.5 - x) / half
			local pixel = pack(self:sample(math.sqrt(dx * dx + dy * dy)))
			local mx, my = size - 1 - x, size - 1 - y
			buffer.writeu32(pixels, (y * size + x) * 4, pixel)
			buffer.writeu32(pixels, (y * size + mx) * 4, pixel)
			buffer.writeu32(pixels, (my * size + x) * 4, pixel)
			buffer.writeu32(pixels, (my * size + mx) * 4, pixel)
		end
	end
	local image = Cache.createImage(size, size)
	image:WritePixelsBuffer(Vector2.zero, Vector2.new(size, size), pixels)
	Cache.put(key, image, size, size, 0, 0, true)
	return image
end

-- Fills the whole image. The matrix maps canvas coordinates to image pixels.
function Gradient.paint(
	self: Gradient,
	image: EditableImage,
	width: number,
	height: number,
	a: number,
	b: number,
	c: number,
	d: number,
	e: number,
	f: number
)
	local kind = self.kind
	if kind == IMAGE then
		local bitmap = self.source
		local scale = self.x1
		local scaleX, scaleY = math.sqrt(a * a + b * b) * scale, math.sqrt(c * c + d * d) * scale
		local rotation = math.deg(math.atan2(b, a))
		local determinant = a * d - b * c
		local options = { CombineType = OVERWRITE }
		local minI, maxI, minJ, maxJ = 0, 0, 0, 0
		if self.tile then
			minI, minJ, maxI, maxJ = math.huge, math.huge, -math.huge, -math.huge
			for corner = 0, 3 do
				local px, py = (corner % 2) * width - e, (corner // 2) * height - f
				local i = ((d * px - c * py) / determinant - self.x0) / (bitmap.width * scale)
				local j = ((a * py - b * px) / determinant - self.y0) / (bitmap.height * scale)
				minI, maxI = math.min(minI, i // 1), math.max(maxI, i // 1)
				minJ, maxJ = math.min(minJ, j // 1), math.max(maxJ, j // 1)
			end
		end
		for j = minJ :: number, maxJ :: number do
			for i = minI :: number, maxI :: number do
				for _, tile in bitmap.tiles do
					local x = self.x0 + (i * bitmap.width + tile.x + tile.width / 2) * scale
					local y = self.y0 + (j * bitmap.height + tile.y + tile.height / 2) * scale
					image:DrawImageTransformed(
						Vector2.new(a * x + c * y + e, b * x + d * y + f),
						Vector2.new(scaleX, if determinant < 0 then -scaleY else scaleY),
						rotation,
						tile.image,
						options
					)
				end
			end
		end
		return
	end

	local determinant = a * d - b * c
	if determinant == 0 then
		return
	end
	local ia, ib, ic, id = d / determinant, -b / determinant, -c / determinant, a / determinant
	local ie, jf = -(ia * e + ic * f), -(ib * e + id * f)

	if kind == LINEAR then
		local dx, dy = self.x1 - self.x0, self.y1 - self.y0
		local lengthSquared = dx * dx + dy * dy
		if lengthSquared == 0 then
			fillSolid(image, self:sample(1))
			return
		end
		-- t is linear in image space: t = gx * X + gy * Y + g0.
		local gx = (ia * dx + ib * dy) / lengthSquared
		local gy = (ic * dx + id * dy) / lengthSquared
		local g0 = ((ie - self.x0) * dx + (jf - self.y0) * dy) / lengthSquared
		if math.abs(gx) < math.abs(gy) * 1e-6 or math.abs(gy) < math.abs(gx) * 1e-6 then
			axisAligned(self, image, width, height, gx, gy, g0)
			return
		end
		if self.dither then
			perPixel(self, image, width, height, function(x, y)
				return gx * x + gy * y + g0
			end)
			return
		end
		local slope = math.sqrt(gx * gx + gy * gy)
		local spanX, spanY = gx * width, gy * height
		local tMin = g0 + math.min(spanX, 0) + math.min(spanY, 0) - slope
		local tMax = g0 + math.max(spanX, 0) + math.max(spanY, 0) + slope
		local length = (tMax - tMin) / slope
		local samples = math.clamp(math.ceil(length), 2, MAX_SIZE)
		local pixels = buffer.create(samples * 4)
		for i = 0, samples - 1 do
			buffer.writeu32(pixels, i * 4, pack(self:sample(tMin + (i + 0.5) / samples * (tMax - tMin))))
		end
		local strip = Cache.createImage(samples, 1)
		strip:WritePixelsBuffer(Vector2.zero, Vector2.new(samples, 1), pixels)
		local centerX, centerY = width / 2, height / 2
		local shift = ((tMin + tMax) / 2 - (gx * centerX + gy * centerY + g0)) / (slope * slope)
		image:DrawImageTransformed(
			Vector2.new(centerX + gx * shift, centerY + gy * shift),
			Vector2.new(length / samples, width + height + 4),
			math.deg(math.atan2(gy, gx)),
			strip,
			{ CombineType = OVERWRITE }
		)
		strip:Destroy()
	elseif kind == RADIAL then
		local radius = math.max(self.x1, 1e-6)
		if self.dither then
			local cx, cy = self.x0, self.y0
			perPixel(self, image, width, height, function(x, y)
				local lx, ly = ia * x + ic * y + ie - cx, ib * x + id * y + jf - cy
				return math.sqrt(lx * lx + ly * ly) / radius
			end)
			return
		end
		local scaleX, scaleY = math.sqrt(a * a + b * b) * radius, math.sqrt(c * c + d * d) * radius
		local disc = radialDisc(self, math.max(scaleX, scaleY))
		local size = disc.Size.X
		fillSolid(image, self:sample(1))
		image:DrawImageTransformed(
			Vector2.new(a * self.x0 + c * self.y0 + e, b * self.x0 + d * self.y0 + f),
			Vector2.new(scaleX * 2 / size, scaleY * 2 / size),
			math.deg(math.atan2(b, a)),
			disc,
			{ CombineType = OVERWRITE }
		)
	else
		local cx, cy, start = self.x0, self.y0, self.x1
		perPixel(self, image, width, height, function(x, y)
			local lx, ly = ia * x + ic * y + ie - cx, ib * x + id * y + jf - cy
			return (math.atan2(ly, lx) - start) / (2 * math.pi) % 1
		end)
	end
end

return Gradient
