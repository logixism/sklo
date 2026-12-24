--!strict
--!native
--!optimize 2

-- The printed world as the shaders see it. The river and the glass look inks up here instead of reading
-- the screen, so what they show always matches the picture behind them.
local Look = {}

-- Width of the city before it repeats, its height, and how fast it scrolls compared to the river.
Look.TILE = 2880
Look.CITY_HEIGHT = 384
Look.CITY_SCROLL = 0.32
Look.FAR_SCROLL = 0.13
-- Pixels per unit in the shaders' copy of the city. Red holds the number of the topmost plate
-- (0 is none), green is 1 where the outskirts stand.
Look.DENSITY = 0.45
-- Depths where the river changes ink.
Look.MIDDLE, Look.DEEP = 235, 480

local CITY_SCROLL, FAR_SCROLL, DENSITY = Look.CITY_SCROLL, Look.FAR_SCROLL, Look.DENSITY

export type Print = {
	sky: vector,
	disc: vector,
	-- In world units: centre from the left of the screen, height above the river, squared radius.
	discX: number,
	discHeight: number,
	discArea: number,
	far: vector,
	-- Ink of every plate: walls, shade, colour, windows.
	plates: { vector },
	shallow: vector,
	middle: vector,
	deep: vector,
	crest: vector,
	shade: vector,
	text: vector,
}

export type Scene = {
	left: Print,
	right: Print,
	-- Where the prints meet, in units from the left of the screen.
	split: number,
	pixels: buffer,
	width: number,
	height: number,
	cityX: number,
	farX: number,
}

local function print(inks: any, viewWidth: number): Print
	return {
		sky = inks.sky,
		disc = inks.disc,
		discX = inks.discX * viewWidth,
		discHeight = inks.discHeight,
		discArea = inks.discRadius * inks.discRadius,
		far = inks.far,
		plates = { inks.body, inks.shade, inks.accent, inks.light },
		shallow = inks.shallow,
		middle = inks.middle,
		deep = inks.deep,
		crest = inks.crest,
		shade = inks.shade,
		text = inks.text,
	}
end

function Look.scene(uniforms: any, images: any): Scene
	local city = images.city
	return {
		left = print(uniforms.left, uniforms.viewWidth),
		right = print(uniforms.right, uniforms.viewWidth),
		split = uniforms.split,
		pixels = city.pixels,
		width = city.width,
		height = city.height,
		cityX = uniforms.cameraX * CITY_SCROLL * DENSITY,
		farX = uniforms.cameraX * FAR_SCROLL * DENSITY,
	}
end

-- Ink of the open water at a depth.
function Look.water(side: Print, depth: number): vector
	return if depth < Look.MIDDLE then side.shallow elseif depth < Look.DEEP then side.middle else side.deep
end

-- Ink above the river, `across` units from the left of the screen and `height` above the water.
function Look.air(scene: Scene, side: Print, across: number, height: number): vector
	local up = (height * DENSITY) // 1
	if up < 0 then
		up = 0
	end
	if up < scene.height then
		local row = (scene.height - 1 - up) * scene.width
		local column = across * DENSITY
		local plate = buffer.readu8(scene.pixels, (row + (scene.cityX + column) // 1 % scene.width) * 4)
		if plate > 0 then
			return side.plates[plate]
		end
		if buffer.readu8(scene.pixels, (row + (scene.farX + column) // 1 % scene.width) * 4 + 1) > 0 then
			return side.far
		end
	end
	local dx, dy = across - side.discX, height - side.discHeight
	return if dx * dx + dy * dy < side.discArea then side.disc else side.sky
end

return Look
