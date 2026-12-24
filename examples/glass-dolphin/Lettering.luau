--!strict

-- Block letters drawn for this demo, after the covers Vasyl Yermilov lettered by hand in 1920s Kharkiv.
-- Every letter is a few thick strokes: round outside corners, square holes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))

type Canvas = Sklo.Canvas

-- Letters are 10 high. `l`, `c`, `r` are the left, middle and right stroke centres, `t`, `m`, `b` the
-- top, middle and bottom ones, and `w` is the full width. `h` is how far short hooks reach.
type Guide = { l: number, c: number, r: number, t: number, m: number, b: number, w: number, h: number }
type Glyph = { width: number, draw: (g: Guide) -> { { number } } }

local function loop(g: Guide): { number }
	-- Starts mid-stroke, so the closing seam is not on a corner.
	return { g.c, g.t, g.r, g.t, g.r, g.b, g.l, g.b, g.l, g.t, g.c, g.t }
end

local GLYPHS: { [string]: Glyph } = {
	A = { width = 1, draw = function(g) return { { g.l, 10, g.l, g.t, g.r, g.t, g.r, 10 }, { g.l, g.m + 0.6, g.r, g.m + 0.6 } } end },
	B = { width = 1, draw = function(g) return { { g.l, 0, g.l, 10 }, { g.l, g.t, g.r, g.t, g.r, g.b, g.l, g.b }, { g.l, g.m, g.r, g.m } } end },
	C = { width = 1, draw = function(g) return { { g.r, g.t + g.h, g.r, g.t, g.l, g.t, g.l, g.b, g.r, g.b, g.r, g.b - g.h } } end },
	D = { width = 1, draw = function(g) return { { g.l, 0, g.l, 10 }, { g.l, g.t, g.r, g.t, g.r, g.b, g.l, g.b } } end },
	E = { width = 0.92, draw = function(g) return { { g.w, g.t, g.l, g.t, g.l, g.b, g.w, g.b }, { g.l, g.m, g.w - 0.6, g.m } } end },
	F = { width = 0.9, draw = function(g) return { { g.w, g.t, g.l, g.t, g.l, 10 }, { g.l, g.m, g.w - 0.6, g.m } } end },
	G = { width = 1, draw = function(g) return { { g.r, g.t + g.h, g.r, g.t, g.l, g.t, g.l, g.b, g.r, g.b, g.r, g.m, g.c, g.m } } end },
	H = { width = 1, draw = function(g) return { { g.l, 0, g.l, 10 }, { g.r, 0, g.r, 10 }, { g.l, g.m, g.r, g.m } } end },
	I = { width = 0, draw = function(g) return { { g.l, 0, g.l, 10 } } end },
	J = { width = 0.9, draw = function(g) return { { g.r, 0, g.r, g.b, g.l, g.b, g.l, g.b - g.h } } end },
	K = { width = 1.04, draw = function(g) return { { g.l, 0, g.l, 10 }, { g.r, 0, g.r, g.t + 0.5, g.c - 0.4, g.m, g.r, g.b - 0.5, g.r, 10 }, { g.l, g.m, g.c - 0.4, g.m } } end },
	L = { width = 0.9, draw = function(g) return { { g.l, 0, g.l, g.b, g.w, g.b } } end },
	M = { width = 1.42, draw = function(g) return { { g.l, 10, g.l, g.t, g.r, g.t, g.r, 10 }, { g.c, g.t, g.c, 10 } } end },
	N = { width = 1.06, draw = function(g) return { { g.l, 10, g.l, 0 }, { g.r, 10, g.r, 0 }, { g.l, g.t, g.r, g.b } } end },
	O = { width = 1, draw = function(g) return { loop(g) } end },
	P = { width = 1, draw = function(g) return { { g.l, 10, g.l, g.t, g.r, g.t, g.r, g.m + 0.6, g.l, g.m + 0.6 } } end },
	Q = { width = 1, draw = function(g) return { loop(g), { g.c, g.m + 1, g.c, 11 } } end },
	R = { width = 1, draw = function(g) return { { g.l, 10, g.l, g.t, g.r, g.t, g.r, g.m, g.l, g.m }, { g.c, g.m, g.r, g.m + 1.2, g.r, 10 } } end },
	S = { width = 1, draw = function(g) return { { g.r, g.t + g.h, g.r, g.t, g.l, g.t, g.l, g.m, g.r, g.m, g.r, g.b, g.l, g.b, g.l, g.b - g.h } } end },
	T = { width = 0.96, draw = function(g) return { { 0, g.t, g.w, g.t }, { g.c, g.t, g.c, 10 } } end },
	U = { width = 1, draw = function(g) return { { g.l, 0, g.l, g.b, g.r, g.b, g.r, 0 } } end },
	V = { width = 1, draw = function(g) return { { g.l, 0, g.l, g.m, g.c, 9.2, g.r, g.m, g.r, 0 } } end },
	W = { width = 1.42, draw = function(g) return { { g.l, 0, g.l, g.b, g.r, g.b, g.r, 0 }, { g.c, 0, g.c, g.b } } end },
	X = { width = 1, draw = function(g) return { { g.l, 0, g.l, g.t + 1, g.r, g.b - 1, g.r, 10 }, { g.r, 0, g.r, g.t + 1, g.l, g.b - 1, g.l, 10 } } end },
	Y = { width = 1, draw = function(g) return { { g.l, 0, g.l, g.m, g.r, g.m, g.r, 0 }, { g.c, g.m, g.c, 10 } } end },
	Z = { width = 1, draw = function(g) return { { 0, g.t, g.r, g.t, g.r, g.t + 1, g.l, g.b - 1, g.l, g.b, g.w, g.b } } end },
	["0"] = { width = 1, draw = function(g) return { loop(g) } end },
	["1"] = { width = 0.55, draw = function(g) return { { 0, g.t, g.r, g.t, g.r, 10 } } end },
	["2"] = { width = 1, draw = function(g) return { { 0, g.t, g.r, g.t, g.r, g.m, g.l, g.m, g.l, g.b, g.w, g.b } } end },
	["3"] = { width = 1, draw = function(g) return { { 0, g.t, g.r, g.t, g.r, g.b, 0, g.b }, { g.c - 0.8, g.m, g.r, g.m } } end },
	["4"] = { width = 1, draw = function(g) return { { g.l, 0, g.l, g.m + 0.8, g.r, g.m + 0.8 }, { g.r, 0, g.r, 10 } } end },
	["5"] = { width = 1, draw = function(g) return { { g.w, g.t, g.l, g.t, g.l, g.m, g.r, g.m, g.r, g.b, 0, g.b } } end },
	["6"] = { width = 1, draw = function(g) return { { g.w - 0.4, g.t, g.l, g.t, g.l, g.b, g.r, g.b, g.r, g.m, g.l, g.m } } end },
	["7"] = { width = 0.96, draw = function(g) return { { 0, g.t, g.r, g.t, g.r, g.t + 1.2, g.c - 0.4, g.m + 1, g.c - 0.4, 10 } } end },
	["8"] = { width = 1, draw = function(g) return { loop(g), { g.l, g.m, g.r, g.m } } end },
	["9"] = { width = 1, draw = function(g) return { { 0.4, g.b, g.r, g.b, g.r, g.t, g.l, g.t, g.l, g.m, g.r, g.m } } end },
	["."] = { width = 0, draw = function(g) return { { g.l, 10 - g.t * 2, g.l, 10 } } end },
	["-"] = { width = 0.6, draw = function(g) return { { 0, g.m, g.w, g.m } } end },
	["%"] = { width = 1.1, draw = function(g) return { { g.r, 0, g.l, 10 }, { 0, g.t, g.t * 2, g.t }, { g.w - g.t * 2, g.b, g.w, g.b } } end },
}

