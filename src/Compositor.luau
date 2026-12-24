--!strict
--!optimize 2

-- Executes a display list against one or more target images using the engine's image operations.
local Blur = require("./Blur")
local Cache = require("./Cache")
local Ops = require("./Ops")

export type Target = {
	image: EditableImage,
	x: number,
	y: number,
	width: number,
	height: number,
}

local Compositor = {}

local COMBINE, ALPHA = Ops.COMBINE, Ops.ALPHA
local MULTIPLY = Ops.BLEND.multiply
local OVERWRITE = Enum.ImageCombineType.Overwrite
local SOURCE_OVER = Enum.ImageCombineType.BlendSourceOver
local COMBINE_MULTIPLY = Enum.ImageCombineType.Multiply
local COMBINE_ADD = Enum.ImageCombineType.Add
local LOCK_COLOR = Enum.ImageAlphaType.LockCanvasColor
local WHITE = Color3.new(1, 1, 1)

local DEFAULT_ALPHA = Enum.ImageAlphaType.Default
local SMOOTH, PIXELATED = Enum.ResamplerMode.Default, Enum.ResamplerMode.Pixelated

-- Reused for every transformed draw to avoid creating a table each time.
local transformOptions = { CombineType = SOURCE_OVER, AlphaBlendType = DEFAULT_ALPHA, SamplingMode = SMOOTH }
local overwriteOptions = { CombineType = OVERWRITE }

-- Multiplies an image's alpha by the alpha of `mask`. The mask must cover the whole image.
function Compositor.applyMask(image: EditableImage, mask: EditableImage, x: number, y: number)
	image:DrawImage(Vector2.new(x, y), mask, COMBINE_MULTIPLY, LOCK_COLOR)
end

function Compositor.applyAlpha(image: EditableImage, alpha: number)
	image:DrawRectangle(Vector2.zero, image.Size, WHITE, 1 - alpha, COMBINE_MULTIPLY, LOCK_COLOR)
end

-- Copy of an image in which transparent pixels near an edge take the colour of that edge, so that
-- filtering never mixes in black. Colour and alpha of visible pixels are unchanged.
function Compositor.bleed(source: EditableImage, padding: number): EditableImage
	local width, height = source.Size.X + padding * 2, source.Size.Y + padding * 2
	local offset = Vector2.new(padding, padding)
	-- Doubling alpha eight times makes every pixel that is visible at all fully opaque.
	local solid = Cache.createImage(width, height)
	solid:DrawImage(offset, source, OVERWRITE)
	for _ = 1, 8 do
		solid:DrawImage(Vector2.zero, solid, COMBINE_ADD, LOCK_COLOR)
	end
	-- Each pass spreads twice as far as the last: 7 pixels in all, enough for three halvings.
	for _, distance in { 1, 2, 4 } do
		local grown = Cache.createImage(width, height)
		for y = -distance, distance, distance do
			for x = -distance, distance, distance do
				if x ~= 0 or y ~= 0 then
					grown:DrawImage(Vector2.new(x, y), solid, SOURCE_OVER)
				end
			end
		end
		grown:DrawImage(Vector2.zero, solid, SOURCE_OVER)
		solid:Destroy()
		solid = grown
	end
	solid:DrawRectangle(Vector2.zero, solid.Size, WHITE, 1, OVERWRITE, LOCK_COLOR)
	solid:DrawImage(offset, source, OVERWRITE, LOCK_COLOR)
	return solid
end

-- Copies a region of the targets into a new image, blurred and reduced.
-- Returns the image and its reduction factor.
function Compositor.blurRegion(
	targets: { Target },
	x: number,
	y: number,
	width: number,
	height: number,
	sigma: number
): (EditableImage, number)
	local factor, remaining = Blur.reduction(sigma)
	local scale = if factor > 1 then 0.5 else 1
	local w, h = math.ceil(width * scale), math.ceil(height * scale)
	local image = Cache.createImage(w, h)
	for _, target in targets do
		if factor > 1 then
			image:DrawImageTransformed(
				Vector2.new((target.x + target.width / 2 - x) * scale, (target.y + target.height / 2 - y) * scale),
				Vector2.new(scale, scale),
				0,
				target.image,
				overwriteOptions
			)
		else
			image:DrawImage(Vector2.new(target.x - x, target.y - y), target.image, OVERWRITE)
		end
	end
	-- Repeated halving is an exact box average at every step.
	local reached = if factor > 1 then 2 else 1
	while reached < factor do
		local halfW, halfH = math.ceil(w / 2), math.ceil(h / 2)
		local half = Cache.createImage(halfW, halfH)
		half:DrawImageTransformed(Vector2.new(w / 4, h / 4), Vector2.new(0.5, 0.5), 0, image, overwriteOptions)
		image:Destroy()
		image, w, h = half, halfW, halfH
		reached *= 2
	end
	local size = Vector2.new(w, h)
	local pixels = image:ReadPixelsBuffer(Vector2.zero, size)
	Blur.color(pixels, w, h, remaining)
	image:WritePixelsBuffer(Vector2.zero, size, pixels)
	return image, factor
