--!strict
--!optimize 2

-- Shared set of Actors that evaluate shaders in parallel. Each takes several thin strips spread over
-- the whole height, so a shader that is expensive in one area still keeps every worker busy.
local Players = game:GetService("Players")

local WORKERS = 8
local STRIPS = 4

local ShaderPool = {
	-- Shader time of the busiest worker in the most recent frame, in seconds.
	elapsed = 0,
}

local actors: { Actor } = {}
local done: BindableEvent? = nil
local ready = false
local nextProgram = 0
local workerElapsed: { number } = table.create(WORKERS, 0)

local function start()
	if done then
		return
	end
	local event = Instance.new("BindableEvent")
	done = event
	event.Event:Connect(function(worker: number, elapsed: number)
		workerElapsed[worker] += elapsed
	end)
	local folder = Instance.new("Folder")
	folder.Name = "SkloWorkers"
	for i = 1, WORKERS do
		local actor = Instance.new("Actor")
		actor.Name = "Worker" .. i
		local worker = (script.Parent :: any).Worker:Clone()
		worker.Parent = actor
		actor.Parent = folder
		actors[i] = actor
	end
	folder.Parent = (Players.LocalPlayer :: any):WaitForChild("PlayerScripts")
end

function ShaderPool.isReady(): boolean
	if not ready then
		for _, actor in actors do
			if not actor:GetAttribute("Ready") then
				return false
			end
		end
		ready = #actors > 0
	end
	return ready
end

-- Loads a shader module in every worker and returns its id. Yields until the workers are running.
function ShaderPool.load(module: ModuleScript): number
	start()
	while not ShaderPool.isReady() do
		task.wait()
	end
	nextProgram += 1
	for _, actor in actors do
		actor:SendMessage("load", nextProgram, module)
	end
	return nextProgram
end

function ShaderPool.unload(id: number)
	for _, actor in actors do
		actor:SendMessage("unload", id)
	end
end

function ShaderPool.setImage(id: number, name: string, pixels: buffer, width: number, height: number)
	for _, actor in actors do
		actor:SendMessage("image", id, name, pixels, width, height)
	end
end

-- Workers write straight into the label's image later in the same frame.
function ShaderPool.dispatch(
	id: number,
	label: ImageLabel,
	live: { [string]: ImageLabel },
	uniforms: any,
	width: number,
	height: number
)
	local stripRows = math.ceil(height / (#actors * STRIPS))
	local stride = stripRows * #actors
	for i, actor in actors do
		local first = (i - 1) * stripRows
		if first < height then
			actor:SendMessage("shade", id, label, live, uniforms, width, height, first, stride, stripRows, done)
		end
	end
end

function ShaderPool.step()
	ShaderPool.elapsed = math.max(table.unpack(workerElapsed))
	table.clear(workerElapsed)
	for i = 1, WORKERS do
		workerElapsed[i] = 0
	end
end

return ShaderPool
