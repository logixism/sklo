--!strict
--!optimize 2

-- A drawable area on screen, backed by as few EditableImages as its size allows.
-- Every draw() describes the whole picture; tiles whose drawing operations are unchanged since
-- last time are neither redrawn nor uploaded.
local Cache = require("./Cache")
local Canvas = require("./Canvas")
local Compositor = require("./Compositor")
local Ops = require("./Ops")

local MAX_IMAGE = 1024
local OVERWRITE = Enum.ImageCombineType.Overwrite
local CLEAR = Color3.new(0, 0, 0)

type Tile = Compositor.Target & {
	label: ImageLabel,
	hash1: number,
	hash2: number,
}

local Surface = {}
Surface.__index = Surface

export type Surface = typeof(setmetatable(
	{} :: {
		-- Move, rotate or fade this freely: the GPU does the work.
		container: Frame,
		-- Size in canvas units, which match Roblox UI pixels.
		width: number,
		height: number,
		-- Image pixels per canvas unit. May end up below the requested scale when memory is short.
		scale: number,
		pixelWidth: number,
		pixelHeight: number,
		-- Tiles redrawn by the last draw().
		redrawn: number,
		tiles: { Tile },
		canvas: Canvas.Canvas,
	},
	Surface
))

function Surface.new(parent: Instance, name: string?, zIndex: number?): Surface
	local container = Instance.new("Frame")
	container.Name = name or "SkloSurface"
	container.BackgroundTransparency = 1
	container.BorderSizePixel = 0
	container.Size = UDim2.fromScale(1, 1)
	container.ZIndex = zIndex or 1
	container.Parent = parent
	return setmetatable({
		container = container,
		width = 0,
		height = 0,
		scale = 0,
		pixelWidth = 0,
		pixelHeight = 0,
		redrawn = 0,
		tiles = {},
		canvas = Canvas.new(),
	}, Surface)
end

local function releaseTiles(self: Surface)
	for _, tile in self.tiles do
		tile.label:Destroy()
		tile.image:Destroy()
	end
	table.clear(self.tiles)
end

local function createTiles(self: Surface, width: number, height: number, scale: number): boolean
	local pixelWidth, pixelHeight = math.max(1, math.ceil(width * scale)), math.max(1, math.ceil(height * scale))
	local columns, rows = math.ceil(pixelWidth / MAX_IMAGE), math.ceil(pixelHeight / MAX_IMAGE)
	local stepX, stepY = math.ceil(pixelWidth / columns), math.ceil(pixelHeight / rows)
	for y = 0, pixelHeight - 1, stepY do
		for x = 0, pixelWidth - 1, stepX do
			local w, h = math.min(stepX, pixelWidth - x), math.min(stepY, pixelHeight - y)
			local image = Cache.tryCreateImage(w, h)
			if not image then
				releaseTiles(self)
				return false
			end
			-- Whole-pixel edges shared between neighbours leave no seams.
			local left, top = math.round(x / scale), math.round(y / scale)
			local right = if x + w >= pixelWidth then math.round(width) else math.round((x + w) / scale)
			local bottom = if y + h >= pixelHeight then math.round(height) else math.round((y + h) / scale)
			local label = Instance.new("ImageLabel")
			label.Name = string.format("Tile%d_%d", x // stepX, y // stepY)
			label.BackgroundTransparency = 1
			label.BorderSizePixel = 0
			label.Position = UDim2.fromOffset(left, top)
			label.Size = UDim2.fromOffset(right - left, bottom - top)
			label.ImageContent = Content.fromObject(image)
			label.Parent = self.container
			table.insert(self.tiles, {
				image = image,
				x = x,
				y = y,
				width = w,
				height = h,
				label = label,
				hash1 = -1,
				hash2 = -1,
			})
		end
	end
	self.width, self.height, self.scale = width, height, scale
	self.pixelWidth, self.pixelHeight = pixelWidth, pixelHeight
	return true
end

-- Rebuilds the backing images when the size or scale changed. Returns whether it did.
function Surface.resize(self: Surface, width: number, height: number, scale: number): boolean
	width, height = math.max(1, width), math.max(1, height)
	if self.width == width and self.height == height and self.scale == scale then
		return false
	end
	releaseTiles(self)
	local attempt = scale
	while not createTiles(self, width, height, attempt) do
		attempt *= 0.75
		if attempt < scale * 0.2 then
			-- Reports why creation fails.
			Cache.createImage(1, 1):Destroy()
			error(string.format("Sklo could not fit a %dx%d surface in this device's editable memory", width, height), 0)
		end
	end
	return true
end

function Surface.draw(self: Surface, callback: (canvas: Canvas.Canvas, width: number, height: number) -> ())
	local canvas = self.canvas
	canvas:begin(self.pixelWidth, self.pixelHeight, self.scale)
	local ok, message = xpcall(callback :: any, debug.traceback, canvas, self.width, self.height)
	if not ok then
		canvas:abort()
		error(message, 0)
	end
	local ops = canvas:finish()

	local changed: { Tile } = {}
	for _, tile in self.tiles do
		local h1, h2 = Ops.signature(ops, tile.x, tile.y, tile.x + tile.width, tile.y + tile.height)
		if h1 ~= tile.hash1 or h2 ~= tile.hash2 then
			tile.hash1, tile.hash2 = h1, h2
			tile.image:DrawRectangle(Vector2.zero, tile.image.Size, CLEAR, 1, OVERWRITE)
			table.insert(changed, tile)
		end
	end
	self.redrawn = #changed
	if #changed > 0 then
		Compositor.run(ops, changed :: any)
	end
	canvas:release()
end

function Surface.destroy(self: Surface)
	releaseTiles(self)
	self.container:Destroy()
end

return Surface
