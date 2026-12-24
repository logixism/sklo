--!strict

-- Glass dolphin: hold to dive, let go to jump, eat fish until the day is over. The river runs through
-- Kharkiv and the whole picture is printed in flat inks. The world is always 900 units tall.
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))
local Dolphin = require("@self/Dolphin")
local Hud = require("@self/Hud")
local Inks = require("@self/Inks")
local Look = require("@self/Look")
local Scenery = require("@self/Scenery")
local Waves = require("@self/Waves")
local World = require("@self/World")

local VIEW_HEIGHT = 900
local DOLPHIN_BOX = 380
local SURFACE_COLUMNS = 220
-- Seconds each print of the day lasts.
local PRINT_TIME = 17
-- Depth of the river bed.
local BED = 800
local SHORE_TOP, SHORE_HEIGHT = 330, 420

-- The game covers the whole screen. Looking at empty sky keeps the hidden 3D world cheap.
local camera = workspace.CurrentCamera
local function parkCamera()
	if camera.CameraType ~= Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Scriptable
	end
	camera.CFrame = CFrame.lookAlong(Vector3.new(0, 20000, 0), Vector3.yAxis, Vector3.zAxis)
end
parkCamera()
-- Spawning a character hands the camera back to the default scripts.
camera:GetPropertyChangedSignal("CameraType"):Connect(parkCamera)
GuiService.TouchControlsEnabled = false

local stage = Sklo.Stage.new({ name = "GlassDolphin" })
local unit = stage.height / VIEW_HEIGHT
local viewWidth = stage.width / unit

local density = unit * stage.pixelRatio
local textures = Scenery.build(density)
local waves = Waves.new()
local world = World.new(waves, density)
local dolphin = Dolphin.new(0, 120)

local phase: "title" | "play" | "over" = "title"
local cameraX, cameraY = -900, -430
local diving, autopilotUp = false, false
local clock, resting = 0, 0
local count, best, leap = 0, 0, 0
local hop, flash = 0, 0
-- How far the poster panel is on screen, 0 to 1.
local panel = 1

-- The print on each side of a vertical edge, and where that edge is, in units from the left.
local left, right = Inks.DAY[1], Inks.DAY[1]
local split = 0
local printIndex = 1

local function inksAt(x: number): Inks.Inks
	return if x < split then left else right
end

-- Runs `paint` once per visible print, clipped to its side. Expects the canvas in world units.
local function eachPrint(canvas: Sklo.Canvas, paint: (inks: Inks.Inks) -> ())
	if split <= 0 then
		paint(right)
		return
	end
	for _, side in { { 0, split, left }, { split, viewWidth - split, right } } :: { { any } } do
		canvas:save()
		canvas:clipRect(side[1], 0, side[2], VIEW_HEIGHT)
		paint(side[3])
		canvas:restore()
	end
end

-- Uses fractions of the stage, because offsets only store whole pixels.
local function place(layer: Sklo.Layer, x: number, y: number)
	layer.container.Position = UDim2.fromScale(x / viewWidth, y / VIEW_HEIGHT)
end

-- Layers, back to front -------------------------------------------------------------------------

-- Everything the GPU can colour and scroll exists twice, once per print. Both copies share their
-- bitmaps, and each is clipped to its side of the edge.
type Copy = { clip: Frame, inner: Frame, layers: { [string]: Sklo.Layer }, sky: Frame? }

local images: { Sklo.Layer } = {}

local function copy(order: number): Copy
	local clip = Instance.new("Frame")
	clip.BackgroundTransparency = 1
	clip.BorderSizePixel = 0
	clip.ClipsDescendants = true
	clip.ZIndex = order
	clip.Parent = stage.container
	local inner = Instance.new("Frame")
	inner.BackgroundTransparency = 1
	inner.BorderSizePixel = 0
	inner.Parent = clip
	return { clip = clip, inner = inner, layers = {}, sky = nil }
