--!strict
--!native
--!optimize 2

-- Display list of primitive operations, stored as parallel arrays that are reused every frame.
-- Every operation carries a hash of its inputs, which lets a surface skip tiles whose
-- operations did not change since they were last drawn.
local Cache = require("./Cache")
local Hash = require("./Hash")

type Texture = Cache.Texture

local CT, AT = Enum.ImageCombineType, Enum.ImageAlphaType

export type BlendMode =
	"srcOver"
	| "src"
	| "srcATop"
	| "add"
	| "multiply"
	| "screen"
	| "darken"
	| "lighten"
	| "overlay"
	| "softLight"
	| "hardLight"
	| "difference"
	| "erase"

local Ops = {
	RECT = 1,
	BLIT = 2,
	TRANSFORM = 3,
	BACKDROP = 4,
	-- Blend indices into COMBINE and ALPHA.
	BLEND = {
		srcOver = 1,
		src = 2,
		srcATop = 3,
		add = 4,
		multiply = 5,
		screen = 6,
		darken = 7,
		lighten = 8,
		overlay = 9,
		softLight = 10,
		hardLight = 11,
		difference = 12,
		erase = 13,
	} :: { [string]: number },
	COMBINE = {
		CT.BlendSourceOver,
		CT.Overwrite,
		CT.BlendSourceOver,
		CT.Add,
		CT.Multiply,
		CT.Screen,
		CT.Darken,
		CT.Lighten,
		CT.Overlay,
		CT.SoftLight,
		CT.HardLight,
		CT.Difference,
		CT.Subtract,
	},
	-- Artistic modes recolour what is already there, so they never change its alpha.
	ALPHA = {
		AT.Default,
		AT.Default,
		AT.LockCanvasAlpha,
		AT.LockCanvasAlpha,
		AT.LockCanvasAlpha,
		AT.LockCanvasAlpha,
		AT.LockCanvasAlpha,
		AT.LockCanvasAlpha,
		AT.LockCanvasAlpha,
		AT.LockCanvasAlpha,
		AT.LockCanvasAlpha,
		AT.LockCanvasAlpha,
		AT.LockCanvasColor,
	},
}

local MULTIPLY = Ops.BLEND.multiply
local WHITE = Color3.new(1, 1, 1)

export type Backdrop = {
	mask: Texture,
	sigma: number,
	color: Color3,
	transparency: number,
}

export type Ops = {
	count: number,
	kind: { number },
	texture: { any },
	-- Clipped device bounds.
	x0: { number },
	y0: { number },
	x1: { number },
	y1: { number },
	-- Top-left for BLIT and BACKDROP, centre for TRANSFORM.
	px: { number },
	py: { number },
	sx: { number },
	sy: { number },
	rotation: { number },
	color: { Color3 },
	transparency: { number },
	blend: { number },
	clipped: { boolean },
	pixelated: { boolean },
	hash1: { number },
	hash2: { number },
}

function Ops.blendIndex(mode: BlendMode?): number
	return Ops.BLEND[(mode or "srcOver") :: string]
end

function Ops.new(): Ops
	return {
		count = 0,
		kind = {},
		texture = {},
		x0 = {},
		y0 = {},
		x1 = {},
		y1 = {},
		px = {},
		py = {},
		sx = {},
		sy = {},
		rotation = {},
		color = {},
		transparency = {},
		blend = {},
		clipped = {},
		pixelated = {},
		hash1 = {},
		hash2 = {},
	}
end

-- Solid rectangle with integer bounds that are already clipped.
function Ops.rect(ops: Ops, x0: number, y0: number, x1: number, y1: number, color: Color3, alpha: number, blend: number)
	if blend == MULTIPLY then
		color = WHITE:Lerp(color, alpha)
		alpha = 1
	end
	local n = ops.count + 1
	ops.count = n
	ops.kind[n] = 1
	ops.x0[n], ops.y0[n], ops.x1[n], ops.y1[n] = x0, y0, x1, y1
	ops.color[n] = color
	ops.transparency[n] = 1 - alpha
	ops.blend[n] = blend
	local h1, h2 = Hash.mix(Hash.SEED1, Hash.SEED2, blend)
	h1, h2 = Hash.mix(h1, h2, x0)
	h1, h2 = Hash.mix(h1, h2, y0)
	h1, h2 = Hash.mix(h1, h2, x1)
	h1, h2 = Hash.mix(h1, h2, y1)
	h1, h2 = Hash.mix(h1, h2, color.R)
	h1, h2 = Hash.mix(h1, h2, color.G)
	h1, h2 = Hash.mix(h1, h2, color.B)
	h1, h2 = Hash.mix(h1, h2, alpha)
	ops.hash1[n], ops.hash2[n] = h1, h2
end

local function push(
	ops: Ops,
	kind: number,
	texture: any,
	px: number,
	py: number,
	x0: number,
	y0: number,
	x1: number,
	y1: number,
	clipX0: number,
	clipY0: number,
	clipX1: number,
	clipY1: number,
	blend: number
): number?
	local clipped = false
	if x0 < clipX0 then
		x0, clipped = clipX0, true
	end
	if y0 < clipY0 then
		y0, clipped = clipY0, true
	end
	if x1 > clipX1 then
		x1, clipped = clipX1, true
	end
	if y1 > clipY1 then
		y1, clipped = clipY1, true
	end
	if x0 >= x1 or y0 >= y1 then
		return nil
	end
	local n = ops.count + 1
	ops.count = n
	ops.kind[n] = kind
	ops.texture[n] = texture
	ops.x0[n], ops.y0[n], ops.x1[n], ops.y1[n] = x0, y0, x1, y1
	ops.px[n], ops.py[n] = px, py
	ops.blend[n] = blend
	ops.clipped[n] = clipped
	local h1, h2 = Hash.mix(Hash.SEED1, Hash.SEED2, blend + kind * 32)
	h1, h2 = Hash.mix(h1, h2, px)
	h1, h2 = Hash.mix(h1, h2, py)
	if clipped then
		h1, h2 = Hash.mix(h1, h2, x0)
		h1, h2 = Hash.mix(h1, h2, y0)
		h1, h2 = Hash.mix(h1, h2, x1)
		h1, h2 = Hash.mix(h1, h2, y1)
	end
	ops.hash1[n], ops.hash2[n] = h1, h2
	return n
