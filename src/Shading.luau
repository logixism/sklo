--!strict
--!native
--!optimize 2

-- Types and helpers for shader modules. A shader module returns a factory:
--
--     return function(context: Shading.Context)
--         local time = context.uniforms.time
--         return function(x, y)
--             return r, g, b, a -- 0 to 255
--         end
--     end
--
-- The factory runs once per worker per frame, so read uniforms and do per-frame maths there.
-- For full control return { row = function(y, pixels, offset) ... end } and write RGBA bytes.
local Shading = {}

export type Image = {
	pixels: buffer,
	width: number,
	height: number,
	-- Live images only: the first row held in `pixels` right now.
	top: number?,
}

export type Context = {
	uniforms: any,
	images: { [string]: Image },
	-- Size of the whole output.
	width: number,
	height: number,
}

-- Bilinear lookup at pixel coordinates, clamped to the edges. Returns 0 to 255 channels.
function Shading.sample(image: Image, x: number, y: number): (number, number, number, number)
	local pixels, width, height = image.pixels, image.width, image.height
	x -= 0.5
	y -= 0.5
	x = if x < 0 then 0 elseif x > width - 1 then width - 1 else x
	y = if y < 0 then 0 elseif y > height - 1 then height - 1 else y
	local x0, y0 = x // 1, y // 1
	local fx, fy = x - x0, y - y0
	local right = if x0 < width - 1 then 4 else 0
	local down = if y0 < height - 1 then width * 4 else 0
	local at = (y0 * width + x0) * 4
	local w11 = fx * fy
	local w10, w01 = fx - w11, fy - w11
	local w00 = 1 - fx - fy + w11
	local readu8 = buffer.readu8
	local b, c, d = at + right, at + down, at + right + down
	return readu8(pixels, at) * w00 + readu8(pixels, b) * w10 + readu8(pixels, c) * w01 + readu8(pixels, d) * w11,
		readu8(pixels, at + 1) * w00 + readu8(pixels, b + 1) * w10 + readu8(pixels, c + 1) * w01 + readu8(pixels, d + 1) * w11,
		readu8(pixels, at + 2) * w00 + readu8(pixels, b + 2) * w10 + readu8(pixels, c + 2) * w01 + readu8(pixels, d + 2) * w11,
		readu8(pixels, at + 3) * w00 + readu8(pixels, b + 3) * w10 + readu8(pixels, c + 3) * w01 + readu8(pixels, d + 3) * w11
end

function Shading.smoothstep(low: number, high: number, value: number): number
	local t = (value - low) / (high - low)
	t = if t < 0 then 0 elseif t > 1 then 1 else t
	return t * t * (3 - 2 * t)
end

return Shading
