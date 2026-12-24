--!strict
--!optimize 2

-- Offscreen image of any size. Drawings accumulate, which makes it suitable for painting, prebuilt
-- artwork, and sprites. Sizes are in canvas units; `scale` is pixels per unit.
local AssetService = game:GetService("AssetService")

local Cache = require("./Cache")
local Canvas = require("./Canvas")
local Compositor = require("./Compositor")

local MAX_IMAGE = 1024
local OVERWRITE = Enum.ImageCombineType.Overwrite

-- Satisfies both Cache.Texture and Compositor.Target.
export type Tile = Cache.Texture & {
	x: number,
	y: number,
	-- Transparent pixels already carry edge colours, see Bitmap.bleed.
	bled: boolean,
	-- Scale of the previous draw, which tells Canvas whether the size has settled.
	lastScaleX: number,
	lastScaleY: number,
}

local Bitmap = {}
Bitmap.__index = Bitmap

export type Bitmap = typeof(setmetatable(
	{} :: {
		id: number,
		version: number,
		-- Size in pixels.
		width: number,
		height: number,
		scale: number,
		tiles: { Tile },
		canvas: Canvas.Canvas?,
		frames: { [string]: any }?,
	},
	Bitmap
))

local function createTile(image: EditableImage, x: number, y: number, width: number, height: number): Tile
	local tile = Cache.texture(image, width, height, 0, 0) :: any
	tile.x, tile.y = x, y
	tile.bled = false
	tile.lastScaleX, tile.lastScaleY = 1, 1
	return tile
end

local function wrap(width: number, height: number, scale: number, tiles: { Tile }): Bitmap
	return setmetatable({
		id = Cache.nextId(),
		version = 0,
		width = width,
		height = height,
		scale = scale,
		tiles = tiles,
		canvas = nil,
		frames = nil,
	}, Bitmap)
end

local function createPixels(width: number, height: number, scale: number): Bitmap
	local columns, rows = math.ceil(width / MAX_IMAGE), math.ceil(height / MAX_IMAGE)
	local stepX, stepY = math.ceil(width / columns), math.ceil(height / rows)
	local tiles: { Tile } = {}
	for y = 0, height - 1, stepY do
		for x = 0, width - 1, stepX do
			local w, h = math.min(stepX, width - x), math.min(stepY, height - y)
			table.insert(tiles, createTile(Cache.createImage(w, h), x, y, w, h))
		end
	end
	return wrap(width, height, scale, tiles)
end

-- Transparent bitmap of width x height units.
function Bitmap.new(width: number, height: number, scale: number?): Bitmap
	local density = scale or 1
	return createPixels(math.max(1, math.ceil(width * density)), math.max(1, math.ceil(height * density)), density)
end

-- Takes ownership of an EditableImage.
function Bitmap.fromEditableImage(image: EditableImage): Bitmap
	local size = image.Size
	return wrap(size.X, size.Y, 1, { createTile(image, 0, 0, size.X, size.Y) })
end

-- Loads an image asset. Yields. The experience must have permission to edit the asset.
function Bitmap.fromAsset(assetId: string | number): Bitmap
	local uri = if type(assetId) == "number" then "rbxassetid://" .. assetId else assetId
	return Bitmap.fromEditableImage(AssetService:CreateEditableImageAsync(Content.fromUri(uri)))
end

-- Wraps width * height RGBA pixels.
function Bitmap.fromPixels(pixels: buffer, width: number, height: number): Bitmap
	local bitmap = createPixels(width, height, 1)
	bitmap:setPixels(pixels)
	return bitmap
end

-- Draws on top of the current contents.
function Bitmap.draw(self: Bitmap, callback: (canvas: Canvas.Canvas, width: number, height: number) -> ())
	local canvas = self.canvas or Canvas.new()
	self.canvas = canvas
	canvas:begin(self.width, self.height, self.scale, function(ops)
		Compositor.run(ops, self.tiles :: any)
	end)
	local ok, message = xpcall(callback :: any, debug.traceback, canvas, self.width / self.scale, self.height / self.scale)
	if not ok then
		canvas:abort()
		error(message, 0)
	end
	Compositor.run(canvas:finish(), self.tiles :: any)
	canvas:release()
	self:markChanged()
end

-- Call after writing to the tile images directly.
function Bitmap.markChanged(self: Bitmap)
	self.version += 1
	for _, tile in self.tiles do
		tile.version += 1
		tile.bled = false
	end
end

function Bitmap.clear(self: Bitmap, color: Color3?, alpha: number?)
	for _, tile in self.tiles do
		tile.image:DrawRectangle(
			Vector2.zero,
			tile.image.Size,
			color or Color3.new(),
			1 - (alpha or (if color then 1 else 0)),
			OVERWRITE
		)
	end
	self:markChanged()
end

