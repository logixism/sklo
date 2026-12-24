--!strict

-- Draws everything outside the glass, plus the wall, frame and sill around it.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))
local Themes = require("./Themes")

type Canvas = Sklo.Canvas
type Theme = Themes.Theme

export type Layout = {
	width: number,
	height: number,
	-- Artwork scale: 1 on a 900 pixel tall screen.
	unit: number,
	-- Glass area.
	x: number,
	y: number,
	paneWidth: number,
	paneHeight: number,
}

local Scenery = {}

local rgb = Color3.fromRGB
local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new()
local HORIZON = 0.76

function Scenery.layout(width: number, height: number): Layout
	local unit = math.clamp(height / 900, 0.45, 1.6)
	local side, top, sill = 34 * unit, 30 * unit, 118 * unit
	return {
		width = width,
		height = height,
		unit = unit,
		x = math.round(side),
		y = math.round(top),
		paneWidth = math.round(width - side * 2),
		paneHeight = math.round(height - top - sill),
	}
end

local function gradient(x0: number, y0: number, x1: number, y1: number, colors: { Color3 }): Sklo.Gradient
	local stops: { Sklo.GradientStop } = {}
	for i, color in colors do
		stops[i] = { offset = (i - 1) / (#colors - 1), color = color }
	end
	return Sklo.Gradient.linear(x0, y0, x1, y1, stops)
end

local function glow(canvas: Canvas, x: number, y: number, radius: number, color: Color3, alpha: number)
	canvas:save()
	canvas:translate(x, y)
	canvas:drawCircle(0, 0, radius, {
		shader = Sklo.Gradient.radial(0, 0, radius, {
			{ offset = 0, color = color, alpha = alpha },
			{ offset = 0.25, color = color, alpha = alpha * 0.45 },
			{ offset = 0.6, color = color, alpha = alpha * 0.1 },
			{ offset = 1, color = color, alpha = 0 },
		}),
	})
	canvas:restore()
end

local function drawSky(canvas: Canvas, w: number, h: number, theme: Theme, random: Random)
	canvas:drawRect(0, 0, w, h, { shader = gradient(0, 0, 0, h * HORIZON, theme.sky) })
	for _ = 1, theme.stars do
		local x, y = random:NextNumber() * w, random:NextNumber() ^ 1.6 * h * 0.55
		canvas:drawCircle(x, y, random:NextNumber(0.5, 1.5), { color = WHITE, alpha = random:NextNumber(0.25, 0.95) })
	end
	local light = theme.light
	local radius = light.radius * h
	glow(canvas, light.x * w, light.y * h, radius * 7, light.glow, 0.75)
	canvas:drawCircle(light.x * w, light.y * h, radius, { color = light.color })
	if theme.stars > 0 then
		-- Moon craters.
		for _, crater in { { -0.35, -0.2, 0.22 }, { 0.25, 0.3, 0.3 }, { 0.35, -0.4, 0.14 }, { -0.2, 0.5, 0.12 } } do
			canvas:drawCircle(light.x * w + crater[1] * radius, light.y * h + crater[2] * radius, crater[3] * radius, {
				color = rgb(214, 204, 190),
				alpha = 0.5,
			})
		end
	end
	for _ = 1, 7 do
		local x, y = random:NextNumber(-0.1, 1.1) * w, random:NextNumber(0.08, 0.5) * h
		local size = random:NextNumber(0.05, 0.12) * w
		for _ = 1, 4 do
			canvas:drawOval(
				x + random:NextNumber(-1, 1) * size,
				y + random:NextNumber(-0.12, 0.12) * size,
				size * random:NextNumber(0.5, 1),
				size * random:NextNumber(0.06, 0.13),
				{ color = theme.clouds, alpha = theme.cloudAlpha * 0.5, blur = size * 0.07 }
			)
		end
	end
end

local function drawBuilding(canvas: Canvas, x: number, base: number, width: number, height: number, depth: number, unit: number, theme: Theme, random: Random)
	local color = theme.buildings[depth]
	local top = base - height
	canvas:drawRect(x, top, width, height, { shader = gradient(0, top, 0, base, { color, color:Lerp(theme.sky[#theme.sky], 0.28 / depth) }) })
	-- A lit edge gives the blocks some volume.
	canvas:drawRect(x, top, math.max(1, unit * 1.5), height, { color = WHITE, alpha = 0.06 })

	local style = random:NextInteger(1, 4)
	if style == 1 then
		canvas:drawRect(x + width * 0.25, top - 10 * unit, width * 0.5, 10 * unit, { color = color })
	elseif style == 2 then
		canvas:drawRect(x + width * 0.48, top - 26 * unit, math.max(1, 1.6 * unit), 26 * unit, { color = color })
		glow(canvas, x + width * 0.48, top - 26 * unit, 7 * unit, rgb(255, 70, 70), theme.lampAlpha)
	elseif style == 3 then
		canvas:drawPath(
			Sklo.Path.new():addPolygon({ x, top, x + width / 2, top - width * 0.28, x + width, top }),
			{ color = color }
		)
	end
	if theme.snow and style ~= 3 then
		canvas:drawRoundRect(x - unit, top - 3 * unit, width + 2 * unit, 5 * unit, 2.5 * unit, { color = WHITE })
	end

	local cell = (6 + depth * 2.2) * unit
	local columns, rows = math.floor((width - cell) / (cell * 1.7)), math.floor((height - cell * 1.5) / (cell * 2))
	local left = x + (width - (columns * 1.7 - 0.7) * cell) / 2
	for row = 0, rows - 1 do
		for column = 0, columns - 1 do
			local lit = random:NextNumber() < theme.lit
			local wx, wy = left + column * cell * 1.7, top + cell + row * cell * 2
			if lit then
				canvas:drawRect(wx, wy, cell, cell * 1.25, {
					color = theme.windows[random:NextInteger(1, #theme.windows)],
					alpha = random:NextNumber(0.55, 1),
				})
			else
				canvas:drawRect(wx, wy, cell, cell * 1.25, { color = BLACK, alpha = 0.16 })
			end
		end
	end
end

local function drawDome(canvas: Canvas, x: number, base: number, size: number, theme: Theme)
	local path = Sklo.Path.new()
		:moveTo(x - size * 0.34, base)
		:cubicTo(x - size * 0.78, base - size * 0.42, x - size * 0.42, base - size * 0.82, x, base - size * 1.3)
		:cubicTo(x + size * 0.42, base - size * 0.82, x + size * 0.78, base - size * 0.42, x + size * 0.34, base)
		:close()
	canvas:drawPath(path, {
		shader = Sklo.Gradient.linear(x - size * 0.6, 0, x + size * 0.6, 0, {
			{ offset = 0, color = theme.domes[2] },
			{ offset = 0.32, color = theme.domes[1]:Lerp(WHITE, 0.4) },
			{ offset = 0.55, color = theme.domes[1] },
			{ offset = 1, color = theme.domes[2]:Lerp(BLACK, 0.25) },
		}),
	})
	local gold: Sklo.Paint = { color = theme.domes[1], strokeWidth = math.max(1, size * 0.05) }
	canvas:drawLine(x, base - size * 1.25, x, base - size * 1.75, gold)
	canvas:drawLine(x - size * 0.13, base - size * 1.58, x + size * 0.13, base - size * 1.58, gold)
end

local function drawChurch(canvas: Canvas, x: number, base: number, size: number, theme: Theme)
	local wall, shade = theme.churchWall, theme.churchWall:Lerp(theme.buildings[3], 0.45)
	local function tower(cx: number, width: number, height: number, dome: number)
		canvas:drawRect(cx - width / 2, base - height, width, height, { shader = gradient(cx - width / 2, 0, cx + width / 2, 0, { wall, shade }) })
		canvas:drawRect(cx - width * 0.58, base - height, width * 1.16, size * 0.05, { color = wall:Lerp(WHITE, 0.25) })
		canvas:drawRoundRect(cx - width * 0.16, base - height + size * 0.16, width * 0.32, size * 0.34, width * 0.16, { color = theme.windows[1], alpha = 0.9 })
		drawDome(canvas, cx, base - height, dome, theme)
	end
	tower(x - size * 0.82, size * 0.4, size * 0.95, size * 0.34)
	tower(x + size * 0.82, size * 0.4, size * 0.95, size * 0.34)
	canvas:drawRect(x - size * 0.95, base - size * 0.7, size * 1.9, size * 0.7, { shader = gradient(x - size, 0, x + size, 0, { wall, shade }) })
	for i = -3, 3 do
		canvas:drawRoundRect(x + i * size * 0.25 - size * 0.05, base - size * 0.5, size * 0.1, size * 0.3, size * 0.05, { color = theme.windows[1], alpha = 0.85 })
	end
	tower(x - size * 0.42, size * 0.36, size * 1.25, size * 0.36)
	tower(x + size * 0.42, size * 0.36, size * 1.25, size * 0.36)
	tower(x, size * 0.56, size * 1.5, size * 0.56)
end

local function drawCity(canvas: Canvas, w: number, h: number, unit: number, theme: Theme, random: Random)
	local base = h * HORIZON
	for depth = 1, 3 do
		local x = -30 * unit
		local churchAt = if depth == 2 then w * 0.32 else math.huge
		while x < w do
			local width = random:NextNumber(42, 96) * unit * (0.7 + depth * 0.18)
			local height = random:NextNumber(0.4, 1) * ({ 0.44, 0.34, 0.2 })[depth] * h
			if math.abs(x + width / 2 - churchAt) > 170 * unit then
				drawBuilding(canvas, x, base, width, height, depth, unit, theme, random)
			end
			x += width + random:NextNumber(-4, 16) * unit
		end
		if depth == 2 then
			drawChurch(canvas, w * 0.32, base, 112 * unit, theme)
		end
		-- Haze settles between the rows.
		canvas:drawRect(0, base - 160 * unit, w, 160 * unit, {
			shader = Sklo.Gradient.linear(0, base - 160 * unit, 0, base, {
				{ offset = 0, color = theme.sky[#theme.sky], alpha = 0 },
				{ offset = 1, color = theme.sky[#theme.sky], alpha = 0.3 / depth },
			}),
		})
	end
	-- Embankment.
	canvas:drawRect(0, base - 7 * unit, w, 9 * unit, { color = theme.buildings[3]:Lerp(BLACK, 0.3) })
	if theme.snow then
		canvas:drawRect(0, base - 9 * unit, w, 3 * unit, { color = WHITE })
	end
end

local function drawLamps(canvas: Canvas, w: number, h: number, unit: number, theme: Theme, below: boolean)
	local base = h * HORIZON
	local count = math.floor(w / (120 * unit))
	for i = 0, count do
		local x = (i + 0.5) * w / (count + 1)
		if below then
			canvas:drawRoundRect(x - 3 * unit, base + 8 * unit, 6 * unit, h * 0.16, 3 * unit, {
				color = theme.lamps,
				alpha = theme.lampAlpha * 0.4,
				blur = 4 * unit,
			})
		else
			canvas:drawRect(x - unit, base - 34 * unit, 2 * unit, 30 * unit, { color = theme.buildings[3]:Lerp(BLACK, 0.4) })
			glow(canvas, x, base - 35 * unit, 34 * unit, theme.lamps, theme.lampAlpha)
			canvas:drawCircle(x, base - 35 * unit, 3 * unit, { color = theme.lamps:Lerp(WHITE, 0.6) })
		end
	end
end

-- Mirrors the finished skyline into the river, one rippled slice at a time.
local function drawRiver(scene: Sklo.Bitmap, w: number, h: number, unit: number, theme: Theme, random: Random)
	local base = h * HORIZON
	local depth = h - base
	local scale = scene.scale
	local sourceTop = math.max(0, math.floor((base - depth * 1.15) * scale))
	local sourceHeight = math.floor(base * scale) - sourceTop
	local reflection = scene:frame(0, sourceTop, scene.width, sourceHeight)
	scene:draw(function(canvas)
		canvas:drawRect(0, base, w, depth, { color = theme.water[2] })
		local slice = math.max(2, 3 * unit)
		for i = 0, math.ceil(depth / slice) do
			local y = base + i * slice
			local far = i * slice / depth
			canvas:save()
			canvas:clipRect(0, y, w, slice)
			canvas:translate(math.sin(i * 1.9) * (1 + far * 9) * unit + random:NextNumber(-1, 1) * unit, base)
			canvas:scale(1, -1)
			canvas:drawImage(reflection, 0, -sourceHeight / scale, w, sourceHeight / scale)
			canvas:restore()
		end
		canvas:drawRect(0, base, w, depth, {
			shader = Sklo.Gradient.linear(0, base, 0, h, {
				{ offset = 0, color = theme.water[1], alpha = 0.35 },
				{ offset = 1, color = theme.water[2], alpha = 0.9 },
			}),
		})
		drawLamps(canvas, w, h, unit, theme, true)
		for _ = 1, 46 do
			local y = base + random:NextNumber() ^ 1.4 * depth
			local length = random:NextNumber(12, 70) * unit * (0.4 + (y - base) / depth)
			local x = random:NextNumber(-0.05, 1) * w
			canvas:drawLine(x, y, x + length, y, { color = theme.sky[#theme.sky], alpha = random:NextNumber(0.05, 0.22), strokeWidth = math.max(1, 1.2 * unit) })
		end
	end)
end

-- Everything seen through the glass.
function Scenery.view(layout: Layout, theme: Theme, scale: number): Sklo.Bitmap
	local w, h, unit = layout.paneWidth, layout.paneHeight, layout.unit
	local random = Random.new(theme.seed)
	local scene = Sklo.Bitmap.new(w, h, scale)
	scene:draw(function(canvas)
		drawSky(canvas, w, h, theme, random)
		drawCity(canvas, w, h, unit, theme, random)
		drawLamps(canvas, w, h, unit, theme, false)
	end)
	drawRiver(scene, w, h, unit, theme, random)
	return scene
end

local function drawSunflower(canvas: Canvas, x: number, base: number, unit: number)
	local stem = Sklo.Path.new():moveTo(x, base - 40 * unit):cubicTo(x - 10 * unit, base - 90 * unit, x + 14 * unit, base - 130 * unit, x + 2 * unit, base - 176 * unit)
	canvas:drawPath(stem, { style = "stroke", strokeWidth = 7 * unit, cap = "round", color = rgb(70, 128, 58) })
	for _, leaf in { { 1, 78 }, { -1, 112 } } do
		local side, up = leaf[1], leaf[2] * unit
		canvas:drawPath(
			Sklo.Path.new()
				:moveTo(x, base - up)
				:quadTo(x + side * 26 * unit, base - up - 30 * unit, x + side * 56 * unit, base - up - 14 * unit)
				:quadTo(x + side * 34 * unit, base - up + 14 * unit, x, base - up)
				:close(),
			{ shader = gradient(x, base - up - 28 * unit, x, base - up + 12 * unit, { rgb(116, 182, 84), rgb(56, 112, 52) }) }
		)
	end
	local cx, cy = x + 2 * unit, base - 186 * unit
	local petal = Sklo.Path.new()
		:moveTo(0, 0)
		:quadTo(-10 * unit, -24 * unit, 0, -48 * unit)
		:quadTo(10 * unit, -24 * unit, 0, 0)
		:close()
	for ring = 0, 1 do
		for i = 0, 15 do
			canvas:save()
			canvas:translate(cx, cy)
			canvas:rotate((i + ring * 0.5) * math.pi / 8)
			canvas:drawPath(petal, {
				shader = gradient(0, -48 * unit, 0, 0, if ring == 0 then { rgb(238, 160, 20), rgb(196, 104, 10) } else { rgb(255, 214, 54), rgb(240, 150, 20) }),
			})
			canvas:restore()
		end
	end
	canvas:drawCircle(cx, cy, 20 * unit, {
		shader = Sklo.Gradient.radial(cx - 5 * unit, cy - 6 * unit, 26 * unit, {
			{ offset = 0, color = rgb(134, 82, 40) },
			{ offset = 1, color = rgb(52, 28, 16) },
		}),
	})
	for i = 1, 60 do
		local angle, distance = i * 2.39996, math.sqrt(i / 60) * 18 * unit
		canvas:drawCircle(cx + math.cos(angle) * distance, cy + math.sin(angle) * distance, 1.1 * unit, { color = rgb(214, 148, 74), alpha = 0.7 })
	end
	-- Pot with a vyshyvanka band.
	local pot = Sklo.Path.new():addPolygon({
		x - 38 * unit, base - 52 * unit,
		x + 38 * unit, base - 52 * unit,
		x + 28 * unit, base + 12 * unit,
		x - 28 * unit, base + 12 * unit,
	})
	canvas:drawOval(x, base + 12 * unit, 46 * unit, 7 * unit, { color = BLACK, alpha = 0.45, blur = 6 * unit })
	canvas:drawPath(pot, { shader = gradient(x - 38 * unit, 0, x + 38 * unit, 0, { rgb(250, 246, 238), rgb(196, 184, 172) }) })
	canvas:drawRoundRect(x - 42 * unit, base - 58 * unit, 84 * unit, 12 * unit, 4 * unit, { shader = gradient(x - 42 * unit, 0, x + 42 * unit, 0, { rgb(255, 252, 246), rgb(206, 194, 182) }) })
	for i = -2, 2 do
		canvas:save()
		canvas:translate(x + i * 13 * unit, base - 20 * unit)
		canvas:rotate(math.pi / 4)
		local size = 8 * unit
		canvas:drawRect(-size / 2, -size / 2, size, size, { color = if i % 2 == 0 then rgb(200, 36, 44) else rgb(32, 30, 38) })
		canvas:drawRect(-size / 5, -size / 5, size * 0.4, size * 0.4, { color = rgb(250, 246, 238) })
		canvas:restore()
	end
end

local function drawMug(canvas: Canvas, x: number, base: number, unit: number)
	canvas:drawOval(x, base + 10 * unit, 40 * unit, 6 * unit, { color = BLACK, alpha = 0.45, blur = 5 * unit })
	canvas:drawArc(x + 30 * unit, base - 22 * unit, 14 * unit, -math.pi / 2, math.pi, { style = "stroke", strokeWidth = 7 * unit, color = rgb(0, 78, 158) })
	canvas:drawRoundRect(x - 30 * unit, base - 54 * unit, 60 * unit, 64 * unit, 10 * unit, { shader = gradient(x - 30 * unit, 0, x + 30 * unit, 0, { rgb(24, 118, 214), rgb(0, 70, 150) }) })
	canvas:drawRect(x - 30 * unit, base - 24 * unit, 60 * unit, 14 * unit, { shader = gradient(x - 30 * unit, 0, x + 30 * unit, 0, { rgb(255, 222, 60), rgb(228, 176, 0) }) })
	canvas:drawOval(x, base - 54 * unit, 30 * unit, 6 * unit, { color = rgb(12, 84, 170) })
	canvas:drawOval(x, base - 53 * unit, 26 * unit, 4.4 * unit, { color = rgb(120, 58, 22) })
	for i = -1, 1 do
		local sx = x + i * 11 * unit
		canvas:drawPath(
			Sklo.Path.new():moveTo(sx, base - 64 * unit):cubicTo(sx - 12 * unit, base - 84 * unit, sx + 12 * unit, base - 98 * unit, sx, base - 120 * unit),
			{ style = "stroke", strokeWidth = 4 * unit, cap = "round", color = WHITE, alpha = 0.22, blur = 3 * unit }
		)
	end
end

-- Wall, wooden frame and sill, with the view shown through the opening.
function Scenery.drawRoom(canvas: Canvas, layout: Layout, theme: Theme, view: Sklo.Bitmap)
	local w, h, unit = layout.width, layout.height, layout.unit
	local x, y, pw, ph = layout.x, layout.y, layout.paneWidth, layout.paneHeight
	canvas:drawRect(0, 0, w, h, { color = theme.wall })
	canvas:drawImage(view, x, y, pw, ph, { snap = true })

	-- Frame members, lit from the top left.
	local light, dark = theme.wood[1], theme.wood[2]
	local bar = 26 * unit
	local fx, fy, fw, fh = x - bar, y - bar, pw + bar * 2, ph + bar * 2
	local wood: Sklo.Paint = { shader = gradient(0, fy, 0, fy + fh, { light, dark }) }
	canvas:drawRect(fx, fy, fw, bar, wood)
	canvas:drawRect(fx, y + ph, fw, bar, wood)
	canvas:drawRect(fx, y, bar, ph, wood)
	canvas:drawRect(x + pw, y, bar, ph, wood)
	local mitre: Sklo.Paint = { color = BLACK, alpha = 0.28, strokeWidth = math.max(1, 1.2 * unit) }
	canvas:drawLine(fx, fy, x, y, mitre)
	canvas:drawLine(fx + fw, fy, x + pw, y, mitre)
	canvas:drawLine(fx, fy + fh, x, y + ph, mitre)
	canvas:drawLine(fx + fw, fy + fh, x + pw, y + ph, mitre)
	canvas:drawRect(fx, fy, fw, 2 * unit, { color = WHITE, alpha = 0.3 })
	canvas:drawRect(fx, fy, 2 * unit, fh, { color = WHITE, alpha = 0.2 })
	canvas:drawRect(x - 3 * unit, y - 3 * unit, pw + 6 * unit, 3 * unit, { color = BLACK, alpha = 0.45 })
	canvas:drawRect(x - 3 * unit, y, 3 * unit, ph, { color = BLACK, alpha = 0.35 })
	canvas:drawRect(x + pw, y, 3 * unit, ph, { color = WHITE, alpha = 0.22 })
	canvas:drawRect(x - 3 * unit, y + ph, pw + 6 * unit, 3 * unit, { color = WHITE, alpha = 0.3 })
	-- The frame shades the glass.
	canvas:save()
	canvas:clipRect(x, y, pw, ph)
	canvas:drawRect(x - 10 * unit, y - 10 * unit, pw + 20 * unit, ph + 20 * unit, {
		style = "stroke",
		strokeWidth = 26 * unit,
		color = BLACK,
		alpha = 0.5,
		blur = 9 * unit,
	})
	canvas:restore()

	local sill = y + ph + bar * 0.8
	canvas:drawRect(0, sill, w, 16 * unit, { color = BLACK, alpha = 0.4, blur = 6 * unit })
	canvas:drawRect(0, sill + 6 * unit, w, h - sill, { shader = gradient(0, sill, 0, h, { light:Lerp(WHITE, 0.12), dark }) })
	canvas:drawRect(0, sill + 6 * unit, w, 2 * unit, { color = WHITE, alpha = 0.35 })
	local random = Random.new(theme.seed)
	for _ = 1, 26 do
		local gy = random:NextNumber(sill + 14 * unit, h)
		local gx = random:NextNumber(-0.1, 0.9) * w
		canvas:drawLine(gx, gy, gx + random:NextNumber(0.05, 0.3) * w, gy, { color = BLACK, alpha = 0.07, strokeWidth = math.max(1, 1.4 * unit) })
	end
end

-- Props that stand in front of the glass, drawn into small layers of their own.
function Scenery.flowerBounds(layout: Layout): (number, number, number, number)
	local unit = layout.unit
	return layout.width - 184 * unit, layout.height - 300 * unit, 180 * unit, 300 * unit
end

function Scenery.drawFlower(canvas: Canvas, layout: Layout)
	drawSunflower(canvas, 92 * layout.unit, 264 * layout.unit, layout.unit)
end

function Scenery.mugBounds(layout: Layout): (number, number, number, number)
	local unit = layout.unit
	return 30 * unit, layout.height - 180 * unit, 130 * unit, 180 * unit
end

function Scenery.drawMug(canvas: Canvas, layout: Layout)
	drawMug(canvas, 50 * layout.unit, 148 * layout.unit, layout.unit)
end

return Scenery