end

local function addTo(target: Copy, name: string, bitmap: Sklo.Bitmap, height: number)
	local layer = stage:addImage({
		name = name,
		bitmap = bitmap,
		repeatX = true,
		imageScale = unit,
		bounds = function(width: number)
			return 0, 0, width, height * unit
		end,
	})
	layer.container.Parent = target.inner
	target.layers[name] = layer
	table.insert(images, layer)
end

local function backdrop(): Copy
	local target = copy(0)
	local sky = Instance.new("Frame")
	sky.BorderSizePixel = 0
	sky.Size = UDim2.fromScale(1, 1)
	sky.ZIndex = 0
	sky.Parent = target.inner
	target.sky = sky
	local disc = stage:addImage({
		name = "Disc",
		bitmap = textures.disc,
		bounds = function()
			return 0, 0, 1, 1
		end,
	})
	disc.container.Parent = target.inner
	disc.container.ClipsDescendants = false
	target.layers.Disc = disc
	addTo(target, "Clouds", textures.clouds, Scenery.CLOUD_HEIGHT)
	addTo(target, "Outskirts", textures.far, Scenery.FAR_HEIGHT)
	addTo(target, "Walls", textures.body, Scenery.CITY_HEIGHT)
	addTo(target, "Shade", textures.shade, Scenery.CITY_HEIGHT)
	addTo(target, "Colour", textures.accent, Scenery.CITY_HEIGHT)
	addTo(target, "Windows", textures.light, Scenery.CITY_HEIGHT)
	local rain = stage:addImage({ name = "Rain", bitmap = textures.rain, repeatX = true, repeatY = true, imageScale = unit })
	rain.container.Parent = target.inner
	target.layers.Rain = rain
	table.insert(images, rain)
	return target
end
local backLeft, backRight = backdrop(), backdrop()

local shoreLayer = stage:addLayer({
	name = "Shore",
	continuous = true,
	bounds = function(width: number)
		return 0, 0, width, SHORE_HEIGHT * unit
	end,
	draw = function(canvas)
		canvas:scale(unit)
		eachPrint(canvas, function(inks)
			canvas:translate(0, SHORE_TOP)
			-- The embankment continues below the waterline, where waves uncover it.
			canvas:drawRect(0, -2, viewWidth, 80, { color = Inks.color(inks.shade) })
			world:drawShore(canvas, cameraX, viewWidth, inks)
		end)
	end,
})

-- Both shaders see the same description of the world. Flat edges need every pixel a screen has.
local surface = buffer.create(SURFACE_COLUMNS * 8)
local river: { [string]: any } = { surface = surface, columns = SURFACE_COLUMNS }
local city = { city = textures.codes }
local riverLayer = stage:addShader({ name = "River", module = script.RiverShader, scale = stage.pixelRatio, uniforms = river, images = city })