-- `stroke` is the thickness of the letters and `width` their width, both for a height of 10.
export type Style = { stroke: number, width: number, gap: number, space: number }

local Lettering = {}

Lettering.HEAVY = { stroke = 2.6, width = 8.6, gap = 0.9, space = 4 } :: Style
Lettering.NUMBER = { stroke = 2.7, width = 7.2, gap = 1.1, space = 3 } :: Style
Lettering.TEXT = { stroke = 1.95, width = 6.2, gap = 1.35, space = 3.4 } :: Style

local cache: { [Style]: { [string]: { path: Sklo.Path, width: number } } } = {}

local function build(text: string, style: Style): { path: Sklo.Path, width: number }
	local path = Sklo.Path.new()
	local half = style.stroke / 2
	local x = 0
	for i = 1, #text do
		local letter = string.sub(text, i, i)
		if letter == " " then
			x += style.space - style.gap
			continue
		end
		local glyph = GLYPHS[letter]
		if not glyph then
			error(string.format("There is no letter %q", letter), 3)
		end
		local w = math.max(style.stroke, style.width * glyph.width)
		local lines = glyph.draw({
			l = half,
			c = w / 2,
			r = w - half,
			t = half,
			m = 5,
			b = 10 - half,
			w = w,
			-- Thick letters have no room for hooks, so theirs end flush with the bar.
			h = half + math.max((10 - style.stroke * 3) / 2 - 1.2, 0) * 0.55,
		})
		for _, line in lines do
			path:moveTo(x + line[1], line[2])
			for at = 3, #line, 2 do
				path:lineTo(x + line[at], line[at + 1])
			end
		end
		x += w + style.gap
	end
	return { path = path, width = math.max(x - style.gap, 0) }
end

local function layout(text: string, style: Style): { path: Sklo.Path, width: number }
	local known = cache[style]
	if not known then
		known = {}
		cache[style] = known
	end
	local result = known[text]
	if not result then
		result = build(text, style)
		known[text] = result
	end
	return result
end

function Lettering.measure(text: string, height: number, style: Style): number
	return layout(text, style).width * height / 10
end

-- Draws capitals with their top-left corner at (x, y). Returns the width.
function Lettering.draw(canvas: Canvas, text: string, x: number, y: number, height: number, style: Style, color: Color3): number
	local result = layout(text, style)
	canvas:save()
	canvas:translate(x, y)
	canvas:scale(height / 10)
	canvas:drawPath(result.path, { style = "stroke", strokeWidth = style.stroke, join = "round", color = color })
	canvas:restore()
	return result.width * height / 10
end

return Lettering
