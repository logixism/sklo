--!strict

-- The landmarks of Kharkiv, measured from photographs. One unit is roughly a quarter of a metre for the
-- tall ones; the small Mirror Stream is drawn larger so it can be seen.
local Pen = require("./Pen")

type Pen = Pen.Pen

local Landmarks = {}

type Grid = { width: number, height: number, stepX: number, stepY: number, top: number, bottom: number }

local function windows(pen: Pen, left: number, bottom: number, width: number, height: number, grid: Grid)
	local columns = math.floor((width - 4 + grid.stepX - grid.width) / grid.stepX)
	local margin = (width - (columns - 1) * grid.stepX - grid.width) / 2
	local rows = math.floor((height - grid.top - grid.bottom) / grid.stepY)
	for row = 0, rows - 1 do
		for column = 0, columns - 1 do
			pen:box("light", left + margin + column * grid.stepX, bottom + height - grid.top - row * grid.stepY - grid.height, grid.width, grid.height)
		end
	end
end

-- A wall lit from the left, with a grid of windows.
local function wall(pen: Pen, left: number, bottom: number, width: number, height: number, shaded: number, grid: Grid?)
	pen:box("body", left, bottom, width, height)
	pen:box("shade", left + width - shaded, bottom, shaded, height)
	if grid then
		windows(pen, left, bottom, width - shaded, height, grid)
		if shaded >= 9 then
			-- Windows on the shaded side only show in prints where they are lit.
			local narrow = table.clone(grid)
			narrow.width = math.min(grid.width, shaded - 4)
			windows(pen, left + width - shaded, bottom, shaded, height, narrow)
		end
	end
end

-- Derzhprom, 1928. One wide building: slabs that step up towards two central towers, and two gates
-- where the bridges between its three parts cross the street.
local CONCRETE: Grid = { width = 10.8, height = 7.6, stepX = 13.2, stepY = 12.4, top = 7, bottom = 6 }

local function slab(pen: Pen, left: number, width: number, height: number)
	-- A thin edge keeps a white slab apart from the white one behind it.
	pen:box("shade", left - 1.4, 0, 1.4, height)
	wall(pen, left, 0, width, height, width * 0.14, CONCRETE)
end

local BRIDGE: Grid = { width = 10.8, height = 7.6, stepX = 13.2, stepY = 12.4, top = 5, bottom = 3 }

function Landmarks.derzhprom(pen: Pen)
	-- The mast on the right central tower.
	pen:line("shade", 397, 236, 404, 304, 2.2)
	pen:line("shade", 417, 236, 410, 304, 2.2)
	for level = 0, 4 do
		local h, reach = 238 + level * 13, 9.4 - level * 1.35
		pen:line("shade", 407 - reach, h, 407 + reach - 1.2, h + 13, 1.4)
		pen:line("shade", 407 + reach, h, 407 - reach + 1.2, h + 13, 1.4)
	end
	pen:box("shade", 395, 302, 24, 4)
	pen:line("shade", 407, 304, 407, 360, 2.2)
	pen:box("shade", 402, 322, 10, 2)
	pen:box("shade", 403, 338, 8, 2)

	for _, left in { 266, 382 } do
		slab(pen, left, 52, 214)
		wall(pen, left + 7, 214, 38, 16, 6, CONCRETE)
	end
	pen:box("shade", 396, 230, 22, 7)
	for _, left in { 148, 490 } do
		slab(pen, left, 62, 184)
		wall(pen, left + 8, 184, 46, 15, 7, CONCRETE)
		-- Chimneys.
		pen:box("shade", left + 12, 199, 5, 9)
		pen:box("shade", left + 44, 199, 5, 7)
	end
	slab(pen, 246, 34, 146)
	slab(pen, 420, 34, 146)
	slab(pen, 80, 78, 142)
	slab(pen, 542, 78, 142)
	slab(pen, 0, 94, 114)
	slab(pen, 606, 94, 114)

	-- The bridges, three floors deep, over open gates.
	for _, left in { 204, 448 } do
		pen:box("body", left, 82, 48, 46)
		windows(pen, left, 82, 48, 46, BRIDGE)
		pen:box("shade", left, 78, 48, 5)
	end

	-- The main entrance with its tall glazing.
	wall(pen, 314, 0, 72, 122, 0, nil)
	for pane = 0, 4 do
		pen:box("light", 320 + pane * 12.8, 40, 9, 72)
		pen:box("body", 320 + pane * 12.8, 75, 9, 2.4)
	end
	pen:box("shade", 308, 31, 84, 5)
	for door = 0, 5 do
		pen:box("light", 318 + door * 11, 0, 8, 27)
	end
end

