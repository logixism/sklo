--!strict

-- The day is five prints of the same city. Each uses its own few inks, always flat, never blended.
-- The world changes from one to the next at a hard vertical edge.
export type Inks = {
	sky: vector,
	-- Sun or moon: ink, place across the screen (0 to 1), height above the river, and radius.
	disc: vector,
	discX: number,
	discHeight: number,
	discRadius: number,
	cloud: vector,
	far: vector,
	-- The four plates of the landmarks: walls, shaded sides, colour, and windows.
	body: vector,
	shade: vector,
	accent: vector,
	light: vector,
	-- River from the surface down, and the edge of the water.
	shallow: vector,
	middle: vector,
	deep: vector,
	crest: vector,
	bed: vector,
	fish: vector,
	text: vector,
	raining: boolean,
}

local rgb = vector.create
local BLACK, PAPER, RED = rgb(24, 22, 24), rgb(242, 230, 180), rgb(230, 66, 38)

local morning: Inks = {
	sky = PAPER,
	disc = RED,
	discX = 0.74,
	discHeight = 232,
	discRadius = 104,
	cloud = rgb(252, 246, 218),
	far = rgb(224, 206, 146),
	body = rgb(253, 248, 228),
	shade = BLACK,
	accent = RED,
	light = BLACK,
	shallow = rgb(62, 134, 138),
	middle = rgb(36, 98, 106),
	deep = rgb(20, 62, 72),
	crest = rgb(253, 248, 228),
	bed = rgb(12, 40, 48),
	fish = RED,
	text = BLACK,
	raining = false,
}

local noon: Inks = {
	sky = rgb(148, 190, 194),
	disc = rgb(253, 248, 228),
	discX = 0.62,
	discHeight = 420,
	discRadius = 84,
	cloud = rgb(222, 232, 224),
	far = rgb(118, 164, 170),
	body = rgb(250, 240, 204),
	shade = rgb(30, 46, 56),
	accent = RED,
	light = rgb(30, 46, 56),
	shallow = rgb(28, 104, 130),
	middle = rgb(18, 74, 98),
	deep = rgb(12, 48, 68),
	crest = rgb(250, 240, 204),
	bed = rgb(8, 30, 44),
	fish = rgb(246, 150, 44),
	text = rgb(24, 32, 38),
	raining = false,
}

local rain: Inks = {
	sky = rgb(134, 138, 130),
	-- No sun today, and so nothing of it in the water.
	disc = rgb(134, 138, 130),
	discX = 0.5,
	discHeight = 0,
	discRadius = 0,
	cloud = rgb(104, 108, 102),
	far = rgb(114, 118, 110),
	body = rgb(206, 202, 184),
	shade = rgb(34, 36, 36),
	accent = rgb(190, 58, 38),
	light = rgb(244, 206, 98),
	shallow = rgb(70, 88, 84),
	middle = rgb(50, 66, 64),
	deep = rgb(34, 46, 46),
	crest = rgb(214, 212, 196),
	bed = rgb(22, 30, 30),
	fish = rgb(244, 206, 98),
	text = rgb(24, 24, 24),
	raining = true,
}

local evening: Inks = {
	sky = RED,
	disc = rgb(248, 216, 124),
	discX = 0.7,
	discHeight = 96,
	discRadius = 150,
	cloud = rgb(204, 48, 30),
	far = rgb(182, 40, 28),
	body = BLACK,
	shade = rgb(88, 26, 24),
	-- Orange, so domes and the ferris wheel do not sink into the red sky.
	accent = rgb(250, 158, 60),
	light = rgb(248, 216, 124),
	shallow = rgb(70, 28, 32),
	middle = rgb(46, 22, 28),
	deep = rgb(28, 16, 22),
	crest = rgb(248, 216, 124),
	bed = rgb(14, 10, 14),
	fish = rgb(248, 216, 124),
	text = BLACK,
	raining = false,
}

local night: Inks = {
	sky = rgb(26, 28, 34),
	disc = PAPER,
	discX = 0.76,
	discHeight = 380,
	discRadius = 72,
	cloud = rgb(40, 44, 52),
	far = rgb(44, 48, 56),
	body = rgb(82, 86, 90),
	shade = rgb(14, 14, 18),
	accent = RED,
	light = rgb(248, 206, 92),
	shallow = rgb(24, 46, 56),
	middle = rgb(16, 32, 42),
	deep = rgb(10, 20, 28),
	crest = rgb(150, 166, 166),
	bed = rgb(5, 10, 15),
	fish = PAPER,
	text = PAPER,
	raining = false,
}

local Inks = {}

-- In the order they pass during one swim.
Inks.DAY = { morning, noon, rain, evening, night }
-- The red half of the title and the ending.
Inks.POSTER = evening

function Inks.color(ink: vector): Color3
	return Color3.fromRGB(ink.x, ink.y, ink.z)
end

return Inks
