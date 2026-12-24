--!strict

-- Progress pill, toolbar, performance readout and the end-of-level card, all built from nodes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))
local Tools = require("./Tools")

local Hud = {}
Hud.__index = Hud

local rgb = Color3.fromRGB
local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new()
local INK = rgb(14, 18, 36)
local ACCENT = rgb(90, 214, 255)
local MODES = { "layered", "adaptive", "fixed" }

export type Callbacks = {
	onTool: (tool: Tools.ToolName) -> (),
	onNext: () -> (),
}

export type Hud = typeof(setmetatable(
	{} :: {
		stage: Sklo.Stage,
		layers: { Sklo.Layer },
		card: Sklo.Layer,
		cardNode: Sklo.Node,
		cardTime: number,
		-- Displayed progress eases towards `progress`.
		progress: number,
		shown: number,
		title: string,
		hint: string,
		tool: Tools.ToolName,
		selector: number,
		stats: string,
		statsTime: number,
	},
	Hud
))

local function ease(t: number): number
	-- Overshoots slightly, then settles.
	local u = math.clamp(t, 0, 1) - 1
	return 1 + 2.4 * u * u * u + 1.4 * u * u
end

local function panel(canvas: Sklo.Canvas, width: number, height: number, radius: number)
	canvas:drawRoundRect(0, 0, width, height, radius, {
		shader = Sklo.Gradient.linear(0, 0, 0, height, {
			{ offset = 0, color = rgb(48, 56, 92), alpha = 0.86 },
			{ offset = 1, color = INK, alpha = 0.86 },
		}),
	})
	canvas:drawRoundRect(0.5, 0.5, width - 1, height - 1, radius, { style = "stroke", color = WHITE, alpha = 0.22 })
end

