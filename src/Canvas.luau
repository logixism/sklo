--!strict
--!native
--!optimize 2

-- Skia-style drawing API. Calls are resolved into cached sprites and recorded into a display list;
-- nothing is composited until the owning Surface or Bitmap flushes it.
--
-- Shapes become a coverage mask that is rasterized once, coloured by the engine, and then copied.
-- While a shape is spinning or zooming, one mask is reused through the engine's transformed draw;
-- once it settles it is rasterized exactly.
local Blur = require("./Blur")
local Cache = require("./Cache")
local Compositor = require("./Compositor")
local Font = require("./Font")
local Gradient = require("./Gradient")
local Hash = require("./Hash")
local Ops = require("./Ops")
local Path = require("./Path")
local Rasterizer = require("./Rasterizer")
local Stroke = require("./Stroke")

export type Paint = {
	color: Color3?,
	-- 0 is invisible, 1 is opaque.
	alpha: number?,
	style: ("fill" | "stroke")?,
	strokeWidth: number?,
	join: Stroke.Join?,
	cap: Stroke.Cap?,
	miterLimit: number?,
	dash: { number }?,
	dashPhase: number?,
	-- Replaces `color` with a gradient or image.
	shader: Gradient.Gradient?,
	blend: Ops.BlendMode?,
	-- Standard deviation of a Gaussian blur on the shape's edge, for glows and shadows.
	blur: number?,
}

export type LayerOptions = {
	alpha: number?,
	blend: Ops.BlendMode?,
	blur: number?,
}

export type ImageOptions = {
	alpha: number?,
	blend: Ops.BlendMode?,
	tint: Color3?,
	pixelated: boolean?,
	-- Rounds to whole pixels and keeps a ready-made copy for each size. By far the fastest way to
	-- draw large sprites. Slow movement will step, and a size that keeps changing wastes the copies.
	snap: boolean?,
}

local PATH, ROUND_RECT, OVAL, LINE, ARC, TEXT = 0, 1, 2, 3, 4, 5
local MAX_IMAGE = 1024
local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.new(1, 1, 1)
local OVERWRITE = Enum.ImageCombineType.Overwrite
local ADD = Enum.ImageCombineType.Add
local SOURCE_OVER = Enum.ImageCombineType.BlendSourceOver
local COMBINE_MULTIPLY = Enum.ImageCombineType.Multiply
local LOCK_COLOR = Enum.ImageAlphaType.LockCanvasColor
local LOCK_ALPHA = Enum.ImageAlphaType.LockCanvasAlpha
local MULTIPLY_BLEND = Ops.BLEND.multiply
-- Largest distance in pixels between a curve and its flattened edges.
local FLATNESS = 0.05
-- Frames a transform must hold still before its shape is rasterized exactly again.
local SETTLE_FRAMES = 8
-- Masks above this many pixels are discarded after use instead of being cached.
local LARGE_MASK = 65536
-- Bytes of new sprites a recording may hold before it is composited early.
local FLUSH_BYTES = 6 * 1024 * 1024
-- Sprites up to this many pixels across are cached at their final size and position.
local SMALL_SPRITE = 128
-- Same for sprites that ask to be snapped to whole pixels, which need only one copy.
local LARGE_SPRITE = 512
-- Bitmaps up to this many pixels are prepared for filtering automatically.
local MAX_AUTO_BLEED = 65536

type Shape = {
	kind: number,
	path: Path.Path?,
	p1: number,
	p2: number,
	p3: number,
	font: Font.Font?,
	layout: Font.Layout?,
	-- Shape-local origin in canvas coordinates.
	x: number,
	y: number,
	-- Zero fills the shape.
	strokeWidth: number,
	-- Local bounds before stroke and blur.
	x0: number,
	y0: number,
	x1: number,
	y1: number,
	hash1: number,
	hash2: number,
}

type State = {
	a: number,
	b: number,
	c: number,
	d: number,
	e: number,
	f: number,
	clipX0: number,
	clipY0: number,
	clipX1: number,
	clipY1: number,
	alpha: number,
	layerDepth: number,
}

type Layer = {
	ops: Ops.Ops,
	parent: Ops.Ops,
	x0: number,
	y0: number,
	x1: number,
	y1: number,
	alpha: number,
	blend: number,
	blur: number,
	-- Clip shape and the matrix it was set with.
	clip: Shape?,
	a: number,
	b: number,
	c: number,
	d: number,
	e: number,
	f: number,
}

local Canvas = {}
Canvas.__index = Canvas

export type Canvas = typeof(setmetatable(
	{} :: {
		ops: Ops.Ops,
		root: Ops.Ops,
		a: number,
		b: number,
		c: number,
		d: number,
		e: number,
		f: number,
		clipX0: number,
		clipY0: number,
		clipX1: number,
		clipY1: number,
		alpha: number,
		stack: { State },
		depth: number,
		layers: { Layer },
		spareOps: { Ops.Ops },
		flush: ((ops: Ops.Ops) -> ())?,
	},
	Canvas
))

local NO_PAINT: Paint = {}

-- Shared scratch record describing the shape being drawn.
local shape: Shape = {
	kind = PATH,
	path = nil,
	p1 = 0,
	p2 = 0,
	p3 = 0,
	font = nil,
	layout = nil,
	x = 0,
	y = 0,
	strokeWidth = 0,
	x0 = 0,
	y0 = 0,
	x1 = 0,
	y1 = 0,
	hash1 = 0,
	hash2 = 0,
}

-- Last matrix each geometry was drawn with, and the frame it last changed.
local lastMatrix: { [number]: number } = {}
local lastChange: { [number]: number } = {}
local historyCount = 0

function Canvas.new(): Canvas
	local root = Ops.new()
	return setmetatable({
		ops = root,
		root = root,
		a = 1,
		b = 0,
		c = 0,
		d = 1,
		e = 0,
		f = 0,
		clipX0 = 0,
		clipY0 = 0,
		clipX1 = 0,
		clipY1 = 0,
		alpha = 1,
		stack = {},
		depth = 0,
		layers = {},
		spareOps = {},
		flush = nil,
	}, Canvas)
end

-- Starts a recording of a width x height pixel target, with `scale` pixels per canvas unit.
-- `flush` composites the display list so far; targets that accumulate drawing can provide it to
-- keep large recordings from holding many sprites in memory at once.
function Canvas.begin(self: Canvas, width: number, height: number, scale: number, flush: ((ops: Ops.Ops) -> ())?)
	Cache.openRecording()
	self.flush = flush
	self.root.count = 0
	self.ops = self.root
	self.a, self.b, self.c, self.d, self.e, self.f = scale, 0, 0, scale, 0, 0
	self.clipX0, self.clipY0, self.clipX1, self.clipY1 = 0, 0, width, height
	self.alpha = 1
	self.depth = 0
end

local function flushIfLarge(self: Canvas)
	local flush = self.flush
	if flush and #self.layers == 0 and Cache.recordingBytes() > FLUSH_BYTES then
		flush(self.root)
		self.root.count = 0
		Cache.renewRecording()
	end
end

local function buildPath(source: Shape): Path.Path
	if source.path then
		return source.path
	end
	local path = Path.new()
	local kind, p1, p2, p3 = source.kind, source.p1, source.p2, source.p3
	if kind == ROUND_RECT then
		if p3 > 0 then
			return path:addRoundRect(0, 0, p1, p2, p3)
		end
		return path:addRect(0, 0, p1, p2)
	elseif kind == OVAL then
		return path:addOval(0, 0, p1, p2)
	elseif kind == LINE then
		return path:moveTo(0, 0):lineTo(p1, 0)
	end
	return path:arc(0, 0, p1, p1, p2, p3)
