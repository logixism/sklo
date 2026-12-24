--!strict
--!native
--!optimize 2

-- The river, printed in flat inks. The city and the sun are mirrored row by row and sway with the
-- water. Pointed ripples of open water cut into the picture and grow with depth until nothing of it is
-- left. Whole stretches of one ink are copied at once, which is why this runs at full resolution.
local Look = require("./Look")

local PACK = vector.create(1, 256, 65536)
local OPAQUE = 255 * 16777216
local DENSITY = Look.DENSITY
local MIDDLE, DEEP = Look.MIDDLE, Look.DEEP
-- Depth where the mirrored city and the sun's path end.
local MIRROR, PATH = 330, 390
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

-- Every row of the city as runs of one ink: first texel, end, plate. Worked out when a row is first
-- needed and kept, because the city never changes.
local runs: { [number]: { number } } = {}
local runsOf: buffer? = nil

local function cityRuns(scene: Look.Scene, row: number, channel: number): { number }
	local pixels, width = scene.pixels, scene.width
	if pixels ~= runsOf then
		table.clear(runs)
		runsOf = pixels
	end
	local key = row * 4 + channel
	local list = runs[key]
	if not list then
		list = {}
		local start, plate = 0, 0
		for x = 0, width do
			local code = if x < width then readu8(pixels, (row * width + x) * 4 + channel) else 0
			if code ~= plate then
				if plate > 0 then
					table.insert(list, start)
					table.insert(list, x)
					table.insert(list, plate)
				end
				start, plate = x, code
			end
		end
		runs[key] = list
	end
	return list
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
	-- Channel of the city picture to mirror: with windows only when they are lit.
	channel: number,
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
	result.crest = pack(print.crest)
	result.channel = if print.plates[4] == print.plates[2] then 2 else 0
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
	local cityWidth, cityHeight = scene.width, scene.height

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
	-- Only used to skip rows the surface cannot reach.
	local highest: number, lowest: number = uniforms.highest, uniforms.lowest

	-- The current row before anything is mirrored in it.
	local open = buffer.create(width * 4)

	return {
		row = function(y: number, out: buffer, at: number)
			local wy = cameraY + (y + 0.5) * unit
			if wy < highest - unit then
				buffer.fill(out, at, 0, width * 4)
				return
			end
			-- Measured from still water, not from the waves, or a splash would shift the whole reflection.
			local depth = math.max(wy, 0)

			-- Ripples lie in bands that get taller with depth.
			local band = depth ^ 0.8 * 0.21
			local mirrored = depth < MIRROR
			local slide = math.sin(band * 1.7 + time * 1.4) * (1 + depth * 0.014) + math.sin(band * 0.63 - time * 0.8) * (1 + depth * 0.03)
			local up = depth * 1.15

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
			end

			if depth < PATH then
				copy(open, 0, out, at, width * 4)
			end
			for half = 1, 2 do
				local inks = if half == 1 then left else right
				local from, to = if half == 1 then 0 else split, if half == 1 then split else width
				if from >= to then
					continue
				end

				local print = inks.print
				local away = up - print.discHeight
				if mirrored and away * away < print.discArea then
					local chord = math.sqrt(print.discArea - away * away)
					local x0 = math.clamp(((print.discX - chord + slide) / unit + 0.5) // 1, from, to)
					local x1 = math.clamp(((print.discX + chord + slide) / unit + 0.5) // 1, from, to)
					copy(out, at + x0 * 4, inks.disc, 0, (x1 - x0) * 4)
				end

				if mirrored then
					local row = cityHeight - 1 - math.min((up * DENSITY) // 1, cityHeight - 1)
					local step = unit * DENSITY
					-- The outskirts first, then the city over them.
					for pass = 1, 2 do
						local list = cityRuns(scene, row, if pass == 1 then 1 else inks.channel)
						local scroll = ((if pass == 1 then scene.farX else scene.cityX) - slide * DENSITY) % cityWidth
						for tile = 0, (scroll + to * step) // cityWidth do
							local shift = tile * cityWidth - scroll
							for i = 1, #list, 3 do
								local x0 = ((list[i] + shift) / step + 0.5) // 1
								if x0 >= to then
									break
								end
								local x1 = math.min(((list[i + 1] + shift) / step + 0.5) // 1, to)
								x0 = math.max(x0, from)
								if x1 > x0 then
									copy(out, at + x0 * 4, if pass == 1 then inks.far else inks.plates[list[i + 2]], 0, (x1 - x0) * 4)
								end
							end
						end
					end
				end
			end

			if mirrored then
				local grown = depth / MIRROR
				local thick = math.min(0.34 + grown * 0.66, 1)
				-- Two sets, half a band apart, so together they can close over the picture.
				for set = 0, 1 do
					local shifted = band + set * 0.5
					local index = shifted // 1
					local v = ((shifted - index) * 2 - 1) / thick
					if v * v >= 1 then
						continue
					end
					local cell = 210 + index * 6
					local reach = cell * (0.12 + 1.15 * grown ^ 3) * math.sqrt(1 - v * v)
					local origin = cameraX - index * 131.8 - set * 77 - math.sin(index * 2.4 + set) * time * 9
					for n = origin // cell - 1, (origin + viewWidth) // cell + 1 do
						local varied = (n * 0.618 + index * 0.37) % 1
						local middle = (n + 0.2 + varied * 0.6) * cell - origin
						local span = reach * (0.55 + varied * 0.75)
						local x0 = math.clamp(((middle - span) / unit + 0.5) // 1, 0, width)
						local x1 = math.clamp(((middle + span) / unit + 0.5) // 1, 0, width)
						if x1 > x0 then
							copy(out, at + x0 * 4, open, x0 * 4, (x1 - x0) * 4)
						end
					end
				end
			end

			if depth < PATH then
				-- Glints under the sun or moon, pointed at both ends.
				local index = band // 1
				local v = (band - index) * 2 - 1
				for half = 1, 2 do
					local inks = if half == 1 then left else right
					local from, to = if half == 1 then 0 else split, if half == 1 then split else width
					local print = inks.print
					local flicker = math.clamp(math.noise(index * 0.73, time * 0.8, 5) + 0.6, 0.2, 1)
					-- They get thinner as well as shorter on the way down.
					local span = math.sqrt(print.discArea) * 0.66 * flicker * (1 - depth / PATH) * (1 - v * v * (1.8 + 4 * depth / PATH))
					local middle = print.discX + slide + math.sin(index * 2.1) * 9
					local x0 = math.clamp(((middle - span) / unit + 0.5) // 1, from, to)
					local x1 = math.clamp(((middle + span) / unit + 0.5) // 1, from, to)
					if x1 > x0 then
						copy(out, at + x0 * 4, inks.disc, 0, (x1 - x0) * 4)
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
