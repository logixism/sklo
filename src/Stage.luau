--!strict
--!optimize 2

-- Full-screen stack of layers with a frame loop, pointer input and automatic resolution.
--
-- Layers are separate images stacked by the GPU, so a busy layer never forces a quiet one to
-- redraw, and each can use its own resolution. The stage lowers resolution when Sklo's own work
-- makes frames run late:
--   "layered"   only layers marked `adaptive` (shaders, by default); everything else stays sharp
--   "adaptive"  every layer together
--   "fixed"     never
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Bitmap = require("./Bitmap")
local Cache = require("./Cache")
local Canvas = require("./Canvas")
local Node = require("./Node")
local ShaderPool = require("./ShaderPool")
local Surface = require("./Surface")

export type Mode = "layered" | "adaptive" | "fixed"

-- When the stage updates. Shader workers can only show their pixels once rendering is over, so a
-- stage that updates before rendering shows shaders one frame behind its other layers.
--   "beforeRender"  reacts to input soonest
--   "afterRender"   shaders and other layers always match; input shows up to a frame later
--   "auto"          "afterRender" while the stage has shader layers, otherwise "beforeRender"
export type Timing = "auto" | "beforeRender" | "afterRender"

export type Options = {
	-- Defaults to a new full-screen ScreenGui.
	parent: Instance?,
	name: string?,
	mode: Mode?,
	-- Image pixels per Roblox pixel. Defaults to 2 on phone-sized screens and 1 elsewhere.
	pixelRatio: number?,
	targetFps: number?,
	timing: Timing?,
	displayOrder: number?,
	onUpdate: ((dt: number) -> ())?,
	onResize: ((width: number, height: number) -> ())?,
	-- Pointers that no node claimed.
	onPress: ((pointer: Node.Pointer) -> ())?,
	onMove: ((pointer: Node.Pointer) -> ())?,
	onRelease: ((pointer: Node.Pointer) -> ())?,
}

-- Returns x, y, width and height within a stage of the given size. Layers fill the stage by
-- default; smaller bounds use less memory.
export type Bounds = (width: number, height: number) -> (number, number, number, number)

export type LayerProps = {
	name: string?,
	-- Draws the whole layer. Unchanged tiles are detected, so redrawing the same thing is cheap.
	draw: ((canvas: Canvas.Canvas, width: number, height: number) -> ())?,
	-- Scene drawn after `draw`. Also receives pointer events.
	root: Node.Node?,
	-- Resolution relative to the stage.
	scale: number?,
	adaptive: boolean?,
	-- Redraw every frame. Otherwise the layer redraws on invalidate() and when resized.
	continuous: boolean?,
	visible: boolean?,
	bounds: Bounds?,
}

export type ShaderProps = {
	name: string?,
	module: ModuleScript,
	uniforms: { [string]: any }?,
	images: { [string]: Bitmap.Bitmap }?,
	scale: number?,
	adaptive: boolean?,
	continuous: boolean?,
	visible: boolean?,
	bounds: Bounds?,
}

export type ImageProps = {
	name: string?,
	bitmap: Bitmap.Bitmap?,
	visible: boolean?,
	bounds: Bounds?,
	-- Tiles the bitmap over the layer at its natural size; move it with `layer:scrollTo`.
	repeatX: boolean?,
	repeatY: boolean?,
	-- Stage pixels per bitmap unit where the bitmap repeats. Default 1.
	imageScale: number?,
	tint: Color3?,
	alpha: number?,
}

