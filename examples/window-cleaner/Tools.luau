--!strict

-- Vector artwork for the three tools. Each is drawn around its working point at (0, 0).
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))

export type ToolName = "spray" | "squeegee" | "cloth"

local Tools = {}

local rgb = Color3.fromRGB
local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new()

local function across(x0: number, x1: number, a: Color3, b: Color3, c: Color3): Sklo.Gradient
	return Sklo.Gradient.linear(x0, 0, x1, 0, {
		{ offset = 0, color = a },
		{ offset = 0.35, color = b },
		{ offset = 1, color = c },
	})
end

-- Blade centred on the origin, handle hanging below.
function Tools.squeegee(canvas: Sklo.Canvas, length: number)
	canvas:drawRoundRect(-length / 2, 2, length, 14, 5, { color = BLACK, alpha = 0.35, blur = 5 })
	canvas:drawPath(
		Sklo.Path.new():moveTo(-9, 14):lineTo(9, 14):lineTo(7, 44):lineTo(-7, 44):close(),
		{ shader = across(-9, 9, rgb(150, 158, 170), rgb(236, 240, 246), rgb(120, 128, 142)) }
	)
	canvas:drawRoundRect(-12, 40, 24, 84, 11, { shader = across(-12, 12, rgb(196, 122, 0), rgb(255, 214, 64), rgb(206, 132, 0)) })
	for i = 0, 4 do
		canvas:drawRoundRect(-8, 58 + i * 12, 16, 4, 2, { color = BLACK, alpha = 0.18 })
	end
	canvas:drawRoundRect(-length / 2 - 3, 4, length + 6, 13, 5, {
		shader = Sklo.Gradient.linear(0, 4, 0, 17, {
			{ offset = 0, color = rgb(246, 248, 252) },
			{ offset = 0.45, color = rgb(186, 194, 206) },
			{ offset = 1, color = rgb(112, 120, 136) },
		}),
	})
	canvas:drawRoundRect(-length / 2, -4, length, 9, 2, { color = rgb(38, 40, 50) })
	canvas:drawRect(-length / 2 + 2, -3, length - 4, 1.5, { color = WHITE, alpha = 0.3 })
end

-- Nozzle at the origin, bottle to the lower right.
function Tools.spray(canvas: Sklo.Canvas)
	local bottle = Sklo.Path.fromSVG("M22 34 C22 26 50 26 50 34 C52 48 66 50 66 72 L66 128 Q66 138 56 138 L16 138 Q6 138 6 128 L6 72 C6 50 20 48 22 34 Z")
	canvas:drawPath(bottle, { color = BLACK, alpha = 0.35, blur = 7 })
	canvas:drawPath(bottle, { shader = across(6, 66, rgb(60, 150, 226), rgb(168, 220, 255), rgb(44, 116, 196)) })
	canvas:save()
	canvas:clipPath(bottle)
	canvas:drawRect(0, 84, 80, 60, { color = rgb(24, 104, 196), alpha = 0.55 })
	canvas:drawRoundRect(12, 44, 7, 84, 3.5, { color = WHITE, alpha = 0.5 })
	canvas:restore()
	canvas:drawRoundRect(12, 78, 48, 36, 5, { color = rgb(255, 214, 56) })
	canvas:drawText("SKLO", 36, 101, Sklo.Fonts.InterDisplay, 15, { color = rgb(0, 74, 150) }, "center")
	canvas:drawRoundRect(24, 20, 24, 15, 4, { shader = across(24, 48, rgb(206, 42, 48), rgb(255, 106, 100), rgb(168, 26, 36)) })
	canvas:drawPath(
		Sklo.Path.fromSVG("M2 -5 L10 -8 L46 -10 Q58 -9 60 4 L58 20 L16 20 L18 8 L2 6 Z"),
		{ shader = Sklo.Gradient.linear(0, -10, 0, 20, { { offset = 0, color = rgb(255, 112, 104) }, { offset = 1, color = rgb(184, 30, 40) } }) }
	)
	canvas:drawPath(Sklo.Path.fromSVG("M20 20 Q8 26 12 42"), { style = "stroke", strokeWidth = 6, cap = "round", color = rgb(196, 36, 44) })
	canvas:drawRoundRect(-3, -4, 7, 9, 2, { color = rgb(245, 246, 250) })
end

-- Folded microfibre cloth centred on the origin.
function Tools.cloth(canvas: Sklo.Canvas, radius: number)
	local cloth = Sklo.Path.new()
	for i = 0, 10 do
		local angle = i / 11 * math.pi * 2
		local reach = radius * (1.02 + 0.12 * math.sin(i * 2.7) + 0.06 * math.cos(i * 4.1))
		local nextAngle = (i + 1) / 11 * math.pi * 2
		local nextReach = radius * (1.02 + 0.12 * math.sin((i + 1) % 11 * 2.7) + 0.06 * math.cos((i + 1) % 11 * 4.1))
		if i == 0 then
			cloth:moveTo(math.cos(angle) * reach, math.sin(angle) * reach)
		end
		local middle = (angle + nextAngle) / 2
		cloth:quadTo(
			math.cos(middle) * (reach + nextReach) * 0.56,
			math.sin(middle) * (reach + nextReach) * 0.56,
			math.cos(nextAngle) * nextReach,
			math.sin(nextAngle) * nextReach
		)
	end
	cloth:close()
	canvas:drawPath(cloth, { color = BLACK, alpha = 0.35, blur = 6 })
	canvas:drawPath(cloth, {
		shader = Sklo.Gradient.radial(-radius * 0.3, -radius * 0.35, radius * 1.6, {
			{ offset = 0, color = rgb(255, 232, 120) },
			{ offset = 0.6, color = rgb(246, 178, 50) },
			{ offset = 1, color = rgb(190, 110, 20) },
		}),
	})
	for _, fold in { { -0.7, -0.2, -0.1, 0.25, 0.6, -0.15 }, { -0.5, 0.45, 0, 0.15, 0.55, 0.5 }, { -0.35, -0.65, 0.1, -0.35, 0.65, -0.5 } } do
		canvas:drawPath(
			Sklo.Path.new():moveTo(fold[1] * radius, fold[2] * radius):quadTo(fold[3] * radius, fold[4] * radius, fold[5] * radius, fold[6] * radius),
			{ style = "stroke", strokeWidth = radius * 0.07, cap = "round", color = rgb(160, 88, 10), alpha = 0.5 }
		)
	end
end

-- Draws a tool scaled to fit a square icon of the given size, centred on the origin.
function Tools.icon(canvas: Sklo.Canvas, tool: ToolName, size: number)
	canvas:save()
	if tool == "spray" then
		canvas:scale(size / 160)
		canvas:translate(-34, -64)
		Tools.spray(canvas)
	elseif tool == "squeegee" then
		canvas:scale(size / 150)
		canvas:rotate(0.5)
		canvas:translate(0, -56)
		Tools.squeegee(canvas, 116)
	else
		canvas:scale(size / 92)
		Tools.cloth(canvas, 34)
	end
	canvas:restore()
end

return Tools