function Bitmap.getPixels(self: Bitmap): buffer
	if #self.tiles == 1 then
		return self.tiles[1].image:ReadPixelsBuffer(Vector2.zero, Vector2.new(self.width, self.height))
	end
	local pixels = buffer.create(self.width * self.height * 4)
	for _, tile in self.tiles do
		local part = tile.image:ReadPixelsBuffer(Vector2.zero, Vector2.new(tile.width, tile.height))
		for row = 0, tile.height - 1 do
			buffer.copy(
				pixels,
				((tile.y + row) * self.width + tile.x) * 4,
				part,
				row * tile.width * 4,
				tile.width * 4
			)
		end
	end
	return pixels
end

function Bitmap.setPixels(self: Bitmap, pixels: buffer)
	for _, tile in self.tiles do
		local size = Vector2.new(tile.width, tile.height)
		if #self.tiles == 1 then
			tile.image:WritePixelsBuffer(Vector2.zero, size, pixels)
		else
			local part = buffer.create(tile.width * tile.height * 4)
			for row = 0, tile.height - 1 do
				buffer.copy(
					part,
					row * tile.width * 4,
					pixels,
					((tile.y + row) * self.width + tile.x) * 4,
					tile.width * 4
				)
			end
			tile.image:WritePixelsBuffer(Vector2.zero, size, part)
		end
	end
	self:markChanged()
end

local function stretchInto(self: Bitmap, target: Bitmap)
	local scaleX, scaleY = target.width / self.width, target.height / self.height
	for _, tile in target.tiles do
		for _, source in self.tiles do
			tile.image:DrawImageTransformed(
				Vector2.new(
					(source.x + source.width / 2) * scaleX - tile.x,
					(source.y + source.height / 2) * scaleY - tile.y
				),
				Vector2.new(scaleX, scaleY),
				0,
				source.image,
				{ CombineType = OVERWRITE }
			)
		end
	end
	target:markChanged()
end

-- New bitmap of exactly width x height pixels, filtered without aliasing.
function Bitmap.resized(self: Bitmap, width: number, height: number): Bitmap
	local current = self
	while current.width >= width * 2 and current.height >= height * 2 do
		local half = createPixels(math.max(width, math.ceil(current.width / 2)), math.max(height, math.ceil(current.height / 2)), 1)
		stretchInto(current, half)
		if current ~= self then
			current:destroy()
		end
		current = half
	end
	if current == self or current.width ~= width or current.height ~= height then
		local result = createPixels(width, height, 1)
		stretchInto(current, result)
		if current ~= self then
			current:destroy()
		end
		current = result
	end
	current.scale = self.scale * width / self.width
	return current
end

-- New bitmap of the same size with a Gaussian blur of `sigma` units.
function Bitmap.blurred(self: Bitmap, sigma: number): Bitmap
	local small, factor =
		Compositor.blurRegion(self.tiles :: any, 0, 0, self.width, self.height, sigma * self.scale)
	local size = small.Size
	local result = createPixels(self.width, self.height, self.scale)
	for _, tile in result.tiles do
		tile.image:DrawImageTransformed(
			Vector2.new(size.X * factor / 2 - tile.x, size.Y * factor / 2 - tile.y),
			Vector2.new(factor, factor),
			0,
			small,
			{ CombineType = OVERWRITE }
		)
	end
	small:Destroy()
	return result
end

-- Part of this bitmap in pixels, for sprite sheets. The copy is made once and kept.
function Bitmap.frame(self: Bitmap, x: number, y: number, width: number, height: number): Bitmap
	local frames = self.frames or {}
	self.frames = frames
	local key = string.format("%d,%d,%d,%d", x, y, width, height)
	local known = frames[key]
	if known then
		return known
	end
	local frame = createPixels(width, height, self.scale)
	for _, tile in frame.tiles do
		for _, source in self.tiles do
			tile.image:DrawImage(Vector2.new(source.x - x - tile.x, source.y - y - tile.y), source.image, OVERWRITE)
		end
	end
	frames[key] = frame
	return frame
end

-- Stops the edges of a transparent bitmap from darkening when it is scaled, rotated or moved by
-- fractions of a pixel. Canvas does this by itself for bitmaps up to 256x256 pixels; call it once
-- on larger ones after drawing them.
function Bitmap.bleed(self: Bitmap)
	for _, tile in self.tiles do
		local bled = Compositor.bleed(tile.image, 0)
		tile.image:DrawImage(Vector2.zero, bled, OVERWRITE)
		bled:Destroy()
	end
	self:markChanged()
	for _, tile in self.tiles do
		tile.bled = true
	end
end

function Bitmap.destroy(self: Bitmap)
	for _, tile in self.tiles do
		tile.image:Destroy()
	end
	table.clear(self.tiles)
	for _, frame in self.frames or {} do
		frame:destroy()
	end
	self.frames = nil
end

return Bitmap