export type Layer = {
	kind: "canvas" | "shader" | "image",
	-- Move, rotate or fade this freely: the GPU does the work.
	container: GuiObject,
	scale: number,
	adaptive: boolean,
	continuous: boolean,
	visible: boolean,
	dirty: boolean,
	-- Canvas layers.
	draw: ((canvas: Canvas.Canvas, width: number, height: number) -> ())?,
	root: Node.Node?,
	surface: Surface.Surface?,
	-- Shader layers.
	uniforms: { [string]: any },
	live: { [string]: ImageLabel },
	label: ImageLabel?,
	image: EditableImage?,
	pixelWidth: number,
	pixelHeight: number,
	program: number,
	-- Position and size on the stage.
	bounds: Bounds?,
	x: number,
	y: number,
	width: number,
	height: number,
	-- Redraws a layer that is not continuous.
	invalidate: (self: Layer) -> (),
	-- Shader layers: gives workers a copy of a bitmap. Call again after changing it.
	setImage: (self: Layer, name: string, bitmap: Bitmap.Bitmap) -> (),
	-- Shader layers: workers read this bitmap every frame. It must match the layer's pixel size.
	-- The shader sees only the rows it is working on: row `y` is at `y - image.top`.
	setLiveImage: (self: Layer, name: string, bitmap: Bitmap.Bitmap) -> (),
	-- Image layers: shows a different bitmap.
	setBitmap: (self: Layer, bitmap: Bitmap.Bitmap) -> (),
	-- Image layers: moves the picture inside the layer, wrapping where it repeats. Costs no drawing.
	scrollTo: (self: Layer, x: number, y: number) -> (),
	-- Image layers: multiplies the picture by a colour and an opacity. Costs no drawing.
	setTint: (self: Layer, tint: Color3, alpha: number?) -> (),
	-- Image layers: stage pixels per bitmap unit where the bitmap repeats. Takes effect on resize.
	imageScale: number,
	-- Internal: refits repeated images after the layer changed size.
	arrange: ((self: Layer) -> ())?,
	destroy: (self: Layer) -> (),
}

type Press = { node: Node.Node?, inside: boolean }

local QUALITY = { 1, 0.85, 0.7, 0.55, 0.4 }
local RESIZE_DELAY = 0.1
local SETTLE_TIME = 3
local MAX_SHADER_SIZE = 1024

local Stage = {}
Stage.__index = Stage

export type Stage = typeof(setmetatable(
	{} :: {
		container: Frame,
		-- Size in Roblox pixels, which are also canvas units.
		width: number,
		height: number,
		mode: Mode,
		pixelRatio: number,
		targetFps: number,
		timing: Timing,
		-- Current automatic resolution multiplier.
		quality: number,
		time: number,
		layers: { Layer },
		-- Smoothed milliseconds per frame.
		stats: { frame: number, main: number, workers: number, tiles: number },
		onUpdate: ((dt: number) -> ())?,
		onResize: ((width: number, height: number) -> ())?,
		onPress: ((pointer: Node.Pointer) -> ())?,
		onMove: ((pointer: Node.Pointer) -> ())?,
		onRelease: ((pointer: Node.Pointer) -> ())?,
		gui: ScreenGui?,
		connections: { RBXScriptConnection },
		presses: { [any]: Press },
		hovered: Node.Node?,
		autoRatio: boolean,
		pendingSize: number,
		qualityIndex: number,
		slowFrames: number,
		fastFrames: number,
		patience: number,
		-- Stage time before which slow frames are ignored.
		settledAt: number,
	},
	Stage
))

local function createGui(name: string, displayOrder: number): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ScreenInsets = Enum.ScreenInsets.None
	gui.ResetOnSpawn = false
	gui.DisplayOrder = displayOrder
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = (Players.LocalPlayer :: any):WaitForChild("PlayerGui")
	return gui
end

local function currentSize(self: Stage): (number, number)
	local size = self.container.AbsoluteSize
	return math.max(1, math.round(size.X)), math.max(1, math.round(size.Y))
end

local function measure(self: Stage)
	self.width, self.height = currentSize(self)
	if self.autoRatio then
		-- Roblox reports phone screens in points; two pixels per point keeps text sharp there.
		self.pixelRatio = if math.min(self.width, self.height) < 500 then 2 else 1
	end
end