end

local function drawBackdrop(ops: Ops.Ops, i: number, targets: { Target })
	local backdrop: Ops.Backdrop = ops.texture[i]
	local mask = backdrop.mask
	local x, y = ops.px[i], ops.py[i]
	local x0, y0, x1, y1 = ops.x0[i], ops.y0[i], ops.x1[i], ops.y1[i]
	local small, factor = Compositor.blurRegion(targets, x0, y0, x1 - x0, y1 - y0, backdrop.sigma)
	local smallSize = small.Size

	local glass = Cache.createImage(mask.width, mask.height)
	glass:DrawImageTransformed(
		Vector2.new(x0 - x + smallSize.X * factor / 2, y0 - y + smallSize.Y * factor / 2),
		Vector2.new(factor, factor),
		0,
		small,
		overwriteOptions
	)
	small:Destroy()
	if backdrop.transparency < 1 then
		glass:DrawRectangle(Vector2.zero, glass.Size, backdrop.color, backdrop.transparency, SOURCE_OVER)
	end
	Compositor.applyMask(glass, mask.image, 0, 0)
	for _, target in targets do
		target.image:DrawImage(Vector2.new(x - target.x, y - target.y), glass, SOURCE_OVER)
	end
	glass:Destroy()
end

local function drawTransformed(
	ops: Ops.Ops,
	i: number,
	image: EditableImage,
	x: number,
	y: number,
	combine: Enum.ImageCombineType,
	alpha: Enum.ImageAlphaType
)
	transformOptions.CombineType = combine
	transformOptions.AlphaBlendType = alpha
	transformOptions.SamplingMode = if ops.pixelated[i] then PIXELATED else SMOOTH
	image:DrawImageTransformed(
		Vector2.new(x, y),
		Vector2.new(ops.sx[i], ops.sy[i]),
		ops.rotation[i],
		ops.texture[i].image,
		transformOptions
	)
end

local function drawOp(ops: Ops.Ops, i: number, target: Target)
	local x0, y0, x1, y1 = ops.x0[i], ops.y0[i], ops.x1[i], ops.y1[i]
	local tx, ty = target.x, target.y
	if x0 >= tx + target.width or y0 >= ty + target.height or x1 <= tx or y1 <= ty then
		return
	end
	local kind, blend = ops.kind[i], ops.blend[i]
	local image = target.image

	if kind == 1 then
		x0 = math.max(x0, tx)
		y0 = math.max(y0, ty)
		x1 = math.min(x1, tx + target.width)
		y1 = math.min(y1, ty + target.height)
		image:DrawRectangle(
			Vector2.new(x0 - tx, y0 - ty),
			Vector2.new(x1 - x0, y1 - y0),
			ops.color[i],
			ops.transparency[i],
			COMBINE[blend],
			ALPHA[blend]
		)
		return
	end

	local source: EditableImage = ops.texture[i].image
	local px, py = ops.px[i], ops.py[i]
	if not ops.clipped[i] then
		if kind == 2 then
			image:DrawImage(Vector2.new(px - tx, py - ty), source, COMBINE[blend], ALPHA[blend])
		else
			drawTransformed(ops, i, image, px - tx, py - ty, COMBINE[blend], ALPHA[blend])
		end
		return
	end

	-- The engine only clips to image edges, so a partly clipped sprite goes through an image
	-- exactly the size of its visible part.
	x0 = math.max(x0, tx)
	y0 = math.max(y0, ty)
	x1 = math.min(x1, tx + target.width)
	y1 = math.min(y1, ty + target.height)
	local part = Cache.createImage(x1 - x0, y1 - y0)
	local combine = OVERWRITE
	if blend == MULTIPLY then
		part:DrawRectangle(Vector2.zero, part.Size, WHITE, 0, OVERWRITE)
		combine = SOURCE_OVER
	end
	if kind == 2 then
		part:DrawImage(Vector2.new(px - x0, py - y0), source, combine)
	else
		drawTransformed(ops, i, part, px - x0, py - y0, combine, DEFAULT_ALPHA)
	end
	image:DrawImage(Vector2.new(x0 - tx, y0 - ty), part, COMBINE[blend], ALPHA[blend])
	part:Destroy()
end

function Compositor.run(ops: Ops.Ops, targets: { Target })
	for i = 1, ops.count do
		if ops.kind[i] == 4 then
			drawBackdrop(ops, i, targets)
		else
			for _, target in targets do
				drawOp(ops, i, target)
			end
		end
	end
end

return Compositor