local function riverbed(): Copy
	local target = copy(#stage.layers + 1)
	for i, bitmap in textures.beds do
		addTo(target, "Bed" .. i, bitmap, Scenery.BED_HEIGHT)
	end
	return target
end
local bedLeft, bedRight = riverbed(), riverbed()

stage:addLayer({
	name = "Life",
	continuous = true,
	draw = function(canvas)
		canvas:scale(unit)
		eachPrint(canvas, function(inks)
			canvas:translate(-cameraX, -cameraY)
			world:drawFront(canvas, cameraX, viewWidth, cameraY, cameraY + VIEW_HEIGHT, inks)
		end)
	end,
})

-- The panel hangs behind the dolphin, so the dolphin can jump across its bars.
local panelLayer = stage:addLayer({
	name = "Panel",
	bounds = function(_: number, height: number)
		return 0, 0, (Hud.PANEL + Hud.REACH) * unit, height
	end,
	draw = function(canvas)
		canvas:scale(unit)
		if phase == "over" then
			Hud.drawEnd(canvas, VIEW_HEIGHT, count, leap / 24, best)
		else
			Hud.drawTitle(canvas, VIEW_HEIGHT)
		end
	end,
})

local glass: { [string]: any } = { body = dolphin.body, parts = Dolphin.PARTS }
local dolphinLayer = stage:addShader({
	name = "Dolphin",
	module = script.DolphinShader,
	scale = stage.pixelRatio,
	uniforms = glass,
	images = city,
	bounds = function()
		return 0, 0, DOLPHIN_BOX * unit, DOLPHIN_BOX * unit
	end,
})

local countLayer = stage:addLayer({
	name = "Count",
	continuous = true,
	bounds = function()
		return 40 * unit, 22 * unit, Hud.COUNT_WIDTH * unit, Hud.COUNT_HEIGHT * unit
	end,
	draw = function(canvas)
		canvas:scale(unit)
		Hud.drawCount(canvas, count, hop, world.sprites.fish, inksAt(120))
	end,
})

local statsClock = 0
local statsScale = math.clamp(unit, 0.75, 1)
local statsNode = Sklo.Node.new({
	width = Hud.STATS_WIDTH,
	height = Hud.STATS_HEIGHT,
	scaleX = statsScale,
	scaleY = statsScale,
	interactive = true,
	draw = function(canvas)
		local stats = stage.stats
		Hud.drawStats(canvas, { mode = stage.mode, quality = stage.quality, frame = stats.frame, main = stats.main, workers = stats.workers }, inksAt(viewWidth - 100))
	end,
	onTap = function()
		stage:setMode(if stage.mode == "layered" then "adaptive" elseif stage.mode == "adaptive" then "fixed" else "layered")
	end,
})
local statsLayer = stage:addLayer({
	name = "Stats",
	root = statsNode,
	bounds = function(width: number, height: number)
		return width - Hud.STATS_WIDTH * statsScale - 14, height - Hud.STATS_HEIGHT * statsScale - 6, Hud.STATS_WIDTH * statsScale, Hud.STATS_HEIGHT * statsScale
	end,
})

-- Rules -----------------------------------------------------------------------------------------

local function begin()
	phase = "play"
	count, leap, clock, hop = 0, 0, 0, 0
	-- A new day starts over; after a night the morning simply arrives as the next print.
	if printIndex ~= 1 then
		left, right = right, Inks.DAY[1]
		split = viewWidth
	end
	printIndex = 1
end

local function finish()
	phase = "over"
	best = math.max(best, count)
	diving = false
	resting = 0
	panelLayer:invalidate()
end

local function press()
	if phase == "title" then
		begin()
	elseif phase == "over" then
		-- A press that was meant for the dolphin should not skip the ending.
		if resting < 0.8 then
			return
		end
		begin()
	end
	diving = true
end

local function caught()
	flash = 1
	if phase == "play" then
		count += 1
		hop = 1
	end
end

-- Dives until it is deep enough, then lets the dolphin fly. Used until somebody plays.
local function autopilot(): boolean
	if dolphin.airborne then
		autopilotUp = false
		return false
	end
	if dolphin.y > 290 then
		autopilotUp = true
	end
	return not autopilotUp
end

local function swim(dt: number)
	local event = dolphin:update(dt, waves, if phase == "play" then diving else autopilot())
	if event == "leap" then
		waves:splash(dolphin.x, -300, 60)
		world:splash(dolphin.x, dolphin.speedX, 0.3)
	elseif event == "land" then
		local power = math.clamp(dolphin.speedY / 700, 0.2, 1)
		waves:splash(dolphin.x, 620 * power, 74)
		world:splash(dolphin.x, dolphin.speedX, power)
		leap = math.max(leap, dolphin.peak)
	elseif not dolphin.airborne and dolphin.y < 46 then
		-- Skimming the surface leaves a wake.
		waves:splash(dolphin.x - 60, -900 * dt, 26)
	end
end

-- Moves the day along. The next print enters from the right, as if the dolphin swam into it.
local function passTime(dt: number)
	if split > 0 then
		split -= dolphin.speedX * 1.15 * dt
		if split <= 0 then
			split = 0
			left = right
		end
	end
	if phase ~= "play" then
		return
	end
	clock += dt
	if clock >= PRINT_TIME and split <= 0 then
		clock = 0
		if printIndex == #Inks.DAY then
			finish()
		else
			printIndex += 1
			left, right = right, Inks.DAY[printIndex]
			split = viewWidth
		end
	end
end

-- Placement -------------------------------------------------------------------------------------

local function frame(target: Copy, from: number, to: number)
	local width = math.max(to - from, 0)
	target.clip.Visible = width > 0
	target.clip.Position = UDim2.fromScale(from / viewWidth, 0)
	target.clip.Size = UDim2.fromScale(width / viewWidth, 1)
	if width > 0 then
		target.inner.Position = UDim2.fromScale(-from / width, 0)
		target.inner.Size = UDim2.fromScale(viewWidth / width, 1)
	end
end

local function dressBackdrop(target: Copy, inks: Inks.Inks)
	local shown = target.layers
	local river0 = -cameraY
	if target.sky then
		target.sky.BackgroundColor3 = Inks.color(inks.sky)
	end
	local size = inks.discRadius * 2
	local disc = shown.Disc.container
	disc.Size = UDim2.fromScale(size / viewWidth, size / VIEW_HEIGHT)
	place(shown.Disc, inks.discX * viewWidth - inks.discRadius, river0 - inks.discHeight - inks.discRadius)
	shown.Disc:setTint(Inks.color(inks.disc))

	place(shown.Clouds, 0, river0 - 690)
	shown.Clouds:scrollTo((cameraX * 0.06 + stage.time * 8) * unit, 0)
	shown.Clouds:setTint(Inks.color(inks.cloud))
	place(shown.Outskirts, 0, river0 - Scenery.FAR_HEIGHT)
	shown.Outskirts:scrollTo(cameraX * Look.FAR_SCROLL * unit, 0)
	shown.Outskirts:setTint(Inks.color(inks.far))
	for name, ink in { Walls = inks.body, Shade = inks.shade, Colour = inks.accent, Windows = inks.light } :: { [string]: vector } do
		place(shown[name], 0, river0 - Scenery.CITY_HEIGHT)
		shown[name]:scrollTo(cameraX * Look.CITY_SCROLL * unit, 0)
		shown[name]:setTint(Inks.color(ink))
	end
	shown.Rain.visible = inks.raining
	if inks.raining then
		shown.Rain:scrollTo((cameraX * 0.5 + stage.time * 560) * unit, -stage.time * 1250 * unit)
		shown.Rain:setTint(Inks.color(inks.shade))
	end
end

local function dressBed(target: Copy, inks: Inks.Inks)
	local far, near = target.layers.Bed1, target.layers.Bed2
	place(far, 0, BED - cameraY - 6 - Scenery.BED_HEIGHT)
	far:scrollTo(cameraX * 0.8 * unit, 0)
	far:setTint(Inks.color((inks.deep + inks.bed) * 0.5))
	place(near, 0, BED - cameraY + 34 - Scenery.BED_HEIGHT)
	near:scrollTo(cameraX * 1.12 * unit, 0)
	near:setTint(Inks.color(inks.bed))
end

local function arrange()
	frame(backLeft, 0, split)
	frame(backRight, split, viewWidth)
	frame(bedLeft, 0, split)
	frame(bedRight, split, viewWidth)
	if split > 0 then
		dressBackdrop(backLeft, left)
		dressBed(bedLeft, left)
	end
	dressBackdrop(backRight, right)
	dressBed(bedRight, right)
	shoreLayer.visible = -cameraY < VIEW_HEIGHT + SHORE_TOP
	place(shoreLayer, 0, -cameraY - SHORE_TOP)

	-- The panel leaves and arrives at full speed, like a sheet being pulled.
	panelLayer.visible = panel > 0
	place(panelLayer, -(1 - panel) * (Hud.PANEL + Hud.REACH), 0)
	countLayer.visible = phase == "play" and panel <= 0.3
end

local function describe(uniforms: { [string]: any })
	uniforms.left, uniforms.right, uniforms.split = left, right, split
	uniforms.cameraX, uniforms.cameraY, uniforms.viewWidth = cameraX, cameraY, viewWidth
end

local function shareUniforms()
	describe(river)
	river.highest, river.lowest = waves:pack(surface, SURFACE_COLUMNS, cameraX, viewWidth)

	-- The glass moves in whole pixels, and everything it shows is measured from there.
	local boxPixels = dolphinLayer.width
	local x = math.round((dolphin.x - 70 - cameraX) * unit - boxPixels / 2)
	local y = math.round((dolphin.y - cameraY) * unit - boxPixels / 2)
	dolphinLayer.container.Position = UDim2.fromOffset(x, y)
	local originX, originY = cameraX + x / unit, cameraY + y / unit
	dolphin:pose(originX, originY)
	describe(glass)
	glass.originX, glass.originY = originX, originY
	glass.size = boxPixels / unit
	glass.eyeX, glass.eyeY = dolphin.eyeX, dolphin.eyeY
	glass.angle = dolphin.angle
	glass.rim = 2.6 + flash * 4
	local middle = originX + glass.size / 2
	glass.surface, glass.slope = waves:height(middle), waves:slope(middle)
end

-- Input and loop --------------------------------------------------------------------------------

stage.onPress = press
stage.onRelease = function()
	diving = false
end

local inputs = Instance.new("InputContext")
inputs.Name = "GlassDolphin"
local action = Instance.new("InputAction")
action.Name = "Dive"
for _, key in { Enum.KeyCode.Space, Enum.KeyCode.Down, Enum.KeyCode.S, Enum.KeyCode.ButtonA } do
	local binding = Instance.new("InputBinding")
	binding.KeyCode = key
	binding.Parent = action
end
action.Parent = inputs
action.Pressed:Connect(press)
action.Released:Connect(function()
	diving = false
end)
inputs.Parent = ReplicatedStorage

stage.onResize = function(width: number, height: number)
	unit = height / VIEW_HEIGHT
	viewWidth = width / unit
	riverLayer.scale, dolphinLayer.scale = stage.pixelRatio, stage.pixelRatio
	for _, layer in images do
		layer.imageScale = unit
	end
end

stage.onUpdate = function(dt)
	dt = math.min(dt, 1 / 20)
	swim(dt)
	passTime(dt)

	local out = if phase == "play" then 0 else 1
	panel = if panel < out then math.min(panel + dt * 2.6, out) else math.max(panel - dt * 2.6, out)
	-- The panel needs the left of the screen, so the dolphin swims further right beside it.
	local anchor = 0.36 + panel * 0.3
	local wantY = math.clamp(dolphin.y * 0.7 - 455, -900, BED - VIEW_HEIGHT)
	cameraX += (dolphin.x - viewWidth * anchor - cameraX) * (1 - math.exp(-dt * 9))
	cameraY += (wantY - cameraY) * (1 - math.exp(-dt * 3.2))
	waves:update(dt, cameraX - 80, cameraX + viewWidth + 80)
	world:update(dt, dolphin, cameraX, viewWidth, caught)

	hop = math.max(0, hop - dt * 5)
	flash = math.max(0, flash - dt * 5)
	resting += dt

	arrange()
	shareUniforms()

	statsClock += dt
	if statsClock > 0.25 then
		statsClock = 0
		statsLayer:invalidate()
	end
end

stage:start()
