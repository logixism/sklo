--!strict

-- Window cleaner: spray soap, pull it off with the squeegee, rub the corners with the cloth.
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))
local Glass = require("@self/Glass")
local Hud = require("@self/Hud")
local Scenery = require("@self/Scenery")
local Themes = require("@self/Themes")
local Tools = require("@self/Tools")
local Water = require("@self/Water")

local DONE = 0.965
local CURSOR = 260

-- The window covers the whole screen. Looking at empty sky keeps the hidden 3D world cheap.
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

local stage = Sklo.Stage.new({ name = "WindowCleaner", mode = "layered" })
local layout = Scenery.layout(stage.width, stage.height)
local level = 1

local view: Sklo.Bitmap? = nil
local glass: Glass.Glass? = nil
local water: Water.Water? = nil

local tool: Tools.ToolName = "spray"
local pointerX, pointerY = stage.width / 2, stage.height / 2
local lastX, lastY = pointerX, pointerY
local pressed = false
local bladeAngle = 0
local sprayClock, measureClock = 0, 0
local finished = -1
local pushedSoap = 0
local strokeBegun = false

local function paneBounds(): (number, number, number, number)
	return layout.x, layout.y, layout.paneWidth, layout.paneHeight
end

local room = stage:addLayer({
	name = "Room",
	draw = function(canvas)
		if view then
			Scenery.drawRoom(canvas, layout, Themes[level], view)
		end
	end,
})
local grimeLayer = stage:addImage({ name = "Grime", bounds = paneBounds })
local soapLayer = stage:addImage({ name = "Soap", bounds = paneBounds })
local waterLayer = stage:addShader({
	name = "Water",
	module = script.WaterShader,
	scale = 0.7,
	bounds = paneBounds,
	uniforms = { bend = 0.05 },
})
local flower = stage:addLayer({
	name = "Flower",
	bounds = function()
		return Scenery.flowerBounds(layout)
	end,
	draw = function(canvas)
		Scenery.drawFlower(canvas, layout)
	end,
})
local mug = stage:addLayer({
	name = "Mug",
	bounds = function()
		return Scenery.mugBounds(layout)
	end,
	draw = function(canvas)
		Scenery.drawMug(canvas, layout)
	end,
})

local function bladeLength(): number
	return math.clamp(layout.paneWidth * 0.15, 84, 210)
end

local function clothRadius(): number
	return 44 * math.max(layout.unit, 0.7)
end

-- The tool follows the pointer as its own small image, so moving it costs nothing to draw.
local cursor = stage:addLayer({
	name = "Cursor",
	bounds = function()
		return 0, 0, CURSOR, CURSOR
	end,
	draw = function(canvas, width, height)
		canvas:translate(width / 2, height / 2)
		if tool == "spray" then
			canvas:scale(math.max(layout.unit, 0.6) * 0.9)
			Tools.spray(canvas)
		elseif tool == "squeegee" then
			Tools.squeegee(canvas, bladeLength())
		else
			Tools.cloth(canvas, clothRadius() * 0.8)
		end
	end,
})
cursor.container.AnchorPoint = Vector2.new(0.5, 0.5)

local hud: Hud.Hud

local function selectTool(name: Tools.ToolName)
	tool = name
	hud.tool = name
	cursor:invalidate()
end

local function loadLevel()
	if view then
		view:destroy()
	end
	if glass then
		glass:destroy()
	end
	if water then
		water:destroy()
	end
	layout = Scenery.layout(stage.width, stage.height)
	local theme = Themes[level]
	local scene = Scenery.view(layout, theme, stage.pixelRatio)
	view = scene
	-- Grime is soft, so it is painted at a lower resolution than the view behind it.
	local grimeScale = math.min(0.75, 1000 / layout.paneWidth)
	local newGlass = Glass.new(layout.paneWidth, layout.paneHeight, layout.unit, grimeScale, scene, theme.grime, theme.seed)
	glass = newGlass
	grimeLayer:setBitmap(newGlass.grime)
	soapLayer:setBitmap(newGlass.soap)

	local newWater = Water.new(layout.paneWidth, layout.paneHeight, layout.unit, if layout.paneWidth < 900 then 80 else 150)
	water = newWater
	local random = Random.new(theme.seed)
	for _ = 1, newWater.limit * 0.5 do
		newWater:add(random:NextNumber() * layout.paneWidth, random:NextNumber() * layout.paneHeight, Water.randomRadius(random) * layout.unit)
	end
	local small = scene:resized(math.min(640, scene.width), math.round(math.min(640, scene.width) * scene.height / scene.width))
	waterLayer:setImage("view", small)
	small:destroy()

	room:invalidate()
	flower:invalidate()
	mug:invalidate()
	cursor:invalidate()
	hud.title = theme.name
	hud.progress, hud.shown = 0, 0
	hud:showCard(false);
	(hud :: any).layout()
	finished = -1
end

hud = Hud.new(stage, function()
	return math.clamp(math.min(stage.width / 1000, stage.height / 640), 0.62, 1.25)
end, {
	onTool = selectTool,
	onNext = function()
		if finished >= 0 then
			level = level % #Themes + 1
			loadLevel()
		end
	end,
})

local function overPane(x: number, y: number): boolean
	return x > layout.x and y > layout.y and x < layout.x + layout.paneWidth and y < layout.y + layout.paneHeight
end