-- The House with the Spire: a heavy corner tower with a crown of obelisks between two long wings.
local FLATS: Grid = { width = 6.4, height = 10.4, stepX = 14.6, stepY = 17, top = 12, bottom = 34 }

local function obelisk(pen: Pen, middle: number, bottom: number, size: number)
	pen:box("shade", middle - size * 0.16, bottom, size * 0.32, size * 0.24)
	pen:poly("shade", { middle - size * 0.12, bottom + size * 0.24, middle - size * 0.045, bottom + size * 0.94, middle, bottom + size, middle + size * 0.045, bottom + size * 0.94, middle + size * 0.12, bottom + size * 0.24 })
end

function Landmarks.spire(pen: Pen)
	for _, left in { 0, 236 } do
		wall(pen, left, 0, 124, 160, 14, FLATS)
		pen:box("shade", left, 30, 124, 2.4)
		for shop = 0, 4 do
			pen:arch("light", left + 7 + shop * 19.4, 0, 12, 23)
		end
		pen:box("body", left - 4, 160, 132, 5)
		pen:box("shade", left - 5, 165, 134, 3)
		pen:box("body", left, 168, 124, 6)
	end
	for _, spot in { { 6, 20 }, { 17, 15 }, { 354, 20 }, { 343, 15 } } do
		obelisk(pen, spot[1], 174, spot[2])
	end

	-- The tower: tall pilasters between columns of windows.
	wall(pen, 114, 0, 132, 218, 20, nil)
	for column = 0, 5 do
		local x = 123 + column * 21.4
		for floor = 0, 10 do
			pen:box("light", x, 44 + floor * 15.2, 7.4, 10.4)
		end
		if column > 0 then
			pen:box("shade", x - 8, 38, 1.8, 172)
		end
	end
	pen:box("shade", 110, 34, 140, 4)
	for arch = 0, 4 do
		pen:arch("light", 120 + arch * 21.4, 0, 14, 28)
	end
	pen:box("shade", 111, 208, 138, 2)
	pen:box("body", 106, 218, 148, 5)
	pen:box("shade", 104, 223, 152, 4)

	-- The crown.
	wall(pen, 118, 227, 124, 22, 17, nil)
	for opening = 0, 6 do
		pen:arch("light", 124 + opening * 17, 230, 7, 14)
	end
	pen:box("shade", 115, 249, 130, 3)
	for side = -1, 1, 2 do
		for _, spot in { { 60, 18 }, { 52, 27 }, { 42, 36 }, { 32, 26 }, { 25, 15 } } do
			obelisk(pen, 180 + side * spot[1], 252, spot[2])
		end
	end
	-- The turret, with nothing between its pillars but sky, then the ball and the spire.
	pen:box("body", 164, 252, 7, 40)
	pen:box("body", 177.5, 252, 5, 40)
	pen:box("shade", 189, 252, 7, 40)
	wall(pen, 164, 252, 32, 6, 7, nil)
	wall(pen, 164, 290, 32, 15, 7, nil)
	pen:box("shade", 160, 291, 40, 3)
	pen:box("shade", 160, 304, 40, 4)
	for _, x in { 163, 172, 188, 197 } do
		pen:disc("shade", x, 310, 2.8)
	end
	pen:disc("shade", 180, 316, 7)
	pen:poly("shade", { 177.4, 321, 178.8, 352, 181.2, 352, 182.6, 321 })
	pen:poly("shade", { 178, 350, 176.8, 358, 180, 368, 183.2, 358, 182, 350 })
end

-- Red and white brick: a wall with a stripe every few courses.
local function brick(pen: Pen, left: number, bottom: number, width: number, height: number, shaded: number)
	wall(pen, left, bottom, width, height, shaded, nil)
	for level = 4, height - 5, 10.4 do
		pen:box("accent", left, bottom + level, width - shaded, 4.8)
	end
end

