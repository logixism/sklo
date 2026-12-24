--!strict
--!native
--!optimize 2

-- A dolphin made of cut glass. The body is a smooth blend of tapered capsules. Its bevel is ground into
-- flat facets, and every facet shows the printed world behind it, shifted its own way.
local Look = require("./Look")

local STRIDE = 24
local BLEND = 0.2
local CELL = 10
local FACET = math.pi / 4
-- Part of the way to the middle that the bevel takes up.
local BEVEL = 0.5

return function(context: any)
	local uniforms = context.uniforms
	local width: number = context.width
	local size: number = uniforms.size
	local unit = size / width
	local originX: number, originY: number = uniforms.originX, uniforms.originY
	local cameraX: number = uniforms.cameraX
	local surface: number, slope: number = uniforms.surface, uniforms.slope
	local body: buffer, parts: number = uniforms.body, uniforms.parts
	local scene = Look.scene(uniforms, context.images)
	local fromA, axis, spine = table.create(parts, vector.zero), table.create(parts, vector.zero), table.create(parts, vector.zero)
	local radius, taper = table.create(parts, 0), table.create(parts, 0)
	for i = 1, parts do
		local at = (i - 1) * STRIDE
		local a = vector.create(buffer.readf32(body, at), buffer.readf32(body, at + 4), 0)
		local b = vector.create(buffer.readf32(body, at + 12), buffer.readf32(body, at + 16), 0)
		local along = b - a
		fromA[i], spine[i] = a, along
		axis[i] = along / math.max(vector.dot(along, along), 0.001)
		radius[i] = buffer.readf32(body, at + 8)
		taper[i] = buffer.readf32(body, at + 20) - radius[i]
	end

	-- Lower bounds for one cell, reused between cells.
	local gaps = table.create(parts, 0)

	-- The world behind a point, in the coordinates of the dolphin's box.
	local function behind(side: Look.Print, x: number, y: number): vector
		local wx, wy = originX + x, originY + y
		local depth = wy - surface - (x - size / 2) * slope
		return if depth > 0 then Look.water(side, depth) else Look.air(scene, side, wx - cameraX, -wy)
	end

	-- One entry per facet: how far it shifts the view, and how much light it catches.
	local heading: number = uniforms.angle
	local shiftX, shiftY, tone = table.create(8, 0), table.create(8, 0), table.create(8, 0)
	for i = 1, 8 do
		local angle = heading + (i - 1) * FACET
		shiftX[i], shiftY[i] = -math.cos(angle) * 58, -math.sin(angle) * 58
		-- Light falls from the upper left.
		tone[i] = math.round((-math.cos(angle) * 0.45 - math.sin(angle) * 0.9) * 4) / 4
	end
	local rim: number = uniforms.rim
	local eye = vector.create(uniforms.eyeX, uniforms.eyeY, 0)

	local cells = math.ceil(size / CELL)
	local lists: { { number } } = {}
	local listRow = -1
	local writeu8 = buffer.writeu8

	return {
		row = function(y: number, out: buffer, at: number)
			buffer.fill(out, at, 0, width * 4)
			local py = (y + 0.5) * unit
			-- Finds the parts that matter for each cell of this row once.
			local cellRow = py // CELL
			if cellRow ~= listRow then
				listRow = cellRow
				for column = 0, cells - 1 do
					local center = vector.create((column + 0.5) * CELL, (cellRow + 0.5) * CELL, 0)
					local closest = math.huge
					for i = 1, parts do
						local offset = center - fromA[i]
						local h = vector.dot(offset, axis[i])
						h = if h < 0 then 0 elseif h > 1 then 1 else h
						local gap = vector.magnitude(offset - spine[i] * h) - radius[i] - taper[i] * h
						gaps[i] = gap
						if gap < closest then
							closest = gap
						end
					end
					local near: { number } = {}
					if closest < CELL * 0.75 + 7 then
						for i = 1, parts do
							if gaps[i] < closest + CELL * 1.5 + 12 then
								table.insert(near, i)
							end
						end
					end
					lists[column + 1] = near
				end
			end

			for x = 0, width - 1 do
				local px = (x + 0.5) * unit
				local near = lists[px // CELL + 1]
				if #near > 0 then
					local point = vector.create(px, py, 0)
					local total, thickness, lean = 0, 0, vector.zero
					for _, i in near do
						local offset = point - fromA[i]
						local h = vector.dot(offset, axis[i])
						h = if h < 0 then 0 elseif h > 1 then 1 else h
						local away = offset - spine[i] * h
						local length = vector.magnitude(away)
						local r = radius[i] + taper[i] * h
						local weight = math.exp((r - length) * BLEND)
						total += weight
						thickness += r * weight
						if length > 0.01 then
							lean += away * (weight / length)
						end
					end
					-- Inside is positive.
					local inside = math.log(total) / BLEND
					if inside > -unit then
						local side = if originX + px - cameraX < scene.split then scene.left else scene.right
						local wet = originY + py - surface - (px - size / 2) * slope > 0
						local outline = if wet then side.crest else side.text
						local color = outline
						local ring = (inside - rim) / unit + 0.5
						if ring > 0 then
							local face: vector
							if inside * total < thickness * BEVEL then
								local facet = math.round((math.atan2(lean.y, lean.x) - heading) / FACET) % 8 + 1
								face = behind(side, px + shiftX[facet], py + shiftY[facet])
								local light = tone[facet]
								face += ((if light > 0 then side.crest else side.shade) - face) * (math.abs(light) * 0.45)
							else
								face = behind(side, px + 20, py + 26)
								face += (side.crest - face) * 0.14
							end
							local toEye = vector.magnitude(point - eye)
							if toEye < 5.4 then
								face = if toEye < 3.4 then side.shade else side.crest
							end
							color = if ring < 1 then outline + (face - outline) * ring else face
						end
						local o = at + x * 4
						writeu8(out, o, color.x)
						writeu8(out, o + 1, color.y)
						writeu8(out, o + 2, color.z)
						writeu8(out, o + 3, math.clamp(inside / unit + 0.5, 0, 1) * 255)
					end
				end
			end
		end,
	}
end