end

local function hashTexture(ops: Ops, n: number, texture: Texture)
	local h1, h2 = Hash.mix(ops.hash1[n], ops.hash2[n], texture.id)
	ops.hash1[n], ops.hash2[n] = Hash.mix(h1, h2, texture.version)
end

-- Copies a texture with its top-left at integer (x, y).
function Ops.blit(
	ops: Ops,
	texture: Texture,
	x: number,
	y: number,
	clipX0: number,
	clipY0: number,
	clipX1: number,
	clipY1: number,
	blend: number
)
	local n = push(ops, 2, texture, x, y, x, y, x + texture.width, y + texture.height, clipX0, clipY0, clipX1, clipY1, blend)
	if n then
		hashTexture(ops, n, texture)
	end
end

-- Draws a texture centred on (cx, cy), filtered unless `pixelated`. Rotation is in radians.
function Ops.transform(
	ops: Ops,
	texture: Texture,
	cx: number,
	cy: number,
	sx: number,
	sy: number,
	rotation: number,
	clipX0: number,
	clipY0: number,
	clipX1: number,
	clipY1: number,
	blend: number,
	pixelated: boolean?
)
	local cos, sin = math.abs(math.cos(rotation)), math.abs(math.sin(rotation))
	local halfW, halfH = texture.width * math.abs(sx) / 2, texture.height * math.abs(sy) / 2
	local ex, ey = cos * halfW + sin * halfH, sin * halfW + cos * halfH
	local x0, y0 = math.floor(cx - ex), math.floor(cy - ey)
	local x1, y1 = math.ceil(cx + ex), math.ceil(cy + ey)
	local n = push(ops, 3, texture, cx, cy, x0, y0, x1, y1, clipX0, clipY0, clipX1, clipY1, blend)
	if n then
		ops.sx[n], ops.sy[n], ops.rotation[n] = sx, sy, math.deg(rotation)
		ops.pixelated[n] = pixelated == true
		hashTexture(ops, n, texture)
		local h1, h2 = Hash.mix(ops.hash1[n], ops.hash2[n], sx * 256)
		h1, h2 = Hash.mix(h1, h2, sy * 256)
		h1, h2 = Hash.mix(h1, h2, if pixelated then 1 else 0)
		ops.hash1[n], ops.hash2[n] = Hash.mix(h1, h2, rotation * 256)
	end
end

-- Blurs what has been drawn so far behind `mask`, whose top-left sits at (x, y).
-- Bounds cover every pixel the blur reads, so any tile that feeds it is redrawn with it.
function Ops.backdrop(
	ops: Ops,
	backdrop: Backdrop,
	x: number,
	y: number,
	clipX0: number,
	clipY0: number,
	clipX1: number,
	clipY1: number
)
	local mask = backdrop.mask
	local reach = math.ceil(backdrop.sigma * 3)
	local count = ops.count
	local n = push(
		ops,
		4,
		backdrop,
		x,
		y,
		x - reach,
		y - reach,
		x + mask.width + reach,
		y + mask.height + reach,
		clipX0,
		clipY0,
		clipX1,
		clipY1,
		1
	)
	if n then
		hashTexture(ops, n, mask)
		local h1, h2 = ops.hash1[n], ops.hash2[n]
		h1, h2 = Hash.mix(h1, h2, backdrop.sigma)
		h1, h2 = Hash.mix(h1, h2, backdrop.color.R)
		h1, h2 = Hash.mix(h1, h2, backdrop.color.G)
		h1, h2 = Hash.mix(h1, h2, backdrop.color.B)
		h1, h2 = Hash.mix(h1, h2, backdrop.transparency)
		local x0, y0, x1, y1 = ops.x0[n], ops.y0[n], ops.x1[n], ops.y1[n]
		for i = 1, count do
			if ops.x0[i] < x1 and ops.x1[i] > x0 and ops.y0[i] < y1 and ops.y1[i] > y0 then
				h1, h2 = Hash.fold(h1, h2, ops.hash1[i], ops.hash2[i])
			end
		end
		ops.hash1[n], ops.hash2[n] = h1, h2
	end
end

-- Hash of every operation touching a region.
function Ops.signature(ops: Ops, x0: number, y0: number, x1: number, y1: number): (number, number)
	local ox0, oy0, ox1, oy1 = ops.x0, ops.y0, ops.x1, ops.y1
	local hash1, hash2 = ops.hash1, ops.hash2
	local h1, h2 = Hash.SEED1, Hash.SEED2
	for i = 1, ops.count do
		if ox0[i] < x1 and ox1[i] > x0 and oy0[i] < y1 and oy1[i] > y0 then
			h1 = (h1 * 1664525 + hash1[i]) % 4294967296
			h2 = (h2 * 1103515 + hash2[i]) % 4294967296
		end
	end
	return h1, h2
end

return Ops
