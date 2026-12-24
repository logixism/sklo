--!strict
--!native
--!optimize 2

-- Runs shader modules inside an Actor. ShaderPool clones this script once per worker; as a plain
-- LocalScript in ReplicatedStorage the original never runs.
local actor = script:GetActor()
if not actor then
	return
end

type Program = {
	factory: (any) -> any,
	images: { [string]: any },
	-- One output buffer per strip, kept between frames. All shaders run before any is written to
	-- its image, so they cannot share these.
	strips: { buffer },
}

local programs: { [number]: Program } = {}

actor:BindToMessage("load", function(id: number, module: ModuleScript)
	programs[id] = { factory = (require :: any)(module), images = {}, strips = {} }
end)

actor:BindToMessage("unload", function(id: number)
	programs[id] = nil
end)

actor:BindToMessage("image", function(id: number, name: string, pixels: buffer, width: number, height: number)
	local program = programs[id]
	if program then
		program.images[name] = { pixels = pixels, width = width, height = height }
	end
end)

local function shadePixels(shader: (number, number) -> (number, number, number, number), out: buffer, width: number, top: number, rows: number)
	local writeu8, writeu32 = buffer.writeu8, buffer.writeu32
	local at = 0
	for y = top, top + rows - 1 do
		for x = 0, width - 1 do
			local r, g, b, a = shader(x, y)
			if a <= 0 then
				writeu32(out, at, 0)
			else
				writeu8(out, at, r)
				writeu8(out, at + 1, g)
				writeu8(out, at + 2, b)
				writeu8(out, at + 3, a)
			end
			at += 4
		end
	end
end

actor:BindToMessageParallel(
	"shade",
	function(
		id: number,
		label: ImageLabel,
		live: { [string]: ImageLabel },
		uniforms: any,
		width: number,
		height: number,
		first: number,
		stride: number,
		stripRows: number,
		done: BindableEvent
	)
		local program = programs[id]
		if not program then
			return
		end
		local started = os.clock()
		local size = Vector2.new(width, height)
		local sources: { [string]: EditableImage } = {}
		for name, holder in live do
			local source = holder.ImageContent.Object :: EditableImage?
			if not source or source.Size ~= size then
				return
			end
			sources[name] = source
			program.images[name] = { width = width, height = 0, top = 0 }
		end
		local shader = program.factory({ uniforms = uniforms, images = program.images, width = width, height = height })
		local outputs = program.strips
		local strips = 0
		for top = first, height - 1, stride do
			strips += 1
			local rows = math.min(stripRows, height - top)
			local bytes = width * rows * 4
			local out = outputs[strips]
			if not out or buffer.len(out) ~= bytes then
				out = buffer.create(bytes)
				outputs[strips] = out
			end
			-- Live images match the output size, so only the rows of this strip are read.
			for name, source in sources do
				local image = program.images[name]
				image.pixels = source:ReadPixelsBuffer(Vector2.new(0, top), Vector2.new(width, rows))
				image.height, image.top = rows, top
			end
			if type(shader) == "function" then
				shadePixels(shader, out, width, top, rows)
			else
				for y = top, top + rows - 1 do
					shader.row(y, out, (y - top) * width * 4)
				end
			end
		end
		local elapsed = os.clock() - started

		task.synchronize()
		local image = label.ImageContent.Object :: EditableImage?
		-- The layer may have been resized or destroyed since this was queued.
		if image and image.Size == size then
			for strip = 1, strips do
				local top = first + (strip - 1) * stride
				image:WritePixelsBuffer(Vector2.new(0, top), Vector2.new(width, math.min(stripRows, height - top)), outputs[strip])
			end
		end
		done:Fire(first // stripRows + 1, elapsed)
	end
)

actor:SetAttribute("Ready", true)