-- Yields for one frame, so that `width` and `height` are right from the start.
function Stage.new(options: Options?): Stage
	local settings: Options = options or {}
	local name = settings.name or "Sklo"
	local gui = if settings.parent then nil else createGui(name, settings.displayOrder or 0)

	local container = Instance.new("Frame")
	container.Name = name
	container.BackgroundTransparency = 1
	container.BorderSizePixel = 0
	container.Size = UDim2.fromScale(1, 1)
	container.Active = true
	container.Parent = settings.parent or gui

	local self = setmetatable({
		container = container,
		width = 1,
		height = 1,
		mode = settings.mode or "layered" :: Mode,
		pixelRatio = settings.pixelRatio or 1,
		targetFps = settings.targetFps or 60,
		timing = settings.timing or "auto" :: Timing,
		quality = 1,
		time = 0,
		layers = {},
		stats = { frame = 0, main = 0, workers = 0, tiles = 0 },
		onUpdate = settings.onUpdate,
		onResize = settings.onResize,
		onPress = settings.onPress,
		onMove = settings.onMove,
		onRelease = settings.onRelease,
		gui = gui,
		connections = {},
		presses = {},
		hovered = nil,
		autoRatio = settings.pixelRatio == nil,
		pendingSize = -1,
		qualityIndex = 1,
		slowFrames = 0,
		fastFrames = 0,
		patience = 120,
		settledAt = SETTLE_TIME,
	}, Stage) :: Stage
	-- New GUI objects report a placeholder size until their first layout pass.
	RunService.PreRender:Wait()
	measure(self)
	return self
end

-- Layers ----------------------------------------------------------------------------------------

local function invalidate(self: Layer)
	self.dirty = true
end

local function register(self: Stage, layer: Layer): Layer
	table.insert(self.layers, layer)
	layer.container.ZIndex = #self.layers
	return layer
end

local function unregister(self: Stage, layer: Layer)
	local index = table.find(self.layers, layer)
	if index then
		table.remove(self.layers, index)
	end
end

local function notShader()
	error("Images can only be set on shader layers", 2)
end

local function notImage()
	error("Only image layers have a bitmap, scrolling and a tint", 2)
end

-- Layers added later appear on top.
function Stage.addLayer(self: Stage, props: LayerProps): Layer
	local surface = Surface.new(self.container, props.name or "Layer")
	return register(self, {
		kind = "canvas",
		container = surface.container,
		scale = props.scale or 1,
		adaptive = props.adaptive == true,
		continuous = props.continuous == true,
		visible = props.visible ~= false,
		dirty = true,
		draw = props.draw,
		root = props.root,
		surface = surface,
		uniforms = {},
		live = {},
		label = nil,
		image = nil,
		pixelWidth = 0,
		pixelHeight = 0,
		program = 0,
		bounds = props.bounds,
		x = 0,
		y = 0,
		width = 0,
		height = 0,
		imageScale = 1,
		invalidate = invalidate,
		setImage = notShader,
		setLiveImage = notShader,
		setBitmap = notImage,
		scrollTo = notImage,
		setTint = notImage,
		destroy = function(layer: Layer)
			surface:destroy()
			unregister(self, layer)
		end,
	} :: Layer)
end

