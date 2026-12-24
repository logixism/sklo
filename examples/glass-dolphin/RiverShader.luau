--!strict
--!native
--!optimize 2

-- The river, printed in flat inks. The city is mirrored in horizontal bars that slide against each
-- other and thin out with depth. Whole stretches of one ink are copied at once, which is why this
-- runs at full resolution.
local Look = require("./Look")

local PACK = vector.create(1, 256, 65536)
local OPAQUE = 255 * 16777216
local DENSITY = Look.DENSITY
local MIDDLE, DEEP = Look.MIDDLE, Look.DEEP
-- Depth where the mirrored city and the sun's path end.
local MIRROR, PATH = 290, 360
local SHAFTS = 5
local SHAFT_PERIOD = 2300

local copy, readu8, writeu32 = buffer.copy, buffer.readu8, buffer.writeu32

local function pack(ink: vector): number
	return vector.dot(vector.floor(ink), PACK) + OPAQUE
end

-- A full row of one ink, kept for reuse.
local rows: { [number]: buffer } = {}
local rowsWidth = 0

local function rowOf(ink: vector, width: number): buffer
	if width ~= rowsWidth then
		table.clear(rows)
		rowsWidth = width
	end
	local value = pack(ink)
	local row = rows[value]
	if not row then
		row = buffer.create(width * 4)
		for x = 0, width - 1 do
			writeu32(row, x * 4, value)
		end
		rows[value] = row
	end
	return row
end

local function mix(a: vector, b: vector, t: number): vector
	return a + (b - a) * t
end

type Side = {
	print: Look.Print,
	-- Rows of ink by depth: shallow, middle, deep; plain and inside a light shaft.
	water: { buffer },
	shaft: { buffer },
	waterInk: { vector },
	shaftInk: { vector },
	disc: buffer,
	far: buffer,
	plates: { buffer },
	crest: number,
	crestInk: vector,
}

local function side(print: Look.Print, width: number): Side
	local water = { print.shallow, print.middle, print.deep }
	local shaft = { mix(print.shallow, print.crest, 0.16), mix(print.middle, print.shallow, 0.42), mix(print.deep, print.middle, 0.5) }
	local result: any = { print = print, water = {}, shaft = {}, waterInk = water, shaftInk = shaft, plates = {} }
	for i = 1, 3 do
		result.water[i], result.shaft[i] = rowOf(water[i], width), rowOf(shaft[i], width)
	end
	for i, ink in print.plates do
		result.plates[i] = rowOf(mix(ink, print.shallow, 0.24), width)
	end
	result.disc = rowOf(mix(print.disc, print.shallow, 0.12), width)
	result.far = rowOf(mix(print.far, print.shallow, 0.4), width)
	result.crest, result.crestInk = pack(print.crest), print.crest
	return result
end