-- The Annunciation Cathedral: one great dome on an arcaded drum, small domes at the corners, and the
-- bell tower with its black tiered top rising behind on the left.
function Landmarks.annunciation(pen: Pen)
	brick(pen, 24, 0, 56, 158, 12)
	pen:box("shade", 21, 158, 62, 4)
	brick(pen, 30, 162, 44, 50, 9)
	pen:arch("light", 38, 168, 10, 34)
	pen:arch("light", 53, 168, 10, 34)
	pen:box("shade", 27, 212, 50, 4)
	-- A bell-shaped skirt, a lantern, a smaller skirt, and a ball under the cross.
	pen:poly("shade", { 29, 216, 36, 224, 40, 236, 42.5, 252, 61.5, 252, 64, 236, 68, 224, 75, 216 })
	pen:box("shade", 38, 251, 28, 3.4)
	pen:box("shade", 44, 254, 16, 22)
	pen:arch("body", 47, 256, 3.4, 16)
	pen:arch("body", 53.6, 256, 3.4, 16)
	pen:box("shade", 40, 275, 24, 3)
	pen:poly("shade", { 41, 278, 46, 284, 49, 296, 50, 308, 54, 308, 55, 296, 58, 284, 63, 278 })
	pen:disc("shade", 52, 308, 5)
	pen:cross("shade", 52, 308, 50)

	-- The drum: tall windows below, a band of little arches under the dome.
	brick(pen, 70, 50, 104, 96, 20)
	for window = 0, 4 do
		pen:arch("body", 76 + window * 15.6, 84, 12, 50)
		pen:arch("light", 78 + window * 15.6, 84, 8, 46)
	end
	pen:box("shade", 66, 146, 112, 4)
	wall(pen, 74, 150, 96, 14, 16, nil)
	for window = 0, 7 do
		pen:arch("light", 77.5 + window * 9, 151, 5.6, 10)
	end
	pen:box("shade", 70, 164, 104, 3.4)
	pen:helmet("shade", 122, 167, 46, 52)
	pen:poly("shade", { 106, 215, 115, 221, 119, 231, 120, 238, 124, 238, 125, 231, 129, 221, 138, 215 })
	pen:cross("shade", 122, 235, 34)

	-- Walls, the round roof of the apse, and the corner domes.
	brick(pen, 0, 0, 252, 62, 24)
	pen:helmet("shade", 122, 62, 46, 20)
	brick(pen, 80, 0, 84, 62, 12)
	for _, x in { 87, 104, 121, 138 } do
		pen:arch("body", x - 2, 14, 14, 34)
		pen:arch("light", x, 14, 10, 31)
	end
	for _, x in { 14, 34, 54, 180, 200 } do
		pen:arch("body", x - 2, 16, 13, 30)
		pen:arch("light", x, 16, 9, 27)
	end
	for _, middle in { 26, 212 } do
		brick(pen, middle - 24, 62, 48, 36, 11)
		for window = 0, 2 do
			pen:arch("light", middle - 19 + window * 12, 67, 7, 25)
		end
		pen:box("shade", middle - 27, 98, 54, 3.4)
		pen:helmet("shade", middle, 101, 25, 20)
		pen:cross("shade", middle, 121, 24)
	end
end

local function pediment(pen: Pen, left: number, bottom: number, width: number, height: number)
	pen:box("shade", left, bottom, width, 3)
	pen:poly("body", { left, bottom + 3, left + width / 2, bottom + height, left + width, bottom + 3 })
	pen:line("shade", left, bottom + 3, left + width / 2, bottom + height, 2.6)
	pen:line("shade", left + width / 2, bottom + height, left + width, bottom + 3, 2.6)
end

-- One storey of the bell tower: columns in front of a dark opening, an arch in the middle.
local function colonnade(pen: Pen, left: number, bottom: number, width: number, height: number, column: number)
	pen:box("light", left + 2, bottom, width - 4, height)
	for _, side in { 0, 1 } do
		for pair = 0, 1 do
			local x = if side == 0 then left + pair * column * 1.9 else left + width - column - pair * column * 1.9
			pen:box(if side == 1 and pair == 0 then "shade" else "body", x, bottom, column, height)
		end
	end
	local inner = width - column * 7.4
	pen:box("body", left + (width - inner) / 2, bottom, inner, height)
	pen:arch("light", left + width / 2 - inner * 0.27, bottom, inner * 0.54, height * 0.82)
end