-- Shows a Bitmap directly, without copying it. Painting on the bitmap updates the screen.
function Stage.addImage(self: Stage, props: ImageProps): Layer
	local container = Instance.new("Frame")
	container.Name = props.name or "Image"
	container.BackgroundTransparency = 1
	container.BorderSizePixel = 0
	container.ClipsDescendants = true
	container.Parent = self.container
	-- Scrolling moves this one frame, however many copies it holds.
	local content = Instance.new("Frame")
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Size = UDim2.fromScale(1, 1)
	content.Parent = container

	local labels: { ImageLabel } = {}
	local shown: Bitmap.Bitmap? = nil
	local tint, alpha = props.tint or Color3.new(1, 1, 1), props.alpha or 1
	local scrollX, scrollY = 0, 0
	local periodX, periodY = 0, 0

	local function scroll(layer: Layer)
		local x = if props.repeatX and periodX > 0 then scrollX % periodX else scrollX
		local y = if props.repeatY and periodY > 0 then scrollY % periodY else scrollY
		-- Scale instead of Offset, which only stores whole pixels.
		content.Position = UDim2.fromScale(-x / math.max(layer.width, 1), -y / math.max(layer.height, 1))
	end

	local function arrange(layer: Layer)
		content:ClearAllChildren()
		table.clear(labels)
		local bitmap = shown
		if not bitmap or layer.width == 0 then
			return
		end
		periodX = if props.repeatX then bitmap.width / bitmap.scale * layer.imageScale else layer.width
		periodY = if props.repeatY then bitmap.height / bitmap.scale * layer.imageScale else layer.height
		local columns = if props.repeatX then math.ceil(layer.width / periodX) + 1 else 1
		local rows = if props.repeatY then math.ceil(layer.height / periodY) + 1 else 1
		local stepX, stepY = periodX / layer.width, periodY / layer.height
		for row = 0, rows - 1 do
			for column = 0, columns - 1 do
				for _, tile in bitmap.tiles do
					local label = Instance.new("ImageLabel")
					label.BackgroundTransparency = 1
					label.BorderSizePixel = 0
					label.Position = UDim2.fromScale((column + tile.x / bitmap.width) * stepX, (row + tile.y / bitmap.height) * stepY)
					label.Size = UDim2.fromScale(tile.width / bitmap.width * stepX, tile.height / bitmap.height * stepY)
					label.ImageContent = Content.fromObject(tile.image)
					label.ImageColor3 = tint
					label.ImageTransparency = 1 - alpha
					label.Parent = content
					table.insert(labels, label)
				end
			end
		end
		scroll(layer)
	end

	local layer = register(self, {
		kind = "image",
		container = container,
		scale = 1,
		adaptive = false,
		continuous = false,
		visible = props.visible ~= false,
		dirty = false,
		draw = nil,
		root = nil,
		surface = nil,
		uniforms = {},
		live = {},
		label = nil,
		image = nil,
		pixelWidth = 0,
		pixelHeight = 0,
		program = 0,
		bounds = props.bounds,
		x = 0,
		y = 0,
		width = 0,
		height = 0,
		imageScale = props.imageScale or 1,
		invalidate = invalidate,
		setImage = notShader,
		setLiveImage = notShader,
		setBitmap = function(layer: Layer, bitmap: Bitmap.Bitmap)
			shown = bitmap
			arrange(layer)
		end,
		scrollTo = function(layer: Layer, x: number, y: number)
			scrollX, scrollY = x, y
			scroll(layer)
		end,
		setTint = function(_: Layer, color: Color3, opacity: number?)
			local value = opacity or 1
			if color == tint and value == alpha then
				return
			end
			tint, alpha = color, value
			for _, label in labels do
				label.ImageColor3 = tint
				label.ImageTransparency = 1 - alpha
			end
		end,
		arrange = arrange,
		destroy = function(layer: Layer)
			container:Destroy()
			unregister(self, layer)
		end,
	} :: Layer)
	if props.bitmap then
		layer:setBitmap(props.bitmap)
	end
	return layer
end

-- Runs a shader module over the layer in parallel. Yields until the workers are running.
function Stage.addShader(self: Stage, props: ShaderProps): Layer
	local label = Instance.new("ImageLabel")
	label.Name = props.name or "Shader"
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Size = UDim2.fromScale(1, 1)
	label.Parent = self.container

	local program = ShaderPool.load(props.module)
	local layer = register(self, {
		kind = "shader",
		container = label,
		scale = props.scale or 0.5,
		adaptive = props.adaptive ~= false,
		continuous = props.continuous ~= false,
		visible = props.visible ~= false,
		dirty = true,
		draw = nil,
		root = nil,
		surface = nil,
		uniforms = props.uniforms or {},
		live = {},
		label = label,
		image = nil,
		pixelWidth = 0,
		pixelHeight = 0,
		program = program,
		bounds = props.bounds,
		x = 0,
		y = 0,
		width = 0,
		height = 0,
		imageScale = 1,
		invalidate = invalidate,
		setImage = function(layer: Layer, name: string, bitmap: Bitmap.Bitmap)
			ShaderPool.setImage(program, name, bitmap:getPixels(), bitmap.width, bitmap.height)
			layer.dirty = true
		end,
		setLiveImage = function(layer: Layer, name: string, bitmap: Bitmap.Bitmap)
			if #bitmap.tiles ~= 1 then
				error("setLiveImage needs a bitmap of at most 1024x1024 pixels", 2)
			end
			local holder = layer.live[name]
			if not holder then
				holder = Instance.new("ImageLabel")
				holder.Name = name
				holder.Visible = false
				holder.Parent = label
				layer.live[name] = holder
			end
			holder.ImageContent = Content.fromObject(bitmap.tiles[1].image)
			layer.dirty = true
		end,
		setBitmap = notImage,
		scrollTo = notImage,
		setTint = notImage,
		destroy = function(layer: Layer)
			ShaderPool.unload(program)
			if layer.image then
				layer.image:Destroy()
				layer.image = nil
			end
			label:Destroy()
			unregister(self, layer)
		end,
	} :: Layer)
	for name, bitmap in props.images or {} do
		layer:setImage(name, bitmap)
	end
	return layer