-- Applies the active tool between the previous and current pointer positions.
local function work(dt: number)
	local currentGlass, currentWater = glass, water
	if not currentGlass or not currentWater then
		return
	end
	local x0, y0 = lastX - layout.x, lastY - layout.y
	local x1, y1 = pointerX - layout.x, pointerY - layout.y
	local dx, dy = x1 - x0, y1 - y0
	local travel = math.sqrt(dx * dx + dy * dy)

	if pressed and tool == "squeegee" and not strokeBegun then
		-- Wait for a clear direction, then set the blade down square to it.
		if travel < 3 then
			return
		end
		strokeBegun = true
		bladeAngle = math.atan2(dy, dx) + math.pi / 2
	end
	lastX, lastY = pointerX, pointerY
	local previousAngle = bladeAngle
	if travel > 1.5 then
		-- The blade trails the hand: it turns to stay square to the direction of travel.
		local wanted = math.atan2(dy, dx) + math.pi / 2
		local turn = (wanted - bladeAngle + math.pi) % (2 * math.pi) - math.pi
		if pressed and math.abs(turn) > math.pi * 0.6 then
			-- Reversing keeps the same edge instead of spinning around.
			turn = (turn + math.pi / 2) % math.pi - math.pi / 2
		end
		bladeAngle += turn * (1 - math.exp(-travel / (26 * math.max(layout.unit, 0.6))))
	end
	if not pressed or finished >= 0 then
		return
	end

	if tool == "spray" then
		sprayClock += dt
		if sprayClock > 0.045 then
			sprayClock = 0
			local radius = 58 * layout.unit
			currentGlass:spray(x1, y1, radius)
			if math.random() < 0.22 then
				currentWater:add(x1 + (math.random() - 0.5) * radius, y1 + radius * 0.6, (5 + math.random() * 5) * layout.unit)
			end
		end
	elseif tool == "squeegee" then
		if travel > 0.5 then
			local length = bladeLength()
			local soap = currentGlass:squeegee(x0, y0, previousAngle, x1, y1, bladeAngle, length)
			local half = length / 2
			local cos0, sin0 = math.cos(previousAngle) * half, math.sin(previousAngle) * half
			local cos1, sin1 = math.cos(bladeAngle) * half, math.sin(bladeAngle) * half
			currentWater:wipe({ x0 - cos0, y0 - sin0, x1 - cos1, y1 - sin1, x1 + cos1, y1 + sin1, x0 + cos0, y0 + sin0 }, 6)
			-- Pushed water escapes past the lower end of the blade.
			pushedSoap += soap * travel
			if pushedSoap > 46 * layout.unit then
				pushedSoap = 0
				local side = if sin1 >= 0 then 1 else -1
				currentWater:add(x1 + cos1 * side * 1.04, y1 + math.abs(sin1) + 5 * layout.unit, (4.5 + math.random() * 4.5) * layout.unit)
			end
		end
	else
		currentGlass:polish(x0, y0, x1, y1, clothRadius())
		currentWater:dab(x1, y1, clothRadius())
	end
end

stage.onPress = function(pointer)
	pointerX, pointerY = pointer.stageX, pointer.stageY
	-- A new stroke must not connect to wherever the last one ended.
	lastX, lastY = pointerX, pointerY
	pressed = overPane(pointerX, pointerY)
	strokeBegun = false
	sprayClock = 1
	if glass then
		glass:lift()
	end
end
stage.onMove = function(pointer)
	pointerX, pointerY = pointer.stageX, pointer.stageY
end
stage.onRelease = function()
	pressed = false
end
stage.onResize = loadLevel

stage.onUpdate = function(dt)
	work(dt)

	local container = cursor.container
	container.Position = UDim2.fromOffset(pointerX, pointerY)
	container.Rotation = if tool == "squeegee" then math.deg(bladeAngle) elseif tool == "spray" and pressed then math.sin(stage.time * 60) * 1.5 else 0
	-- Fingers have no hover position, so the tool only shows while touching.
	cursor.visible = finished < 0
		and overPane(pointerX, pointerY)
		and (pressed or UserInputService.PreferredInput ~= Enum.PreferredInput.Touch)
	UserInputService.MouseIconEnabled = not cursor.visible

	if water and waterLayer.pixelWidth > 0 then
		if water:fit(waterLayer.pixelWidth, waterLayer.pixelHeight) then
			waterLayer:setLiveImage("drops", water.map)
		end
		water:update(dt)
	end

	measureClock += dt
	if glass and measureClock > 0.2 then
		measureClock = 0
		local cleaned = glass:measure()
		hud.progress = if finished >= 0 then 1 else math.min(cleaned / DONE, 1)
		if finished < 0 and cleaned >= DONE then
			finished = 0
			pressed = false
		end
	end
	if finished >= 0 and glass then
		finished += dt
		if finished < 1.2 then
			glass:fade(math.min(1, dt * 3))
		end
		if finished > 0.5 and not hud.card.visible then
			hud:showCard(true)
		end
	end
	hud:update(dt)
end

-- Number keys pick tools.
local inputs = Instance.new("InputContext")
inputs.Name = "WindowCleanerTools"
local keys: { [string]: Enum.KeyCode } = {
	spray = Enum.KeyCode.One,
	squeegee = Enum.KeyCode.Two,
	cloth = Enum.KeyCode.Three,
}
for name, keyCode in keys do
	local action = Instance.new("InputAction")
	action.Name = name
	local binding = Instance.new("InputBinding")
	binding.KeyCode = keyCode
	binding.Parent = action
	action.Parent = inputs
	action.Pressed:Connect(function()
		selectTool(name :: any)
	end)
end
inputs.Parent = ReplicatedStorage

loadLevel()
stage:start()