-- The Dormition Cathedral: a bell tower that turns from square to round on its way up, and the white
-- church behind it.
function Landmarks.dormition(pen: Pen)
	-- The church.
	wall(pen, 100, 0, 200, 60, 21, nil)
	for window = 0, 11 do
		pen:arch("light", 118 + window * 15, 35, 6.6, 15)
		pen:box("light", 118 + window * 15, 10, 6.6, 13)
	end
	pen:box("shade", 98, 28, 204, 1.8)
	pen:box("shade", 97, 60, 206, 3.6)
	for _, middle in { 150, 290 } do
		wall(pen, middle - 11, 63, 22, 26, 6, nil)
		pen:arch("light", middle - 6, 66, 6, 17)
		pen:helmet("shade", middle, 89, 12, 9)
		pen:box("body", middle - 4, 97, 8, 6)
		pen:onion("accent", middle, 103, 6, 14)
		pen:cross("accent", middle, 116, 13)
	end
	wall(pen, 184, 63, 70, 44, 18, nil)
	for window = 0, 3 do
		pen:arch("light", 190 + window * 16, 68, 9, 30)
	end
	pen:box("shade", 181, 107, 76, 3.6)
	pen:helmet("shade", 219, 110, 36, 34)
	wall(pen, 208, 142, 22, 17, 6, nil)
	pen:arch("light", 212, 144, 6, 12)
	pen:onion("accent", 219, 159, 11, 26)
	pen:cross("accent", 219, 184, 18)

	-- The bell tower.
	wall(pen, 0, 0, 116, 88, 24, nil)
	pen:arch("light", 46, 40, 20, 34)
	pen:box("light", 34, 40, 7, 20)
	pen:box("light", 71, 40, 7, 20)
	pen:arch("light", 47, 0, 18, 28)
	pen:box("shade", 0, 33, 92, 1.8)
	pediment(pen, -5, 88, 126, 25)
	pen:box("body", 12, 96, 92, 14)
	pen:box("shade", 88, 96, 16, 14)
	colonnade(pen, 14, 110, 88, 52, 7)
	pen:box("body", 9, 162, 98, 6)
	pediment(pen, 7, 168, 102, 21)
	pen:box("body", 28, 178, 60, 11)
	pen:box("shade", 78, 178, 10, 11)
	colonnade(pen, 30, 189, 56, 38, 5)
	pen:box("body", 26, 227, 64, 4)
	pediment(pen, 25, 231, 66, 14)
	-- From here on it is round.
	wall(pen, 36, 241, 44, 32, 10, nil)
	for window = 0, 2 do
		pen:arch("light", 39 + window * 11, 243, 6.6, 24)
	end
	pen:box("shade", 33, 273, 50, 3.4)
	wall(pen, 39, 276, 38, 19, 9, nil)
	pen:disc("light", 58, 286, 5)
	pen:box("shade", 36, 295, 44, 3.4)
	pen:helmet("accent", 58, 298, 21, 31)
	pen:box("accent", 54.5, 324, 7, 12)
	pen:onion("accent", 58, 334, 5.4, 13)
	pen:cross("accent", 58, 345, 22)
end

-- The Mirror Stream: arches standing on arches, a little dark cap and a needle.
function Landmarks.mirror(pen: Pen)
	for _, side in { -78, 126 } do
		pen:box("body", side, 0, 72, 20)
		for post = 0, 7 do
			pen:box("shade", side + 5 + post * 8.6, 4, 2.6, 11)
		end
	end
	for _, middle in { 32, 94 } do
		pen:gateway("body", middle, 0, 62, 116, 36, 96)
		pen:box("shade", middle + 27, 0, 4, 84)
	end
	pen:box("shade", 0, 70, 13, 3)
	pen:box("shade", 50, 70, 26, 3)
	pen:box("shade", 112, 70, 13, 3)
	pen:gateway("body", 63, 98, 78, 56, 44, 40)
	pen:gateway("body", 63, 146, 48, 32, 25, 21)
	pen:box("shade", 45, 172, 36, 3)
	pen:helmet("shade", 63, 175, 17, 13)
	pen:onion("shade", 63, 187, 5, 11)
	pen:line("shade", 63, 194, 63, 232, 2.4)
	-- The basin in front.
	pen:box("shade", -84, 0, 288, 5)
end

-- The TV tower as it stood until 2024: splayed legs, a lattice around a red core, then a thin mast that
-- makes up almost half of its height.
function Landmarks.tower(pen: Pen)
	for side = -1, 1, 2 do
		pen:poly("shade", { side * 35, 0, side * 26, 0, side * 9, 54, side * 14, 54 })
		pen:line("shade", side * 11, 0, side * 11, 198, 2.2)
	end
	pen:box("accent", -3.4, 0, 6.8, 198)
	for level = 0, 13 do
		local h = level * 14
		pen:line("shade", -11, h, 11, h + 14, 1.5)
		pen:line("shade", 11, h, -11, h + 14, 1.5)
	end
	for _, deck in { { 50, 19, 5 }, { 86, 17, 8 }, { 142, 14.5, 4 }, { 156, 14.5, 4 }, { 194, 13.5, 4 } } do
		pen:box("shade", -deck[2], deck[1], deck[2] * 2, deck[3])
	end
	pen:line("shade", 0, 198, 0, 366, 2.4)
	for band = 0, 4 do
		pen:box("accent", -3.4 + band * 0.4, 200 + band * 30, 6.8 - band * 0.8, 15)
	end
	for _, ring in { { 246, 6 }, { 290, 6.5 }, { 316, 4.5 } } do
		pen:box("shade", -ring[2], ring[1], ring[2] * 2, 2.6)
	end
end

return Landmarks