end

-- Places the layer on the stage. Only moves the container when the bounds change, so code that
-- animates the container itself is left alone.
local function placeLayer(self: Stage, layer: Layer)
	local x: number, y: number, width: number, height: number = 0, 0, self.width, self.height
	if layer.bounds then
		x, y, width, height = layer.bounds(self.width, self.height)
		x = math.round(x)
		y = math.round(y)
		width = math.max(1, math.round(width))
		height = math.max(1, math.round(height))
	end
	if x ~= layer.x or y ~= layer.y or width ~= layer.width or height ~= layer.height then
		local resized = width ~= layer.width or height ~= layer.height
		layer.x, layer.y, layer.width, layer.height = x, y, width, height
		layer.container.Position = UDim2.fromOffset(x, y)
		layer.container.Size = UDim2.fromOffset(width, height)
		if resized and layer.arrange then
			layer:arrange()
		end
	end
	if layer.root then
		layer.root.offsetX, layer.root.offsetY = x, y
	end
end

local function resizeShader(layer: Layer, scale: number)
	local fit = math.min(1, MAX_SHADER_SIZE / (math.max(layer.width, layer.height) * scale))
	local width = math.max(1, math.floor(layer.width * scale * fit))
	local height = math.max(1, math.floor(layer.height * scale * fit))
	if layer.pixelWidth == width and layer.pixelHeight == height then
		return
	end
	if layer.image then
		layer.image:Destroy()
	end
	local image = Cache.createImage(width, height)
	layer.image = image
	layer.pixelWidth, layer.pixelHeight = width, height
	local label = layer.label :: ImageLabel
	label.ImageContent = Content.fromObject(image)
	layer.dirty = true
end

local function layerScale(self: Stage, layer: Layer): number
	-- Shaders cost per pixel, so phone pixel density is not worth paying for.
	local scale = if layer.kind == "shader" then layer.scale else layer.scale * self.pixelRatio
	if self.mode == "adaptive" or (self.mode == "layered" and layer.adaptive) then
		scale *= self.quality
	end
	return scale
end

local function prepareLayer(self: Stage, layer: Layer)
	placeLayer(self, layer)
	if layer.kind == "shader" and layer.visible then
		resizeShader(layer, layerScale(self, layer))
	end
end

local function renderLayer(self: Stage, layer: Layer)
	layer.container.Visible = layer.visible
	if not layer.visible then
		return
	end
	prepareLayer(self, layer)
	if layer.kind == "image" then
		return
	end

	if layer.kind == "shader" then
		if layer.dirty or layer.continuous then
			layer.dirty = false
			layer.uniforms.time = self.time
			ShaderPool.dispatch(
				layer.program,
				layer.label :: ImageLabel,
				layer.live,
				layer.uniforms,
				layer.pixelWidth,
				layer.pixelHeight
			)
		end
		return
	end

	local surface = layer.surface :: Surface.Surface
	if surface:resize(layer.width, layer.height, layerScale(self, layer)) then
		layer.dirty = true
	end
	if layer.dirty or layer.continuous then
		layer.dirty = false
		surface:draw(function(canvas, width, height)
			if layer.draw then
				layer.draw(canvas, width, height)
			end
			if layer.root then
				layer.root:render(canvas)
			end
		end)
		self.stats.tiles += surface.redrawn
	end