end

local function transformPoints(points: { number }, a: number, b: number, c: number, d: number, e: number, f: number)
	for i = 1, #points, 2 do
		local x, y = points[i], points[i + 1]
		points[i], points[i + 1] = a * x + c * y + e, b * x + d * y + f
	end
end

-- Unblurred coverage of a shape. The matrix maps shape-local units to image pixels.
local function renderCoverage(
	source: Shape,
	paint: Paint,
	a: number,
	b: number,
	c: number,
	d: number,
	e: number,
	f: number,
	width: number,
	height: number
): EditableImage
	local image = Cache.createImage(width, height)
	local strokeWidth = source.strokeWidth
	local points: { number }, ends: { number }, closed: { boolean }
	local evenOdd = false

	if source.kind == TEXT then
		local font, layout, size = source.font :: Font.Font, source.layout :: Font.Layout, source.p1
		if strokeWidth == 0 and b == 0 and c == 0 and a == d and a > 0 then
			-- Upright text is assembled from cached glyphs placed at quarter pixels.
			local pixelSize = size * a
			local unit = pixelSize / font.unitsPerEm
			local baseline = (f + 0.5) // 1
			for i, glyph in layout.glyphs do
				local pen = ((e + layout.positions[i] * unit) * 4 + 0.5) // 1 / 4
				local whole = pen // 1
				if pen > -pixelSize * 2 and pen < width + pixelSize then
					local texture = font:glyph(glyph, pixelSize, pen - whole)
					if texture then
						image:DrawImage(
							Vector2.new(whole + texture.originX, baseline + texture.originY),
							texture.image,
							ADD,
							LOCK_COLOR
						)
					end
				end
			end
			return image
		end
		points, ends = font:outline(layout, size, 1, 0, 0, 1, 0, 0)
		closed = table.create(#ends, true)
		if strokeWidth == 0 then
			transformPoints(points, a, b, c, d, e, f)
		end
	else
		local path = buildPath(source)
		evenOdd = path.evenOdd and strokeWidth == 0
		if strokeWidth == 0 then
			points, ends = path:flatten(a, b, c, d, e, f, FLATNESS)
		else
			local scale = math.sqrt(math.abs(a * d - b * c))
			points, ends, closed = path:flatten(1, 0, 0, 1, 0, 0, FLATNESS / math.max(scale, 1e-6))
		end
	end

	if strokeWidth > 0 then
		-- Stroking happens in local units so that uneven scaling distorts the pen as expected.
		local scale = math.sqrt(math.abs(a * d - b * c))
		points, ends = Stroke.outline(
			points,
			ends,
			closed,
			strokeWidth,
			paint.join or "miter",
			paint.cap or "butt",
			paint.miterLimit or 4,
			FLATNESS / math.max(scale, 1e-6),
			paint.dash,
			paint.dashPhase
		)
		transformPoints(points, a, b, c, d, e, f)
	end
	image:WritePixelsBuffer(
		Vector2.zero,
		Vector2.new(width, height),
		Rasterizer.fill(points, ends, 0, 0, width, height, evenOdd)
	)
	return image
end

local function renderMask(
	source: Shape,
	paint: Paint,
	a: number,
	b: number,
	c: number,
	d: number,
	e: number,
	f: number,
	width: number,
	height: number,
	sigma: number
): EditableImage
	if sigma <= 0 then
		return renderCoverage(source, paint, a, b, c, d, e, f, width, height)
	end
	-- Rasterize small, blur small, then let the engine upscale: the result has no detail to lose.
	local factor, remaining = Blur.reduction(sigma)
	local reach = math.ceil(sigma * 3 / factor)
	local w, h = math.ceil(width / factor) + reach * 2, math.ceil(height / factor) + reach * 2
	local small = renderCoverage(
		source,
		paint,
		a / factor,
		b / factor,
		c / factor,
		d / factor,
		e / factor + reach,
		f / factor + reach,
		w,
		h
	)
	local size = Vector2.new(w, h)
	local pixels = small:ReadPixelsBuffer(Vector2.zero, size)
	Blur.alpha(pixels, w, h, remaining)
	small:WritePixelsBuffer(Vector2.zero, size, pixels)
	local image = Cache.createImage(width, height)
	image:DrawImageTransformed(
		Vector2.new((w / 2 - reach) * factor, (h / 2 - reach) * factor),
		Vector2.new(factor, factor),
		0,
		small,
		{ CombineType = OVERWRITE }
	)
	small:Destroy()
	return image
end

-- Hash of everything that affects a mask's pixels.
local function hashMask(
	source: Shape,
	paint: Paint,
	a: number,
	b: number,
	c: number,
	d: number,
	e: number,
	f: number,
	width: number,
	height: number,
	sigma: number
): (number, number)
	local mix = Hash.mix
	local h1, h2 = source.hash1, source.hash2
	-- Matrix terms are scaled up: an error of 1/1024 would show across a large shape.
	h1, h2 = mix(h1, h2, a * 256)
	h1, h2 = mix(h1, h2, b * 256)
	h1, h2 = mix(h1, h2, c * 256)
	h1, h2 = mix(h1, h2, d * 256)
	h1, h2 = mix(h1, h2, e)
	h1, h2 = mix(h1, h2, f)
	h1, h2 = mix(h1, h2, width)
	h1, h2 = mix(h1, h2, height)
	h1, h2 = mix(h1, h2, sigma)
	if source.strokeWidth > 0 then
		local join, cap = paint.join, paint.cap
		h1, h2 = mix(h1, h2, source.strokeWidth)
		h1, h2 = mix(
			h1,
			h2,
			(if join == "round" then 1 elseif join == "bevel" then 2 else 0)
				+ (if cap == "round" then 4 elseif cap == "square" then 8 else 0)
		)
		h1, h2 = mix(h1, h2, paint.miterLimit or 4)
		if paint.dash then
			for _, length in paint.dash do
				h1, h2 = mix(h1, h2, length)
			end
			h1, h2 = mix(h1, h2, paint.dashPhase or 0)
		end
	end
	return h1, h2
end

local function maskTexture(
	source: Shape,
	paint: Paint,
	a: number,
	b: number,
	c: number,
	d: number,
	e: number,
	f: number,
	width: number,
	height: number,
	sigma: number,
	h1: number,
	h2: number,
	scratch: boolean
): Cache.Texture
	local key = Hash.key(h1, h2)
	return Cache.get(key, scratch)
		or Cache.put(
			key,
			renderMask(source, paint, a, b, c, d, e, f, width, height, sigma),
			width,
			height,
			0,
			0,
			scratch
		)
end

-- Whether an unrotated rectangle fills the image completely, so that no mask is needed.
local function coversImage(
	source: Shape,
	a: number,
	b: number,
	c: number,
	d: number,
	e: number,
	f: number,
	width: number,
	height: number,
	sigma: number
): boolean
	return source.kind == ROUND_RECT
		and source.p3 == 0
		and source.strokeWidth == 0
		and sigma == 0
		and b == 0
		and c == 0
		and e <= 0
		and f <= 0
		and a * source.p1 + e >= width
		and d * source.p2 + f >= height
end

-- A coloured sprite of the shape. Pixels outside the shape keep its colour at zero alpha, so
-- filtered edges never pick up a dark fringe.
local function shapeSprite(
	source: Shape,
	paint: Paint,
	alpha: number,
	blend: number,
	a: number,
	b: number,
	c: number,
	d: number,
	e: number,
	f: number,
	width: number,
	height: number,
	sigma: number
): Cache.Texture
	local mask1, mask2 = hashMask(source, paint, a, b, c, d, e, f, width, height, sigma)
	local h1, h2 = Hash.mix(mask1, mask2, alpha * 255)
	local shader = paint.shader
	local color = paint.color or BLACK
	local multiply = blend == MULTIPLY_BLEND
	if shader then
		h1, h2 = shader:hash(h1, h2)
		h1, h2 = Hash.mix(h1, h2, source.x)
		h1, h2 = Hash.mix(h1, h2, source.y)
	else
		h1, h2 = Hash.mix(h1, h2, color.R)
		h1, h2 = Hash.mix(h1, h2, color.G)
		h1, h2 = Hash.mix(h1, h2, color.B)
	end
	h1, h2 = Hash.mix(h1, h2, if multiply then 1 else 0)
	local key = Hash.key(h1, h2)
	local cached = Cache.get(key)
	if cached then
		return cached
	end

	-- The image comes first: creating one may evict the mask.
	local image = Cache.createImage(width, height)
	if shader then
		-- Shaders live in canvas coordinates, not shape-local ones.
		shader:paint(image, width, height, a, b, c, d, e - a * source.x - c * source.y, f - b * source.x - d * source.y)
	else
		image:DrawRectangle(Vector2.zero, image.Size, color, 1 - alpha, OVERWRITE)
	end
	if width * height > LARGE_MASK then
		if not coversImage(source, a, b, c, d, e, f, width, height, sigma) then
			local mask = renderMask(source, paint, a, b, c, d, e, f, width, height, sigma)
			Compositor.applyMask(image, mask, 0, 0)
			mask:Destroy()
		end
	else
		local mask = maskTexture(source, paint, a, b, c, d, e, f, width, height, sigma, mask1, mask2, true)
		Compositor.applyMask(image, mask.image, 0, 0)
	end
	if shader and alpha < 1 then
		Compositor.applyAlpha(image, alpha)
	end
	if multiply then
		-- Multiply ignores source alpha, so translucency becomes a lerp towards white.
		local base = Cache.createImage(width, height)
		base:DrawRectangle(Vector2.zero, base.Size, WHITE, 0, OVERWRITE)
		base:DrawImage(Vector2.zero, image, SOURCE_OVER)
		image:Destroy()
		image = base
	end
	return Cache.put(key, image, width, height, 0, 0)
end

-- Draws the scratch shape with the current matrix.
local function drawShape(self: Canvas, paint: Paint, preferTransform: boolean)
	local alpha = (paint.alpha or 1) * self.alpha
	if alpha <= 0.002 then
		return
	end
	alpha = if alpha > 1 then 1 else (alpha * 255 + 0.5) // 1 / 255
	local blend = Ops.blendIndex(paint.blend)
	local a, b, c, d = self.a, self.b, self.c, self.d
	local e = a * shape.x + c * shape.y + self.e
	local f = b * shape.x + d * shape.y + self.f

	local grow = 0
	if shape.strokeWidth > 0 then
		local half = shape.strokeWidth / 2
		grow = if paint.join == nil or paint.join == "miter"
			then half * (if shape.kind == PATH or shape.kind == TEXT then paint.miterLimit or 4 else 1.42)
			else half * 1.42
	end
	local scaleX, scaleY = math.sqrt(a * a + b * b), math.sqrt(c * c + d * d)
	local determinant = a * d - b * c
	if scaleX < 1e-6 or scaleY < 1e-6 or math.abs(determinant) < 1e-9 then
		return
	end
	local sigma = (paint.blur or 0) * math.sqrt(math.abs(determinant))

	local localX0, localY0, localX1, localY1 = shape.x0 - grow, shape.y0 - grow, shape.x1 + grow, shape.y1 + grow
	local halfW, halfH = (localX1 - localX0) / 2, (localY1 - localY0) / 2
	local midX, midY = localX0 + halfW, localY0 + halfH
	local centerX, centerY = a * midX + c * midY, b * midX + d * midY
	local extentX = math.abs(a) * halfW + math.abs(c) * halfH + sigma * 3
	local extentY = math.abs(b) * halfW + math.abs(d) * halfH + sigma * 3
	local clipX0, clipY0, clipX1, clipY1 = self.clipX0, self.clipY0, self.clipX1, self.clipY1
	if
		e + centerX + extentX <= clipX0
		or e + centerX - extentX >= clipX1
		or f + centerY + extentY <= clipY0
		or f + centerY - extentY >= clipY1
	then
		return
	end

	-- Rotation plus scale can reuse one mask; skew cannot.
	local transformable = math.abs(a * c + b * d) <= 1e-4 * scaleX * scaleY
	local exact = not transformable
	if transformable and not preferTransform then
		local geometry = Hash.key(shape.hash1, shape.hash2)
		local m1, m2 = Hash.mix(Hash.SEED1, Hash.SEED2, a * 256)
		m1, m2 = Hash.mix(m1, m2, b * 256)
		m1, m2 = Hash.mix(m1, m2, c * 256)
		m1, m2 = Hash.mix(m1, m2, d * 256)
		local matrix = Hash.key(m1, m2)
		local previous = lastMatrix[geometry]
		if previous == nil then
			if historyCount > 8192 then
				table.clear(lastMatrix)
				table.clear(lastChange)
				historyCount = 0
			end
			historyCount += 1
			exact = true
			lastMatrix[geometry] = matrix
			lastChange[geometry] = -SETTLE_FRAMES
		else
			if previous ~= matrix then
				lastMatrix[geometry] = matrix
				lastChange[geometry] = Cache.frame
			end
			exact = Cache.frame - lastChange[geometry] >= SETTLE_FRAMES
		end
	end

	if exact then
		local anchorX, anchorY = (e * 4 + 0.5) // 1 / 4, (f * 4 + 0.5) // 1 / 4
		if shape.kind == TEXT and b == 0 and c == 0 then
			-- Upright text sits on whole-pixel baselines so its horizontals stay crisp.
			anchorY = (f + 0.5) // 1
		end
		local wholeX, wholeY = anchorX // 1, anchorY // 1
		local phaseX, phaseY = anchorX - wholeX, anchorY - wholeY
		local x0, y0 = math.floor(phaseX + centerX - extentX), math.floor(phaseY + centerY - extentY)
		local x1, y1 = math.ceil(phaseX + centerX + extentX), math.ceil(phaseY + centerY + extentY)
		local width, height = x1 - x0, y1 - y0

		local visibleX0, visibleY0 = math.max(x0, clipX0 - wholeX), math.max(y0, clipY0 - wholeY)
		local visibleX1, visibleY1 = math.min(x1, clipX1 - wholeX), math.min(y1, clipY1 - wholeY)
		local visible = (visibleX1 - visibleX0) * (visibleY1 - visibleY0)
		if width > MAX_IMAGE or height > MAX_IMAGE or (width * height > 65536 and width * height > visible * 4) then
			-- Too big to cache whole: rasterize only what can be seen.
			x0, y0, x1, y1 = visibleX0, visibleY0, visibleX1, visibleY1
		end
		for top = y0, y1 - 1, MAX_IMAGE do
			local partHeight = math.min(MAX_IMAGE, y1 - top)
			for left = x0, x1 - 1, MAX_IMAGE do
				local partWidth = math.min(MAX_IMAGE, x1 - left)
				local sprite = shapeSprite(
					shape,
					paint,
					alpha,
					blend,
					a,
					b,
					c,
					d,
					phaseX - left,
					phaseY - top,
					partWidth,
					partHeight,
					sigma
				)
				Ops.blit(self.ops, sprite, wholeX + left, wholeY + top, clipX0, clipY0, clipX1, clipY1, blend)
				flushIfLarge(self)
			end
		end
		return
	end

	-- Mask scales step by sqrt(2), so the engine only ever shrinks by up to that much.
	local bucket = 2 ^ (math.ceil(math.log(math.max(scaleX, scaleY), 2) * 2 - 1e-3) / 2)
	local localSigma = sigma / math.sqrt(scaleX * scaleY)
	local reach = localSigma * 3
	local largest = math.max(halfW, halfH) + reach
	if largest * 2 * bucket > MAX_IMAGE - 4 then
		bucket = (MAX_IMAGE - 4) / (largest * 2)
	end
	-- One spare pixel on each side lets bilinear filtering fade the edge.
	local x0 = math.floor((localX0 - reach) * bucket) - 1
	local y0 = math.floor((localY0 - reach) * bucket) - 1
	local width = math.ceil((localX1 + reach) * bucket) + 1 - x0
	local height = math.ceil((localY1 + reach) * bucket) + 1 - y0
	local sprite = shapeSprite(
		shape,
		paint,
		alpha,
		blend,
		bucket,
		0,
		0,
		bucket,
		-x0,
		-y0,
		width,
		height,
		localSigma * bucket
	)
	local spriteX, spriteY = (x0 + width / 2) / bucket, (y0 + height / 2) / bucket
	Ops.transform(
		self.ops,
		sprite,
		a * spriteX + c * spriteY + e,
		b * spriteX + d * spriteY + f,
		scaleX / bucket,
		(if determinant < 0 then -scaleY else scaleY) / bucket,
		math.atan2(b, a),
		clipX0,
		clipY0,
		clipX1,
		clipY1,
		blend
	)
	flushIfLarge(self)
end

local function setShape(
	kind: number,
	path: Path.Path?,
	p1: number,
	p2: number,
	p3: number,
	x: number,
	y: number,
	x0: number,
	y0: number,
	x1: number,
	y1: number,
	strokeWidth: number
)
	shape.kind, shape.path = kind, path
	shape.p1, shape.p2, shape.p3 = p1, p2, p3
	shape.x, shape.y = x, y
	shape.x0, shape.y0, shape.x1, shape.y1 = x0, y0, x1, y1
	shape.strokeWidth = strokeWidth
	local h1, h2 = Hash.mix(Hash.SEED1, Hash.SEED2, kind)
	if path then
		h1, h2 = Hash.fold(h1, h2, path:hash())
	else
		h1, h2 = Hash.mix(h1, h2, p1)
		h1, h2 = Hash.mix(h1, h2, p2)
		h1, h2 = Hash.mix(h1, h2, p3)
	end
	shape.hash1, shape.hash2 = h1, h2
end

local function strokeOf(paint: Paint): number
	return if paint.style == "stroke" then paint.strokeWidth or 1 else 0
end

-- Axis-aligned device rectangle with exact edge coverage, as up to nine solid fills.
local function fillDeviceRect(self: Canvas, x0: number, y0: number, x1: number, y1: number, color: Color3, alpha: number, blend: number)
	x0 = math.max((x0 * 64 + 0.5) // 1 / 64, self.clipX0)
	y0 = math.max((y0 * 64 + 0.5) // 1 / 64, self.clipY0)
	x1 = math.min((x1 * 64 + 0.5) // 1 / 64, self.clipX1)
	y1 = math.min((y1 * 64 + 0.5) // 1 / 64, self.clipY1)
	if x0 >= x1 or y0 >= y1 then
		return
	end
	local ops = self.ops

	local function row(top: number, bottom: number, coverage: number)
		local left, right = math.ceil(x0), math.floor(x1)
		if left > right then
			Ops.rect(ops, right, top, left, bottom, color, alpha * coverage * (x1 - x0), blend)
			return
		end
		if left > x0 then
			Ops.rect(ops, left - 1, top, left, bottom, color, alpha * coverage * (left - x0), blend)
		end
		if right > left then
			Ops.rect(ops, left, top, right, bottom, color, alpha * coverage, blend)
		end
		if x1 > right then
			Ops.rect(ops, right, top, right + 1, bottom, color, alpha * coverage * (x1 - right), blend)
		end
	end

	local top, bottom = math.ceil(y0), math.floor(y1)
	if top > bottom then
		row(bottom, top, y1 - y0)
		return
	end
	if top > y0 then
		row(top - 1, top, top - y0)
	end
	if bottom > top then
		row(top, bottom, 1)
	end
	if y1 > bottom then
		row(bottom, bottom + 1, y1 - bottom)
	end
end

local function isUpright(self: Canvas): boolean
	return self.b == 0 and self.c == 0 and self.a > 0 and self.d > 0
end

-- Large solid or blurred rounded rectangle: four corner sprites plus stretched or solid middles.
local function drawNineSlice(self: Canvas, x: number, y: number, width: number, height: number, radius: number, paint: Paint): boolean
	local scale = self.a
	if paint.shader or paint.dash or not isUpright(self) or scale ~= self.d then
		return false
	end
	local stroke = strokeOf(paint)
	local half, sigma = stroke * scale / 2, (paint.blur or 0) * scale
	local reach = math.ceil(half * 1.42 + sigma * 3)
	local corner = math.ceil(radius * scale + half + sigma * 3) + 1
	local left, top = ((x * scale + self.e) * 4 + 0.5) // 1 / 4, ((y * scale + self.f) * 4 + 0.5) // 1 / 4
	local right, bottom = ((x + width) * scale + self.e) * 4, ((y + height) * scale + self.f) * 4
	right, bottom = (right + 0.5) // 1 / 4, (bottom + 0.5) // 1 / 4
	local cutX0, cutY0 = math.floor(left) + corner, math.floor(top) + corner
	local cutX1, cutY1 = math.ceil(right) - corner, math.ceil(bottom) - corner
	if cutX1 - cutX0 < 32 or cutY1 - cutY0 < 32 then
		return false
	end
	local alpha = (paint.alpha or 1) * self.alpha
	if alpha <= 0.002 then
		return true
	end
	alpha = if alpha > 1 then 1 else (alpha * 255 + 0.5) // 1 / 255

	local blend = Ops.blendIndex(paint.blend)
	local color = paint.color or BLACK
	local clipX0, clipY0, clipX1, clipY1 = self.clipX0, self.clipY0, self.clipX1, self.clipY1
	local size = corner + reach
	-- Stand-in rectangle: big enough that opposite corners never meet inside one sprite.
	local span = size * 2 + 8

	local function sprite(originX: number, originY: number, w: number, h: number): Cache.Texture
		setShape(ROUND_RECT, nil, span, span, radius * scale, 0, 0, 0, 0, span, span, stroke * scale)
		return shapeSprite(shape, paint, alpha, blend, 1, 0, 0, 1, originX, originY, w, h, sigma)
	end
	local outerX0, outerY0 = math.floor(left) - reach, math.floor(top) - reach
	-- Origin of the stand-in inside each sprite, keeping the fractional edge positions.
	local nearX, nearY = left - outerX0, top - outerY0
	local farX, farY = right - cutX1 - span, bottom - cutY1 - span

	Ops.blit(self.ops, sprite(nearX, nearY, size, size), outerX0, outerY0, clipX0, clipY0, clipX1, clipY1, blend)
	Ops.blit(self.ops, sprite(farX, nearY, size, size), cutX1, outerY0, clipX0, clipY0, clipX1, clipY1, blend)
	Ops.blit(self.ops, sprite(nearX, farY, size, size), outerX0, cutY1, clipX0, clipY0, clipX1, clipY1, blend)
	Ops.blit(self.ops, sprite(farX, farY, size, size), cutX1, cutY1, clipX0, clipY0, clipX1, clipY1, blend)

	if sigma > 0 then
		local w, h = cutX1 - cutX0, cutY1 - cutY0
		local function strip(texture: Cache.Texture, cx: number, cy: number, sx: number, sy: number)
			Ops.transform(self.ops, texture, cx, cy, sx, sy, 0, clipX0, clipY0, clipX1, clipY1, blend)
		end
		local middle = -span / 2
		strip(sprite(middle, nearY, 1, size), cutX0 + w / 2, outerY0 + size / 2, w, 1)
		strip(sprite(middle, farY, 1, size), cutX0 + w / 2, cutY1 + size / 2, w, 1)
		strip(sprite(nearX, middle, size, 1), outerX0 + size / 2, cutY0 + h / 2, 1, h)
		strip(sprite(farX, middle, size, 1), cutX1 + size / 2, cutY0 + h / 2, 1, h)
		if stroke == 0 then
			fillDeviceRect(self, cutX0, cutY0, cutX1, cutY1, color, alpha, blend)
		end
	elseif stroke > 0 then
		fillDeviceRect(self, cutX0, top - half, cutX1, top + half, color, alpha, blend)
		fillDeviceRect(self, cutX0, bottom - half, cutX1, bottom + half, color, alpha, blend)
		fillDeviceRect(self, left - half, cutY0, left + half, cutY1, color, alpha, blend)
		fillDeviceRect(self, right - half, cutY0, right + half, cutY1, color, alpha, blend)
	else
		fillDeviceRect(self, cutX0, top, cutX1, bottom, color, alpha, blend)
		fillDeviceRect(self, left, cutY0, cutX0, cutY1, color, alpha, blend)
		fillDeviceRect(self, cutX1, cutY0, right, cutY1, color, alpha, blend)
	end
	return true
end

-- Drawing ---------------------------------------------------------------------------------------

-- Replaces everything inside the clip, including alpha.
function Canvas.clear(self: Canvas, color: Color3?, alpha: number?)
	if self.clipX0 < self.clipX1 and self.clipY0 < self.clipY1 then
		Ops.rect(
			self.ops,
			self.clipX0,
			self.clipY0,
			self.clipX1,
			self.clipY1,
			color or BLACK,
			alpha or (if color then 1 else 0),
			Ops.BLEND.src
		)
	end
end

function Canvas.drawRect(self: Canvas, x: number, y: number, width: number, height: number, paint: Paint)
	if width <= 0 or height <= 0 then
		return
	end
	if paint.style ~= "stroke" and not paint.shader and (paint.blur or 0) == 0 and isUpright(self) then
		local alpha = math.min((paint.alpha or 1) * self.alpha, 1)
		if alpha > 0.002 then
			local x0, y0 = self.a * x + self.e, self.d * y + self.f
			fillDeviceRect(
				self,
				x0,
				y0,
				x0 + self.a * width,
				y0 + self.d * height,
				paint.color or BLACK,
				alpha,
				Ops.blendIndex(paint.blend)
			)
		end
		return
	end
	if drawNineSlice(self, x, y, width, height, 0, paint) then
		return
	end
	setShape(ROUND_RECT, nil, width, height, 0, x, y, 0, 0, width, height, strokeOf(paint))
	drawShape(self, paint, false)
end

function Canvas.drawRoundRect(self: Canvas, x: number, y: number, width: number, height: number, radius: number, paint: Paint)
	if width <= 0 or height <= 0 then
		return
	end
	radius = math.clamp(radius, 0, math.min(width, height) / 2)
	if radius == 0 then
		self:drawRect(x, y, width, height, paint)
		return
	end
	if drawNineSlice(self, x, y, width, height, radius, paint) then
		return
	end
	setShape(ROUND_RECT, nil, width, height, radius, x, y, 0, 0, width, height, strokeOf(paint))
	drawShape(self, paint, false)
end

function Canvas.drawOval(self: Canvas, cx: number, cy: number, rx: number, ry: number, paint: Paint)
	if rx <= 0 or ry <= 0 then
		return
	end
	setShape(OVAL, nil, rx, ry, 0, cx, cy, -rx, -ry, rx, ry, strokeOf(paint))
	drawShape(self, paint, false)
end

function Canvas.drawCircle(self: Canvas, cx: number, cy: number, radius: number, paint: Paint)
	self:drawOval(cx, cy, radius, radius, paint)
end

-- Open arc in radians, clockwise from `start`. Stroke it for rings and gauges.
function Canvas.drawArc(self: Canvas, cx: number, cy: number, radius: number, start: number, sweep: number, paint: Paint)
	if radius <= 0 or sweep == 0 then
		return
	end
	setShape(ARC, nil, radius, start, sweep, cx, cy, -radius, -radius, radius, radius, strokeOf(paint))
	drawShape(self, paint, false)
end

-- Always stroked, using the paint's strokeWidth and cap.
function Canvas.drawLine(self: Canvas, x0: number, y0: number, x1: number, y1: number, paint: Paint)
	local dx, dy = x1 - x0, y1 - y0
	local width = paint.strokeWidth or 1
	local plain = not paint.shader and not paint.dash and (paint.blur or 0) == 0
	if plain and (paint.cap or "butt") == "butt" and (dx == 0 or dy == 0) and isUpright(self) then
		local growX, growY = if dx == 0 then width / 2 else 0, if dy == 0 then width / 2 else 0
		local left, top = math.min(x0, x1) - growX, math.min(y0, y1) - growY
		local alpha = math.min((paint.alpha or 1) * self.alpha, 1)
		fillDeviceRect(
			self,
			self.a * left + self.e,
			self.d * top + self.f,
			self.a * (left + math.abs(dx) + 2 * growX) + self.e,
			self.d * (top + math.abs(dy) + 2 * growY) + self.f,
			paint.color or BLACK,
			alpha,
			Ops.blendIndex(paint.blend)
		)
		return
	end
	if paint.shader then
		-- The shortcut below rotates the canvas, which would rotate the shader too.
		local path = Path.new():moveTo(x0, y0):lineTo(x1, y1)
		local px0, py0, px1, py1 = path:bounds()
		setShape(PATH, path, 0, 0, 0, 0, 0, px0, py0, px1, py1, width)
		drawShape(self, paint, false)
		return
	end

	-- One horizontal line sprite per length, rotated into place.
	local length = math.sqrt(dx * dx + dy * dy)
	local ux, uy = if length > 0 then dx / length else 1, if length > 0 then dy / length else 0
	local a, b, c, d, e, f = self.a, self.b, self.c, self.d, self.e, self.f
	self.e, self.f = a * x0 + c * y0 + e, b * x0 + d * y0 + f
	self.a, self.b, self.c, self.d = a * ux + c * uy, b * ux + d * uy, c * ux - a * uy, d * ux - b * uy
	length = (length * 4 + 0.5) // 1 / 4
	setShape(LINE, nil, length, 0, 0, 0, 0, 0, 0, length, 0, width)
	drawShape(self, paint, true)
	self.a, self.b, self.c, self.d, self.e, self.f = a, b, c, d, e, f
end

function Canvas.drawPath(self: Canvas, path: Path.Path, paint: Paint)
	local x0, y0, x1, y1 = path:bounds()
	setShape(PATH, path, 0, 0, 0, 0, 0, x0, y0, x1, y1, strokeOf(paint))
	drawShape(self, paint, false)
end

-- `y` is the baseline. `align` places x at the left, centre or right of the text.
function Canvas.drawText(
	self: Canvas,
	text: string,
	x: number,
	y: number,
	font: Font.Font,
	size: number,
	paint: Paint,
	align: ("left" | "center" | "right")?
)
	if text == "" then
		return
	end
	local layout = font:layout(text)
	local unit = size / font.unitsPerEm
	local width = layout.width * unit
	if align == "center" then
		x -= width / 2
	elseif align == "right" then
		x -= width
	end
	-- Glyphs may overhang their advance a little, so pad by a sixteenth of an em.
	local pad = size / 16
	shape.font, shape.layout = font, layout
	setShape(
		TEXT,
		nil,
		size,
		font.id,
		layout.id,
		x,
		y,
		-pad,
		-font.top * unit,
		width + pad,
		-font.bottom * unit,
		strokeOf(paint)
	)
	drawShape(self, paint, false)
end

-- Wraps text to `width`; `y` is the top of the first line. Returns the height used.
function Canvas.drawParagraph(
	self: Canvas,
	text: string,
	x: number,
	y: number,
	width: number,
	font: Font.Font,
	size: number,
	paint: Paint,
	align: ("left" | "center" | "right")?,
	lineHeight: number?
): number
	local ascent, _, natural = font:metrics(size)
	local step = lineHeight or natural
	local anchor = if align == "center" then x + width / 2 elseif align == "right" then x + width else x
	local lines = font:wrap(text, size, width)
	for i, line in lines do
		self:drawText(line, anchor, y + (step - natural) / 2 + ascent + (i - 1) * step, font, size, paint, align)
	end
	return #lines * step
end

local function imageSprite(tile: any, scaleX: number, scaleY: number, options: ImageOptions, alpha: number, multiply: boolean): Cache.Texture
	local source: Cache.Texture = tile
	local tint = options.tint
	-- Shrinking past one half aliases, so step down through exact 2:1 averages first.
	local halvings = 0
	if not options.pixelated then
		local shrink = math.max(scaleX, scaleY)
		while shrink <= 0.5 and source.width / 2 ^ halvings > 1 and source.height / 2 ^ halvings > 1 do
			shrink *= 2
			halvings += 1
		end
	end
	if halvings == 0 and not tint and alpha >= 1 and not multiply then
		return source
	end
	local h1, h2 = Hash.mix(Hash.SEED1, Hash.SEED2, source.id)
	h1, h2 = Hash.mix(h1, h2, source.version)
	h1, h2 = Hash.mix(h1, h2, halvings)
	h1, h2 = Hash.mix(h1, h2, alpha * 255)
	h1, h2 = Hash.mix(h1, h2, if multiply then 1 else 0)
	if tint then
		h1, h2 = Hash.mix(h1, h2, tint.R)
		h1, h2 = Hash.mix(h1, h2, tint.G)
		h1, h2 = Hash.mix(h1, h2, tint.B)
	end
	local key = Hash.key(h1, h2)
	local cached = Cache.get(key)
	if cached then
		return cached
	end
	local width, height = source.width, source.height
	local image = Cache.createImage(width, height)
	image:DrawImage(Vector2.zero, source.image, OVERWRITE)
	for _ = 1, halvings do
		local halfWidth, halfHeight = math.ceil(width / 2), math.ceil(height / 2)
		local half = Cache.createImage(halfWidth, halfHeight)
		half:DrawImageTransformed(
			Vector2.new(halfWidth / 2, halfHeight / 2),
			Vector2.new(halfWidth / width, halfHeight / height),
			0,
			image,
			{ CombineType = OVERWRITE }
		)
		image:Destroy()
		image, width, height = half, halfWidth, halfHeight
	end
	if tint then
		image:DrawRectangle(Vector2.zero, image.Size, tint, 0, COMBINE_MULTIPLY, LOCK_ALPHA)
	end
	if alpha < 1 then
		Compositor.applyAlpha(image, alpha)
	end
	if multiply then
		local base = Cache.createImage(width, height)
		base:DrawRectangle(Vector2.zero, base.Size, WHITE, 0, OVERWRITE)
		base:DrawImage(Vector2.zero, image, SOURCE_OVER)
		image:Destroy()
		image = base
	end
	return Cache.put(key, image, width, height, 0, 0)
end

-- Version of a bitmap tile that is safe to filter: one spare pixel all round, and transparent
-- pixels that carry their neighbours' colour. Large tiles are used as they are.
local function filterSource(tile: any): Cache.Texture
	if tile.bled or tile.width * tile.height > MAX_AUTO_BLEED then
		return tile
	end
	local h1, h2 = Hash.mix(Hash.SEED2, Hash.SEED2, tile.id)
	h1, h2 = Hash.mix(h1, h2, tile.version)
	local key = Hash.key(h1, h2)
	return Cache.get(key)
		or Cache.put(key, Compositor.bleed(tile.image, 1), tile.width + 2, tile.height + 2, 0, 0)
end

-- Resamples a sprite to width x height pixels, offset by a fraction of a pixel.
local function placedSprite(source: Cache.Texture, width: number, height: number, phaseX: number, phaseY: number): Cache.Texture
	local h1, h2 = Hash.mix(Hash.SEED2, Hash.SEED1, source.id)
	h1, h2 = Hash.mix(h1, h2, source.version)
	h1, h2 = Hash.mix(h1, h2, width)
	h1, h2 = Hash.mix(h1, h2, height)
	h1, h2 = Hash.mix(h1, h2, phaseX)
	h1, h2 = Hash.mix(h1, h2, phaseY)
	local key = Hash.key(h1, h2)
	local cached = Cache.get(key)
	if cached then
		return cached
	end
	local w, h = math.ceil(phaseX + width), math.ceil(phaseY + height)
	local image = Cache.createImage(w, h)
	image:DrawImageTransformed(
		Vector2.new(phaseX + width / 2, phaseY + height / 2),
		Vector2.new(width / source.width, height / source.height),
		0,
		source.image,
		{ CombineType = OVERWRITE }
	)
	return Cache.put(key, image, w, h, 0, 0)
end

local NO_OPTIONS: ImageOptions = {}

-- Draws a Bitmap with its top-left at (x, y), stretched to width x height canvas units.
function Canvas.drawImage(
	self: Canvas,
	bitmap: any,
	x: number,
	y: number,
	width: number?,
	height: number?,
	options: ImageOptions?
)
	local settings = options or NO_OPTIONS
	local alpha = math.min((settings.alpha or 1) * self.alpha, 1)
	if alpha <= 0.002 then
		return
	end
	alpha = (alpha * 255 + 0.5) // 1 / 255
	local blend = Ops.blendIndex(settings.blend)
	local a, b, c, d = self.a, self.b, self.c, self.d
	local stretchX = (width or bitmap.width / bitmap.scale) / bitmap.width
	local stretchY = (height or bitmap.height / bitmap.scale) / bitmap.height
	local scaleX, scaleY = math.sqrt(a * a + b * b) * stretchX, math.sqrt(c * c + d * d) * stretchY
	if scaleX < 1e-6 or scaleY < 1e-6 then
		return
	end
	local originX, originY = a * x + c * y + self.e, b * x + d * y + self.f
	local flipped = a * d - b * c < 0
	local clipX0, clipY0, clipX1, clipY1 = self.clipX0, self.clipY0, self.clipX1, self.clipY1
	local upright = b == 0 and c == 0 and a > 0 and not flipped
	local unscaled = upright and math.abs(scaleX - 1) < 1e-3 and math.abs(scaleY - 1) < 1e-3
	local multiply = blend == MULTIPLY_BLEND
	local pixelated = settings.pixelated == true

	for _, tile in bitmap.tiles do
		if upright then
			local left, top = originX + tile.x * scaleX, originY + tile.y * scaleY
			if settings.snap then
				left, top = (left + 0.5) // 1, (top + 0.5) // 1
			end
			if unscaled then
				local nearX, nearY = (left * 4 + 0.5) // 1 / 4, (top * 4 + 0.5) // 1 / 4
				if pixelated or (nearX % 1 == 0 and nearY % 1 == 0) then
					local sprite = imageSprite(tile, 1, 1, settings, alpha, multiply)
					Ops.blit(self.ops, sprite, (left + 0.5) // 1, (top + 0.5) // 1, clipX0, clipY0, clipX1, clipY1, blend)
					continue
				end
			end
			local contentWidth, contentHeight = tile.width * scaleX, tile.height * scaleY
			local limit = if settings.snap then LARGE_SPRITE else SMALL_SPRITE
			if contentWidth <= limit and contentHeight <= limit and not multiply and not pixelated then
				-- A sprite that keeps its size gets one copy per quarter pixel, ready to be copied:
				-- as smooth as filtering it every frame at a tenth of the cost.
				local settled = unscaled or settings.snap or (tile.lastScaleX == scaleX and tile.lastScaleY == scaleY)
				tile.lastScaleX, tile.lastScaleY = scaleX, scaleY
				if settled then
					local source = filterSource(tile)
					local pad = (source.width - tile.width) / 2
					left = ((left - pad * scaleX) * 4 + 0.5) // 1 / 4
					top = ((top - pad * scaleY) * 4 + 0.5) // 1 / 4
					local sprite = placedSprite(
						imageSprite(source, scaleX, scaleY, settings, alpha, false),
						source.width * scaleX,
						source.height * scaleY,
						left % 1,
						top % 1
					)
					Ops.blit(self.ops, sprite, left // 1, top // 1, clipX0, clipY0, clipX1, clipY1, blend)
					continue
				end
			end
		end

		local source: Cache.Texture = if pixelated then tile else filterSource(tile)
		local sprite = imageSprite(source, scaleX, scaleY, settings, alpha, multiply)
		local midX, midY = (tile.x + tile.width / 2) * stretchX, (tile.y + tile.height / 2) * stretchY
		Ops.transform(
			self.ops,
			sprite,
			a * midX + c * midY + originX,
			b * midX + d * midY + originY,
			scaleX * source.width / sprite.width,
			(if flipped then -scaleY else scaleY) * source.height / sprite.height,
			math.atan2(b, a),
			clipX0,
			clipY0,
			clipX1,
			clipY1,
			blend,
			pixelated
		)
	end
	flushIfLarge(self)
end

-- Frosted glass: blurs what this canvas has already drawn behind a rounded rectangle, then tints it.
function Canvas.drawBackdropBlur(
	self: Canvas,
	x: number,
	y: number,
	width: number,
	height: number,
	radius: number,
	blur: number,
	tint: Color3?,
	tintAlpha: number?
)
	if not isUpright(self) then
		error("drawBackdropBlur does not support rotated canvases", 2)
	end
	local scaleX, scaleY = self.a, self.d
	local left, top = scaleX * x + self.e, scaleY * y + self.f
	local x0, y0 = math.max(math.floor(left), self.clipX0), math.max(math.floor(top), self.clipY0)
	local x1 = math.min(math.ceil(left + width * scaleX), self.clipX1)
	local y1 = math.min(math.ceil(top + height * scaleY), self.clipY1)
	if x0 >= x1 or y0 >= y1 then
		return
	end
	setShape(ROUND_RECT, nil, width, height, math.clamp(radius, 0, math.min(width, height) / 2), 0, 0, 0, 0, width, height, 0)
	for partY = y0, y1 - 1, MAX_IMAGE do
		for partX = x0, x1 - 1, MAX_IMAGE do
			local w, h = math.min(MAX_IMAGE, x1 - partX), math.min(MAX_IMAGE, y1 - partY)
			local e, f = left - partX, top - partY
			local h1, h2 = hashMask(shape, NO_PAINT, scaleX, 0, 0, scaleY, e, f, w, h, 0)
			local mask = maskTexture(shape, NO_PAINT, scaleX, 0, 0, scaleY, e, f, w, h, 0, h1, h2, false)
			Ops.backdrop(self.ops, {
				mask = mask,
				sigma = math.max(blur * scaleX, 0.5),
				color = tint or WHITE,
				transparency = 1 - (if tint then tintAlpha or 0.2 else 0),
			}, partX, partY, self.clipX0, self.clipY0, self.clipX1, self.clipY1)
		end
	end
end

-- State -----------------------------------------------------------------------------------------

function Canvas.save(self: Canvas)
	local depth = self.depth + 1
	self.depth = depth
	local state = self.stack[depth]
	if not state then
		state = {} :: any
		self.stack[depth] = state
	end
	state.a, state.b, state.c, state.d, state.e, state.f = self.a, self.b, self.c, self.d, self.e, self.f
	state.clipX0, state.clipY0, state.clipX1, state.clipY1 = self.clipX0, self.clipY0, self.clipX1, self.clipY1
	state.alpha = self.alpha
	state.layerDepth = #self.layers
end

local function pushLayer(self: Canvas, alpha: number, blend: number, blur: number, clip: Shape?)
	local ops = table.remove(self.spareOps) or Ops.new()
	table.insert(self.layers, {
		ops = ops,
		parent = self.ops,
		x0 = self.clipX0,
		y0 = self.clipY0,
		x1 = math.max(self.clipX1, self.clipX0),
		y1 = math.max(self.clipY1, self.clipY0),
		alpha = alpha,
		blend = blend,
		blur = blur,
		clip = clip,
		a = self.a,
		b = self.b,
		c = self.c,
		d = self.d,
		e = self.e,
		f = self.f,
	})
	self.ops = ops
end

-- Renders the innermost layer into cached images and draws those into its parent.
local function popLayer(self: Canvas)
	local layer = table.remove(self.layers) :: Layer
	local ops = layer.ops
	self.ops = layer.parent
	if ops.count > 0 then
		for y = layer.y0, layer.y1 - 1, MAX_IMAGE do
			for x = layer.x0, layer.x1 - 1, MAX_IMAGE do
				local width, height = math.min(MAX_IMAGE, layer.x1 - x), math.min(MAX_IMAGE, layer.y1 - y)
				local reach = math.ceil(layer.blur * 3)
				local h1, h2 = Ops.signature(ops, x - reach, y - reach, x + width + reach, y + height + reach)
				h1, h2 = Hash.mix(h1, h2, x)
				h1, h2 = Hash.mix(h1, h2, y)
				h1, h2 = Hash.mix(h1, h2, width)
				h1, h2 = Hash.mix(h1, h2, height)
				h1, h2 = Hash.mix(h1, h2, layer.alpha * 255)
				h1, h2 = Hash.mix(h1, h2, layer.blur)
				h1, h2 = Hash.mix(h1, h2, if layer.blend == MULTIPLY_BLEND then 1 else 0)
				local clip = layer.clip
				local mask1, mask2 = 0, 0
				if clip then
					mask1, mask2 =
						hashMask(clip, NO_PAINT, layer.a, layer.b, layer.c, layer.d, layer.e - x, layer.f - y, width, height, 0)
					h1, h2 = Hash.fold(h1, h2, mask1, mask2)
				end
				local key = Hash.key(h1, h2)
				local texture = Cache.get(key)
				if not texture then
					local image = Cache.createImage(width, height)
					local target = { image = image, x = x, y = y, width = width, height = height }
					Compositor.run(ops, { target })
					if layer.blur > 0 then
						local small, factor = Compositor.blurRegion({ target }, x, y, width, height, layer.blur)
						local size = small.Size
						image:DrawImageTransformed(size * factor / 2, Vector2.new(factor, factor), 0, small, {
							CombineType = OVERWRITE,
						})
						small:Destroy()
					end
					if clip then
						local mask = maskTexture(
							clip,
							NO_PAINT,
							layer.a,
							layer.b,
							layer.c,
							layer.d,
							layer.e - x,
							layer.f - y,
							width,
							height,
							0,
							mask1,
							mask2,
							true
						)
						Compositor.applyMask(image, mask.image, 0, 0)
					end
					if layer.alpha < 1 then
						Compositor.applyAlpha(image, layer.alpha)
					end
					if layer.blend == MULTIPLY_BLEND then
						local base = Cache.createImage(width, height)
						base:DrawRectangle(Vector2.zero, base.Size, WHITE, 0, OVERWRITE)
						base:DrawImage(Vector2.zero, image, SOURCE_OVER)
						image:Destroy()
						image = base
					end
					texture = Cache.put(key, image, width, height, 0, 0)
				end
				Ops.blit(self.ops, texture :: Cache.Texture, x, y, layer.x0, layer.y0, layer.x1, layer.y1, layer.blend)
			end
		end
	end
	ops.count = 0
	table.clear(ops.texture)
	table.insert(self.spareOps, ops)
end

function Canvas.restore(self: Canvas)
	local depth = self.depth
	if depth == 0 then
		error("Canvas:restore() without a matching save()", 2)
	end
	local state = self.stack[depth]
	self.depth = depth - 1
	while #self.layers > state.layerDepth do
		popLayer(self)
	end
	self.a, self.b, self.c, self.d, self.e, self.f = state.a, state.b, state.c, state.d, state.e, state.f
	self.clipX0, self.clipY0, self.clipX1, self.clipY1 = state.clipX0, state.clipY0, state.clipX1, state.clipY1
	self.alpha = state.alpha
end

-- Like save(), but drawing until the matching restore() is grouped, then composited as one image.
-- Set a clipRect first when the group is small: the layer covers the clip.
function Canvas.saveLayer(self: Canvas, options: LayerOptions?)
	self:save()
	local settings: LayerOptions = options or {}
	local alpha = math.clamp((settings.alpha or 1) * self.alpha, 0, 1)
	self.alpha = 1
	local blur = (settings.blur or 0) * math.sqrt(math.abs(self.a * self.d - self.b * self.c))
	pushLayer(self, alpha, Ops.blendIndex(settings.blend), blur, nil)
end

-- Closes anything left open and returns the finished display list.
function Canvas.finish(self: Canvas): Ops.Ops
	if self.depth > 0 then
		error(string.format("Canvas finished with %d save() calls not restored", self.depth), 0)
	end
	while #self.layers > 0 do
		popLayer(self)
	end
	return self.root
end

-- Discards the recording after a drawing error.
function Canvas.abort(self: Canvas)
	table.clear(self.layers)
	self.ops = self.root
	self.root.count = 0
	self.depth = 0
	self:release()
end

-- Ends the recording once its display list has been composited. Its sprites may now be evicted.
function Canvas.release(self: Canvas)
	self.flush = nil
	Cache.closeRecording()
end

function Canvas.translate(self: Canvas, x: number, y: number)
	self.e += self.a * x + self.c * y
	self.f += self.b * x + self.d * y
end

function Canvas.scale(self: Canvas, x: number, y: number?)
	local sy = y or x
	self.a *= x
	self.b *= x
	self.c *= sy
	self.d *= sy
end

-- Clockwise, in radians, optionally around (x, y).
function Canvas.rotate(self: Canvas, angle: number, x: number?, y: number?)
	if x and y then
		self:translate(x, y)
	end
	local cos, sin = math.cos(angle), math.sin(angle)
	self.a, self.b, self.c, self.d =
		self.a * cos + self.c * sin, self.b * cos + self.d * sin, self.c * cos - self.a * sin, self.d * cos - self.b * sin
	if x and y then
		self:translate(-x, -y)
	end
end

-- Multiplies in x' = a*x + c*y + e, y' = b*x + d*y + f.
function Canvas.transform(self: Canvas, a: number, b: number, c: number, d: number, e: number, f: number)
	local a0, b0, c0, d0 = self.a, self.b, self.c, self.d
	self.e += a0 * e + c0 * f
	self.f += b0 * e + d0 * f
	self.a, self.b = a0 * a + c0 * b, b0 * a + d0 * b
	self.c, self.d = a0 * c + c0 * d, b0 * c + d0 * d
end

-- Fades everything drawn until restore(). Overlapping shapes fade individually; use saveLayer to
-- fade them as a group.
function Canvas.multiplyAlpha(self: Canvas, alpha: number)
	self.alpha *= alpha
end

local function clipToShape(self: Canvas)
	local a, b, c, d = self.a, self.b, self.c, self.d
	local halfW, halfH = (shape.x1 - shape.x0) / 2, (shape.y1 - shape.y0) / 2
	local midX, midY = shape.x + shape.x0 + halfW, shape.y + shape.y0 + halfH
	local centerX, centerY = a * midX + c * midY + self.e, b * midX + d * midY + self.f
	local extentX = math.abs(a) * halfW + math.abs(c) * halfH
	local extentY = math.abs(b) * halfW + math.abs(d) * halfH
	self.clipX0 = math.max(self.clipX0, math.floor(centerX - extentX))
	self.clipY0 = math.max(self.clipY0, math.floor(centerY - extentY))
	self.clipX1 = math.min(self.clipX1, math.ceil(centerX + extentX))
	self.clipY1 = math.min(self.clipY1, math.ceil(centerY + extentY))
	pushLayer(self, 1, 1, 0, table.clone(shape))
	-- The layer's matrix must map shape-local units.
	local layer = self.layers[#self.layers]
	layer.e += a * shape.x + c * shape.y
	layer.f += b * shape.x + d * shape.y
end

-- Clips to a rectangle, rounded to whole pixels. Free unless the canvas is rotated.
function Canvas.clipRect(self: Canvas, x: number, y: number, width: number, height: number)
	width, height = math.max(width, 0), math.max(height, 0)
	if self.b ~= 0 or self.c ~= 0 then
		setShape(ROUND_RECT, nil, width, height, 0, x, y, 0, 0, width, height, 0)
		clipToShape(self)
		return
	end
	local x0, y0 = self.a * x + self.e, self.d * y + self.f
	local x1, y1 = x0 + self.a * width, y0 + self.d * height
	self.clipX0 = math.max(self.clipX0, (math.min(x0, x1) + 0.5) // 1)
	self.clipY0 = math.max(self.clipY0, (math.min(y0, y1) + 0.5) // 1)
	self.clipX1 = math.min(self.clipX1, (math.max(x0, x1) + 0.5) // 1)
	self.clipY1 = math.min(self.clipY1, (math.max(y0, y1) + 0.5) // 1)
end

-- Anti-aliased clip. Needs an enclosing save(); drawing is grouped until its restore().
function Canvas.clipRoundRect(self: Canvas, x: number, y: number, width: number, height: number, radius: number)
	if self.depth == 0 then
		error("clipRoundRect needs an enclosing save()", 2)
	end
	width, height = math.max(width, 0), math.max(height, 0)
	setShape(ROUND_RECT, nil, width, height, math.clamp(radius, 0, math.min(width, height) / 2), x, y, 0, 0, width, height, 0)
	clipToShape(self)
end

function Canvas.clipPath(self: Canvas, path: Path.Path)
	if self.depth == 0 then
		error("clipPath needs an enclosing save()", 2)
	end
	local x0, y0, x1, y1 = path:bounds()
	setShape(PATH, path, 0, 0, 0, 0, 0, x0, y0, x1, y1, 0)
	clipToShape(self)
end

return Canvas