return function(context: any)
	local uniforms = context.uniforms
	local width: number = context.width
	local time: number = uniforms.time
	local cameraX: number, cameraY: number, viewWidth: number = uniforms.cameraX, uniforms.cameraY, uniforms.viewWidth
	local unit = viewWidth / width
	local scene = Look.scene(uniforms, context.images)
	local left, right = side(scene.left, width), side(scene.right, width)
	local split = math.clamp((scene.split / unit + 0.5) // 1, 0, width)
	local city, cityWidth, cityHeight = scene.pixels, scene.width, scene.height

	-- Height of the surface and thickness of its edge, per column.
	local surface, edge = table.create(width, 0), table.create(width, 0)
	local heights: buffer, columns: number = uniforms.surface, uniforms.columns
	for x = 0, width - 1 do
		local at = (x + 0.5) * (columns - 1) / width
		local from = at // 1
		local h = buffer.readf32(heights, from * 8)
		surface[x + 1] = h + (buffer.readf32(heights, from * 8 + 8) - h) * (at - from)
		edge[x + 1] = 3.8 + buffer.readf32(heights, from * 8 + 4) * 22
	end
	local highest: number, lowest: number = uniforms.highest, uniforms.lowest
	local calm = (highest + lowest) / 2

	return {
		row = function(y: number, out: buffer, at: number)
			local wy = cameraY + (y + 0.5) * unit
			if wy < highest - unit then
				buffer.fill(out, at, 0, width * 4)
				return
			end
			local depth = math.max(wy - calm, 0)

			-- Which bar of the mirrored picture this row belongs to.
			local bar = depth ^ 0.8 * 0.2
			local index = bar // 1
			local inBar = bar - index
			local center = ((index + 0.5) / 0.2) ^ 1.25
			local gap = math.min(0.1 + 0.8 * (depth / MIRROR) ^ 1.3, 1)
			local mirrored = depth < MIRROR and inBar > gap * 0.5 and inBar < 1 - gap * 0.5
			local slide = math.sin(index * 1.9 + time * 1.4) * (2 + center * 0.055) + math.sin(index * 0.7 - time * 0.8) * (1 + center * 0.04)
			local up = center * 1.15

			for half = 1, 2 do
				local inks = if half == 1 then left else right
				local from, to = if half == 1 then 0 else split, if half == 1 then split else width
				if from >= to then
					continue
				end

				-- Fills a stretch with water, or with the lighter ink of a shaft.
				local function water(x0: number, x1: number, lit: boolean)
					local set = if lit then inks.shaft else inks.water
					local near = if depth < (MIDDLE + DEEP) / 2 then MIDDLE else DEEP
					local above = if near == MIDDLE then 1 else 2
					if math.abs(depth - near) > 15 then
						copy(out, at + x0 * 4, set[if depth < near then above else above + 1], 0, (x1 - x0) * 4)
						return
					end
					-- The inks meet in a slow wave.
					for x = x0, x1 - 1, 5 do
						local wx = cameraX + x * unit
						local line = near + math.sin(wx * 0.011 + time * 0.5) * 9 + math.sin(wx * 0.027 - time * 0.3) * 4
						copy(out, at + x * 4, set[if depth < line then above else above + 1], 0, math.min(5, x1 - x) * 4)
					end
				end

				water(from, to, false)
				for i = 0, SHAFTS - 1 do
					local start = ((i * 460 + i * i * 37 + time * 11 - wy * 0.62 - cameraX) % SHAFT_PERIOD - 420) / unit
					local span = (34 + i * 47 % 62) * (0.55 + depth / 560) / unit
					local x0, x1 = math.max((start + 1) // 1, from), math.min((start + span) // 1, to)
					if x1 > x0 then
						water(x0, x1, true)
						-- Softens the slanted edges by one pixel.
						local level = if depth < MIDDLE then 1 elseif depth < DEEP then 2 else 3
						if start // 1 >= from then
							writeu32(out, at + start // 1 * 4, pack(mix(inks.waterInk[level], inks.shaftInk[level], 1 - start % 1)))
						end
						if x1 < to then
							writeu32(out, at + x1 * 4, pack(mix(inks.waterInk[level], inks.shaftInk[level], (start + span) % 1)))
						end
					end
				end

				local slit = math.min(gap, 0.84) * 0.5
				if depth < PATH and inBar > slit and inBar < 1 - slit then
					-- A low disc is mirrored in slices. A high one only leaves a flickering path.
					local print = inks.print
					local away = up - print.discHeight
					local chord = if print.discHeight < 260 then math.sqrt(math.max(print.discArea - away * away, 0)) else 0
					local flicker = math.noise(index * 0.73, time * 0.9 // 0.12 * 0.12, 5) + 0.5
					local path = math.sqrt(print.discArea) * 0.62 * math.clamp(flicker, 0.12, 1) * (1 - depth / PATH)
					local reach = math.max(chord, path)
					local x0 = math.clamp(((print.discX - reach + slide) / unit) // 1, from, to)
					local x1 = math.clamp(((print.discX + reach + slide) / unit) // 1, from, to)
					if x1 > x0 then
						copy(out, at + x0 * 4, inks.disc, 0, (x1 - x0) * 4)
					end
				end

				if mirrored then
					local source = (cityHeight - 1 - math.min((up * DENSITY) // 1, cityHeight - 1)) * cityWidth
					local step = unit * DENSITY
					-- The outskirts first, then the city over them.
					for pass = 1, 2 do
						local scroll = (if pass == 1 then scene.farX else scene.cityX) + slide * DENSITY
						local channel = if pass == 1 then 1 else 0
						local run, plate = from, 0
						for x = from, to, 2 do
							local code = if x >= to - 1 then -1 else readu8(city, (source + (scroll + x * step) // 1 % cityWidth) * 4 + channel)
							if code ~= plate then
								if plate > 0 then
									copy(out, at + run * 4, if pass == 1 then inks.far else inks.plates[plate], 0, (math.min(x, to) - run) * 4)
								end
								run, plate = x, code
							end
						end
						if plate > 0 then
							copy(out, at + run * 4, if pass == 1 then inks.far else inks.plates[plate], 0, (to - run) * 4)
						end
					end
				end
			end

			if wy < lowest + 27 then
				for x = 0, width - 1 do
					local d = wy - surface[x + 1]
					if d < edge[x + 1] then
						local cover = d / unit + 0.5
						if cover <= 0 then
							writeu32(out, at + x * 4, 0)
						else
							local inks = if x < split then left else right
							writeu32(out, at + x * 4, inks.crest - (if cover < 1 then (255 - cover * 255 // 1) * 16777216 else 0))
						end
					end
				end
			end
		end,
	}
end