end

-- Resolution ------------------------------------------------------------------------------------

local function govern(self: Stage, dt: number)
	if self.mode == "fixed" then
		self.quality, self.qualityIndex = 1, 1
		return
	end
	local stats = self.stats
	local budget = 1000 / self.targetFps
	-- Loading makes the first frames late, and single long frames are hitches. Neither says
	-- anything about the resolution.
	if self.time < self.settledAt or dt * 1000 > budget * 5 then
		return
	end
	local cost = stats.main + stats.workers
	-- Lower resolution only helps when Sklo is what makes the frame late.
	if dt * 1000 > budget * 1.25 and cost > budget * 0.4 then
		self.slowFrames += 1
		self.fastFrames = 0
	else
		self.slowFrames = math.max(0, self.slowFrames - 0.25)
		-- Cost follows the pixel count, so the next step up can be judged before taking it.
		local growth = (QUALITY[math.max(self.qualityIndex - 1, 1)] / self.quality) ^ 2
		local nextCost = stats.workers * growth + stats.main * (if self.mode == "adaptive" then growth else 1)
		self.fastFrames = if nextCost < budget * 0.7 then self.fastFrames + 1 else 0
	end
	if self.slowFrames >= 12 and self.qualityIndex < #QUALITY then
		self.qualityIndex += 1
		-- Every step down makes the next step up wait longer, which stops oscillation.
		self.patience = math.min(self.patience * 2, 1800)
		self.slowFrames, self.fastFrames = 0, 0
	elseif self.fastFrames >= self.patience and self.qualityIndex > 1 then
		self.qualityIndex -= 1
		self.slowFrames, self.fastFrames = 0, 0
	end
	self.quality = QUALITY[self.qualityIndex]
end

-- Input -----------------------------------------------------------------------------------------

local function pointerAt(self: Stage, id: any, input: InputObject): Node.Pointer
	local origin, size = self.container.AbsolutePosition, self.container.AbsoluteSize
	local x = (input.Position.X - origin.X) * self.width / math.max(size.X, 1)
	local y = (input.Position.Y - origin.Y) * self.height / math.max(size.Y, 1)
	return { id = id, x = x, y = y, stageX = x, stageY = y, touch = input.UserInputType == Enum.UserInputType.Touch }
end

local function send(node: Node.Node?, handler: Node.Handler?, pointer: Node.Pointer)
	if node and handler then
		pointer.x, pointer.y = node:fromStage(pointer.stageX, pointer.stageY)
		handler(node, pointer)
	end
end

-- Topmost interactive node at a stage position.
function Stage.hit(self: Stage, x: number, y: number): Node.Node?
	for i = #self.layers, 1, -1 do
		local layer = self.layers[i]
		if layer.visible and layer.root then
			local found = layer.root:hit(x - layer.x, y - layer.y)
			if found then
				return found
			end
		end
	end
	return nil
end

local function setHovered(self: Stage, node: Node.Node?, pointer: Node.Pointer)
	local previous = self.hovered
	if previous ~= node then
		self.hovered = node
		send(previous, previous and previous.onLeave, pointer)
		send(node, node and node.onEnter, pointer)
	end
end

local MOUSE = "mouse"

