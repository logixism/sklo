--!strict
--!native
--!optimize 2

-- Gaussian-like blur. Large radii are handled at reduced resolution, so callers pick a downscale
-- factor with Blur.reduction, blur the small image here, then let the engine upscale it.
local Blur = {}

-- Largest power-of-two factor that keeps at least 1.5 pixels of sigma, and the remaining sigma.
function Blur.reduction(sigma: number): (number, number)
	local factor = 1
	while sigma / factor >= 3 do
		factor *= 2
	end
	return factor, sigma / factor
end

-- Box radius whose `passes` repeated applications have the requested variance.
local function boxRadius(sigma: number, passes: number): number
	local width = math.sqrt(12 * sigma * sigma / passes + 1)
	return math.max(1, (width / 2) // 1)
end

local function boxAlpha(source: { number }, target: { number }, lines: number, count: number, lineStep: number, step: number, radius: number)
	local scale = 1 / (2 * radius + 1)
	for line = 0, lines - 1 do
		local base = line * lineStep + 1
		local sum = 0
		for i = 0, math.min(radius, count) - 1 do
			sum += source[base + i * step]
		end
		for i = 0, count - 1 do
			if i + radius < count then
				sum += source[base + (i + radius) * step]
			end
			if i - radius - 1 >= 0 then
				sum -= source[base + (i - radius - 1) * step]
			end
			target[base + i * step] = sum * scale
		end
	end
end

-- Blurs the alpha channel of white RGBA pixels in place. Outside the image counts as empty.
function Blur.alpha(pixels: buffer, width: number, height: number, sigma: number)
	local count = width * height
	local front, back = table.create(count, 0), table.create(count, 0)
	for i = 0, count - 1 do
		front[i + 1] = buffer.readu8(pixels, i * 4 + 3)
	end
	local radius = boxRadius(sigma, 3)
	for _ = 1, 3 do
		boxAlpha(front, back, height, width, width, 1, radius)
		boxAlpha(back, front, width, height, 1, width, radius)
	end
	for i = 0, count - 1 do
		buffer.writeu32(pixels, i * 4, ((front[i + 1] + 0.5) // 1) * 16777216 + 16777215)
	end
end

local function boxColor(
	sourceRgb: { vector },
	sourceA: { number },
	targetRgb: { vector },
	targetA: { number },
	lines: number,
	count: number,
	lineStep: number,
	step: number,
	radius: number
)
	local scale = 1 / (2 * radius + 1)
	for line = 0, lines - 1 do
		local base = line * lineStep + 1
		local last = base + (count - 1) * step
		local rgb, alpha = sourceRgb[base] * (radius + 1), sourceA[base] * (radius + 1)
		for i = 1, radius do
			local at = math.min(base + i * step, last)
			rgb += sourceRgb[at]
			alpha += sourceA[at]
		end
		for i = 0, count - 1 do
			local at = base + i * step
			targetRgb[at] = rgb * scale
			targetA[at] = alpha * scale
			local enter = math.min(at + (radius + 1) * step, last)
			local leave = math.max(at - radius * step, base)
			rgb += sourceRgb[enter] - sourceRgb[leave]
			alpha += sourceA[enter] - sourceA[leave]
		end
	end
end

-- Blurs RGBA pixels in place, weighting colour by alpha. Edges are clamped.
function Blur.color(pixels: buffer, width: number, height: number, sigma: number)
	local count = width * height
	local rgbFront, rgbBack = table.create(count, vector.zero), table.create(count, vector.zero)
	local aFront, aBack = table.create(count, 0), table.create(count, 0)
	local readu8, writeu8 = buffer.readu8, buffer.writeu8
	for i = 0, count - 1 do
		local at = i * 4
		local a = readu8(pixels, at + 3)
		rgbFront[i + 1] = vector.create(readu8(pixels, at), readu8(pixels, at + 1), readu8(pixels, at + 2)) * a
		aFront[i + 1] = a
	end
	local radius = boxRadius(sigma, 2)
	for _ = 1, 2 do
		boxColor(rgbFront, aFront, rgbBack, aBack, height, width, width, 1, radius)
		boxColor(rgbBack, aBack, rgbFront, aFront, width, height, 1, width, radius)
	end
	for i = 0, count - 1 do
		local at = i * 4
		local a = aFront[i + 1]
		if a > 0.01 then
			local c = rgbFront[i + 1] / a
			writeu8(pixels, at, math.min(c.x + 0.5, 255))
			writeu8(pixels, at + 1, math.min(c.y + 0.5, 255))
			writeu8(pixels, at + 2, math.min(c.z + 0.5, 255))
		end
		writeu8(pixels, at + 3, math.clamp(a + 0.5, 0, 255))
	end
end

return Blur