function Hud.new(stage: Sklo.Stage, unit: () -> number, callbacks: Callbacks): Hud
	local self: Hud
	local Fonts = Sklo.Fonts

	-- Progress pill, top centre.
	local pill = Sklo.Node.new({
		draw = function(canvas)
			local u = unit()
			canvas:scale(u)
			panel(canvas, 340, 56, 28)
			canvas:drawText(self.title, 24, 24, Fonts.InterSemiBold, 14, { color = WHITE, alpha = 0.75 })
			canvas:drawText(string.format("%d%%", math.floor(self.shown * 100 + 0.5)), 318, 26, Fonts.InterDisplay, 18, { color = WHITE }, "right")
			canvas:drawRoundRect(24, 34, 294, 9, 4.5, { color = BLACK, alpha = 0.45 })
			local filled = 294 * self.shown
			if filled >= 9 then
				canvas:save()
				canvas:translate(24, 34)
				canvas:drawRoundRect(0, 0, filled, 9, 4.5, {
					shader = Sklo.Gradient.linear(0, 0, 294, 0, { { offset = 0, color = rgb(64, 146, 255) }, { offset = 1, color = rgb(120, 240, 255) } }),
				})
				canvas:restore()
			end
		end,
	})
	local pillLayer = stage:addLayer({
		name = "Progress",
		root = pill,
		continuous = true,
		bounds = function(width)
			local u = unit()
			return (width - 340 * u) / 2, 40 * u, 340 * u, 56 * u
		end,
	})

	-- Toolbar on the sill. The layer is a little larger than the buttons so they can grow.
	local bar = Sklo.Node.new()
	local slots: { { tool: Tools.ToolName, label: string } } = {
		{ tool = "spray", label = "1  Spray" },
		{ tool = "squeegee", label = "2  Squeegee" },
		{ tool = "cloth", label = "3  Cloth" },
	}
	bar:add(Sklo.Node.new({
		draw = function(canvas)
			canvas:scale(unit())
			canvas:drawRoundRect(12 + self.selector * 128, 8, 120, 88, 18, { color = ACCENT, alpha = 0.22 })
			canvas:drawRoundRect(12.75 + self.selector * 128, 8.75, 118.5, 86.5, 17, { style = "stroke", strokeWidth = 1.5, color = ACCENT, alpha = 0.9 })
		end,
	}))
	for i, slot in slots do
		local button = Sklo.Node.new({
			anchorX = 0.5,
			anchorY = 0.5,
			draw = function(canvas, node)
				canvas:scale(unit())
				canvas:drawRoundRect(0, 0, 120, 88, 18, { color = INK, alpha = 0.55 })
				canvas:save()
				canvas:translate(60, 36)
				Tools.icon(canvas, slot.tool, 58)
				canvas:restore()
				canvas:drawText(slot.label, 60, 79, Fonts.InterSemiBold, 12, { color = WHITE, alpha = if self.tool == slot.tool then 1 else 0.7 }, "center")
			end,
			onEnter = function(node)
				node.hover = true
			end,
			onLeave = function(node)
				node.hover = false
			end,
			onTap = function()
				callbacks.onTool(slot.tool)
			end,
		}) :: any
		button.index = i - 1
		button.grow = 1
		bar:add(button)
	end
	local barLayer = stage:addLayer({
		name = "Toolbar",
		root = bar,
		continuous = true,
		bounds = function(width, height)
			local u = unit()
			return (width - 400 * u) / 2, height - 106 * u, 400 * u, 104 * u
		end,
	})

	-- Performance readout. Tapping it cycles the resolution mode for comparison.
	local readout = Sklo.Node.new({
		draw = function(canvas, node)
			canvas:scale(unit())
			canvas:drawRoundRect(0, 0, 250, 46, 12, { color = INK, alpha = 0.72 })
			local lines = string.split(self.stats, "\n")
			canvas:drawText(lines[1] or "", 12, 19, Fonts.InterSemiBold, 12, { color = ACCENT })
			canvas:drawText(lines[2] or "", 12, 36, Fonts.InterRegular, 11, { color = WHITE, alpha = 0.8 })
		end,
		onTap = function()
			stage:setMode(MODES[table.find(MODES, stage.mode) :: number % #MODES + 1] :: any)
			self.statsTime = 1
		end,
	})
	local readoutLayer = stage:addLayer({
		name = "Readout",
		root = readout,
		continuous = true,
		bounds = function(width)
			local u = unit()
			return width - 296 * u, 40 * u, 250 * u, 46 * u
		end,
	})

	-- End-of-level card.
	local cardNode = Sklo.Node.new({ anchorX = 0.5, anchorY = 0.5 })
	cardNode:add(Sklo.Node.new({
		draw = function(canvas)
			canvas:scale(unit())
			canvas:drawRoundRect(24, 34, 432, 240, 30, { color = BLACK, alpha = 0.5, blur = 16 })
			canvas:save()
			canvas:translate(24, 24)
			panel(canvas, 432, 240, 30)
			canvas:restore()
			canvas:drawText("Spotless!", 240, 98, Fonts.InterDisplay, 50, { color = ACCENT, alpha = 0.55, blur = 9 }, "center")
			canvas:drawText("Spotless!", 240, 98, Fonts.InterDisplay, 50, { color = WHITE }, "center")
			canvas:drawText("Crystal clear. You can see all of " .. self.title .. ".", 240, 130, Fonts.InterRegular, 14, { color = WHITE, alpha = 0.8 }, "center")
		end,
	}))
	local nextButton = Sklo.Node.new({
		anchorX = 0.5,
		anchorY = 0.5,
		draw = function(canvas)
			canvas:scale(unit())
			canvas:drawRoundRect(0, 0, 200, 52, 26, {
				shader = Sklo.Gradient.linear(0, 0, 0, 52, { { offset = 0, color = rgb(255, 226, 92) }, { offset = 1, color = rgb(250, 170, 20) } }),
			})
			canvas:drawText("Next window", 100, 33, Fonts.InterSemiBold, 18, { color = rgb(64, 36, 0) }, "center")
		end,
		onEnter = function(node)
			node.hover = true
		end,
		onLeave = function(node)
			node.hover = false
		end,
		onTap = function()
			callbacks.onNext()
		end,
	}) :: any
	nextButton.grow = 1
	nextButton.isNext = true
	cardNode:add(nextButton)
	local card = stage:addLayer({
		name = "Card",
		root = cardNode,
		visible = false,
		continuous = true,
		bounds = function(width, height)
			local u = unit()
			return (width - 480 * u) / 2, (height - 380 * u) / 2, 480 * u, 300 * u
		end,
	})

	self = setmetatable({
		stage = stage,
		layers = { pillLayer, barLayer, readoutLayer, card },
		card = card,
		cardNode = cardNode,
		cardTime = -1,
		progress = 0,
		shown = 0,
		title = "",
		hint = "",
		tool = "spray" :: Tools.ToolName,
		selector = 0,
		stats = "",
		statsTime = 1,
	}, Hud)

	local function layout()
		local u = unit()
		for _, child in bar.children do
			if child.index then
				child.width, child.height = 120 * u, 88 * u
				child.x, child.y = (72 + child.index * 128) * u, 52 * u
			end
		end
		readout.width, readout.height = 250 * u, 46 * u
		cardNode.width, cardNode.height = 480 * u, 300 * u
		cardNode.x, cardNode.y = 240 * u, 150 * u
		nextButton.width, nextButton.height = 200 * u, 52 * u
		nextButton.x, nextButton.y = 240 * u, 200 * u
	end
	(self :: any).layout = layout
	layout()
	return self
end

function Hud.showCard(self: Hud, shown: boolean)
	self.card.visible = shown
	self.cardTime = if shown then 0 else -1
end

function Hud.update(self: Hud, dt: number)
	local blend = 1 - math.exp(-dt * 12)
	-- Snapping the tail lets settled layers stop redrawing.
	self.shown += (self.progress - self.shown) * blend
	if math.abs(self.progress - self.shown) < 0.002 then
		self.shown = self.progress
	end
	local target = if self.tool == "spray" then 0 elseif self.tool == "squeegee" then 1 else 2
	self.selector += (target - self.selector) * blend
	if math.abs(target - self.selector) < 0.004 then
		self.selector = target
	end
	for _, layer in self.layers do
		local root = layer.root
		if root then
			for _, child in root.children do
				if child.grow then
					local wanted = if child.hover then 1.06 else 1
					child.grow += (wanted - child.grow) * blend
					if math.abs(wanted - child.grow) < 0.002 then
						child.grow = wanted
					end
					child.scaleX, child.scaleY = child.grow, child.grow
				end
			end
		end
	end
	if self.cardTime >= 0 then
		self.cardTime += dt
		local size = 0.7 + 0.3 * ease(self.cardTime / 0.45)
		self.cardNode.scaleX, self.cardNode.scaleY = size, size
		self.cardNode.alpha = math.clamp(self.cardTime / 0.2, 0, 1)
	end

	self.statsTime += dt
	if self.statsTime > 0.5 then
		self.statsTime = 0
		local stage = self.stage
		local stats = stage.stats
		self.stats = string.format(
			"%s  ·  %d%% resolution  ·  %d fps\nmain %.1f ms   shaders %.1f ms   cache %.1f MB",
			stage.mode,
			stage.quality * 100,
			1000 / math.max(stats.frame, 0.1) + 0.5,
			stats.main,
			stats.workers,
			Sklo.Cache.bytes / 1e6
		)
	end
end

return Hud