local function connectInput(self: Stage)
	local function identify(input: InputObject): any
		if input.UserInputType == Enum.UserInputType.Touch then
			return input
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
			return MOUSE
		end
		return nil
	end

	local connections = self.connections
	-- Presses go through the container, so other UI in front of the stage still blocks them.
	table.insert(
		connections,
		self.container.InputBegan:Connect(function(input)
			local id = identify(input)
			if not id then
				return
			end
			local pointer = pointerAt(self, id, input)
			local node = self:hit(pointer.x, pointer.y)
			self.presses[id] = { node = node, inside = true }
			setHovered(self, node, pointer)
			if node then
				send(node, node.onPress, pointer)
			elseif self.onPress then
				self.onPress(pointer)
			end
		end)
	)
	table.insert(
		connections,
		UserInputService.InputChanged:Connect(function(input)
			local id: any
			if input.UserInputType == Enum.UserInputType.MouseMovement then
				id = MOUSE
			elseif input.UserInputType == Enum.UserInputType.Touch then
				id = input
			else
				return
			end
			local pointer = pointerAt(self, id, input)
			local press = self.presses[id]
			if press then
				if press.node then
					send(press.node, press.node.onMove, pointer)
				elseif self.onMove then
					self.onMove(pointer)
				end
			elseif id == MOUSE then
				local node = self:hit(pointer.x, pointer.y)
				setHovered(self, node, pointer)
				if node then
					send(node, node.onMove, pointer)
				elseif self.onMove then
					self.onMove(pointer)
				end
			end
		end)
	)
	table.insert(
		connections,
		UserInputService.InputEnded:Connect(function(input)
			local id = identify(input)
			local press = if id then self.presses[id] else nil
			if not press then
				return
			end
			self.presses[id] = nil
			local pointer = pointerAt(self, id, input)
			local over = self:hit(pointer.x, pointer.y)
			local node = press.node
			if node then
				send(node, node.onRelease, pointer)
				if over == node then
					send(node, node.onTap, pointer)
				end
			elseif self.onRelease then
				self.onRelease(pointer)
			end
			setHovered(self, if pointer.touch then nil else over, pointer)
		end)
	)
end

-- Loop ------------------------------------------------------------------------------------------

local function smooth(current: number, value: number): number
	return current + (value - current) * 0.1
end

local function step(self: Stage, dt: number)
	local started = os.clock()
	self.time += dt

	local width, height = currentSize(self)
	if width ~= self.width or height ~= self.height then
		-- Wait for a window drag to settle instead of rebuilding every frame.
		if self.pendingSize < 0 then
			self.pendingSize = 0
		end
		self.pendingSize += dt
		if self.pendingSize >= RESIZE_DELAY then
			self.pendingSize = -1
			measure(self)
			if self.onResize then
				self.onResize(self.width, self.height)
			end
		end
	else
		self.pendingSize = -1
	end

	local stats = self.stats
	stats.tiles = 0
	-- Size layers first, so onUpdate can match bitmaps to a shader's current resolution.
	for _, layer in self.layers do
		prepareLayer(self, layer)
	end
	if self.onUpdate then
		self.onUpdate(dt)
	end
	for _, layer in self.layers do
		renderLayer(self, layer)
	end

	stats.frame = smooth(stats.frame, dt * 1000)
	stats.main = smooth(stats.main, (os.clock() - started) * 1000)
	stats.workers = smooth(stats.workers, ShaderPool.elapsed * 1000)
	ShaderPool.step()
	govern(self, dt)
end

local function updatesAfterRender(self: Stage): boolean
	if self.timing ~= "auto" then
		return self.timing == "afterRender"
	end
	for _, layer in self.layers do
		if layer.kind == "shader" then
			return true
		end
	end
	return false
end

-- Begins drawing and handling input.
function Stage.start(self: Stage)
	if #self.connections > 0 then
		return
	end
	connectInput(self)
	local function listen(signal: RBXScriptSignal, afterRender: boolean)
		table.insert(
			self.connections,
			signal:Connect(function(dt: number)
				if updatesAfterRender(self) == afterRender then
					debug.profilebegin("Sklo")
					step(self, dt)
					debug.profileend()
				end
			end)
		)
	end
	listen(RunService.PreRender, false)
	listen(RunService.Heartbeat, true)
end

function Stage.stop(self: Stage)
	for _, connection in self.connections do
		connection:Disconnect()
	end
	table.clear(self.connections)
	table.clear(self.presses)
end

function Stage.setMode(self: Stage, mode: Mode)
	self.mode = mode
	self.quality, self.qualityIndex = 1, 1
	self.slowFrames, self.fastFrames, self.patience = 0, 0, 120
	self.settledAt = self.time + SETTLE_TIME
end

function Stage.destroy(self: Stage)
	self:stop()
	while #self.layers > 0 do
		self.layers[#self.layers]:destroy()
	end
	self.container:Destroy()
	if self.gui then
		self.gui:Destroy()
	end
end

return Stage
