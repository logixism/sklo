--!strict
--!optimize 2

-- Owns every EditableImage Sklo creates: allocation, budget handling and LRU eviction.
--
-- Drawings are recorded first and composited later, so a sprite must survive until the recording
-- that refers to it has been flushed. Textures marked `scratch` are used up immediately and can
-- be dropped at any moment, which keeps large drawings within a device's small editable budget.
local AssetService = game:GetService("AssetService")
local RunService = game:GetService("RunService")

export type Texture = {
	image: EditableImage,
	width: number,
	height: number,
	-- Offset from the device-space anchor to the texture's top-left pixel.
	originX: number,
	originY: number,
	id: number,
	version: number,
	-- Frame of last use, for eviction order.
	used: number,
	-- Recording that last referred to this texture; 0 for scratch.
	recording: number,
}

local IDLE_FRAMES = 600
local SWEEP_INTERVAL = 30

local Cache = {
	-- Bytes of cached masks and sprites to keep. Surfaces and bitmaps are not counted.
	budget = 12 * 1024 * 1024,
	bytes = 0,
	frame = 0,
}

local entries: { [number]: Texture } = {}
local nextId = 0
local stepping = false

local recordingCount = 0
-- Open recordings, oldest first, and the bytes of new sprites each one refers to.
local open: { number } = {}
local openBytes: { number } = {}

-- Drops unpinned textures idle for more than `maxIdle` frames, oldest first, until at most
-- `targetBytes` remain.
local function evict(maxIdle: number, targetBytes: number)
	local oldest = open[1] or math.huge
	local stale: { { key: number, used: number } } = {}
	for key, texture in entries do
		if texture.recording < oldest and Cache.frame - texture.used > maxIdle then
			table.insert(stale, { key = key, used = texture.used })
		end
	end
	table.sort(stale, function(a: { key: number, used: number }, b: { key: number, used: number }): boolean
		return a.used < b.used
	end)
	for _, item in stale do
		if Cache.bytes <= targetBytes then
			break
		end
		local texture = entries[item.key]
		entries[item.key] = nil
		Cache.bytes -= texture.width * texture.height * 4
		texture.image:Destroy()
	end
end

local function step()
	Cache.frame += 1
	if Cache.bytes > Cache.budget then
		-- Freeing extra headroom keeps a steady stream of new sprites from sweeping every frame.
		evict(1, Cache.budget * 0.75)
	elseif Cache.frame % SWEEP_INTERVAL == 0 then
		evict(IDLE_FRAMES, 0)
	end
end

local function tryCreate(size: Vector2): EditableImage?
	local ok, image = pcall(AssetService.CreateEditableImage, AssetService, { Size = size })
	return if ok then image else nil
end

-- Returns a transparent image, or nil when the device's editable memory is exhausted.
function Cache.tryCreateImage(width: number, height: number): EditableImage?
	local size = Vector2.new(width, height)
	local image = tryCreate(size)
	if not image and next(entries) ~= nil then
		evict(-1, Cache.bytes - width * height * 8)
		image = tryCreate(size)
		if not image then
			evict(-1, 0)
			image = tryCreate(size)
		end
	end
	return image
end

function Cache.createImage(width: number, height: number): EditableImage
	local image = Cache.tryCreateImage(width, height)
	if not image then
		error(
			string.format(
				"Sklo could not create a %dx%d EditableImage. Either the device's editable memory is full, or "
					.. '"Allow Mesh / Image APIs" is off in Experience Settings > Security.',
				width,
				height
			),
			0
		)
	end
	return image
end

-- Recordings ------------------------------------------------------------------------------------

-- Call before recording; sprites used from here on stay alive until closeRecording().
function Cache.openRecording()
	recordingCount += 1
	table.insert(open, recordingCount)
	table.insert(openBytes, 0)
end

function Cache.closeRecording()
	table.remove(open)
	table.remove(openBytes)
end

-- Call after flushing part of a recording: sprites used so far may be evicted again.
function Cache.renewRecording()
	recordingCount += 1
	open[#open] = recordingCount
	openBytes[#openBytes] = 0
end

-- Bytes of new sprites the innermost recording is keeping alive.
function Cache.recordingBytes(): number
	return openBytes[#openBytes] or 0
end

-- Textures --------------------------------------------------------------------------------------

function Cache.texture(image: EditableImage, width: number, height: number, originX: number, originY: number): Texture
	nextId += 1
	return {
		image = image,
		width = width,
		height = height,
		originX = originX,
		originY = originY,
		id = nextId,
		version = 0,
		used = Cache.frame,
		recording = 0,
	}
end

function Cache.nextId(): number
	nextId += 1
	return nextId
end

-- Pass `scratch` when the texture is consumed before any other image is created.
function Cache.get(key: number, scratch: boolean?): Texture?
	local texture = entries[key]
	if texture then
		texture.used = Cache.frame
		if not scratch then
			texture.recording = recordingCount
		end
	end
	return texture
end

function Cache.put(
	key: number,
	image: EditableImage,
	width: number,
	height: number,
	originX: number,
	originY: number,
	scratch: boolean?
): Texture
	if not stepping then
		stepping = true
		RunService.Heartbeat:Connect(step)
	end
	local texture = Cache.texture(image, width, height, originX, originY)
	entries[key] = texture
	local bytes = width * height * 4
	Cache.bytes += bytes
	if not scratch then
		texture.recording = recordingCount
		if #openBytes > 0 then
			openBytes[#openBytes] += bytes
		end
	end
	return texture
end

-- Drops every cached sprite that is not part of an open recording. They are rebuilt on demand.
function Cache.clear()
	evict(-1, 0)
end

return Cache
