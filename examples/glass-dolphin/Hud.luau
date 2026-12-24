--!strict

-- The poster panel for the title and the ending, and the count of caught fish. Laid out like
-- Yermilov's 1929 cover for "Avangard": a red block on the left, heavy letters, bars that run out of it.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Inks = require("./Inks")
local Lettering = require("./Lettering")
local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))

type Canvas = Sklo.Canvas

local draw, measure = Lettering.draw, Lettering.measure
local RED, BLACK = Inks.color(Inks.POSTER.sky), Inks.color(Inks.POSTER.text)
local MARGIN = 46

local Hud = {}

-- Size of the red block, and how far the bars may reach past it.
Hud.PANEL, Hud.REACH = 470, 330
Hud.COUNT_WIDTH, Hud.COUNT_HEIGHT = 420, 110
Hud.STATS_WIDTH, Hud.STATS_HEIGHT = 420, 26

local function panel(canvas: Canvas, height: number)
	canvas:drawRect(0, 0, Hud.PANEL, height, { color = RED })
	canvas:drawRect(0, 30, Hud.PANEL, 15, { color = BLACK })
	canvas:drawRect(0, 56, Hud.PANEL, 15, { color = BLACK })
end

-- Two lines of letters filling the block. The base of the last letter runs out of the block as a bar.
local function headline(canvas: Canvas, top: string, bottom: string, y: number, size: number)
	draw(canvas, top, MARGIN, y, size, Lettering.HEAVY, BLACK)
	local below = y + size * 1.12
	local width = draw(canvas, bottom, MARGIN, below, size, Lettering.HEAVY, BLACK)
	local from = MARGIN + width - size * 0.2
	canvas:drawRect(from, below + size - 26, Hud.PANEL + Hud.REACH - from, 26, { color = BLACK })
	canvas:drawRect(Hud.PANEL, below + size + 18, Hud.REACH - 130, 26, { color = BLACK })
end

function Hud.drawTitle(canvas: Canvas, height: number)
	panel(canvas, height)
	headline(canvas, "SK", "LO", 118, 206)
	draw(canvas, "HOLD TO DIVE", MARGIN, 636, 27, Lettering.TEXT, BLACK)
	draw(canvas, "LET GO TO JUMP", MARGIN, 676, 27, Lettering.TEXT, BLACK)
end

function Hud.drawEnd(canvas: Canvas, height: number, count: number, leap: number, best: number)
	panel(canvas, height)
	local text = tostring(count)
	local size = math.min(236, 236 * (Hud.PANEL - MARGIN * 2) / measure(text, 236, Lettering.HEAVY))
	draw(canvas, text, MARGIN, 118, size, Lettering.HEAVY, BLACK)
	draw(canvas, "FISH", MARGIN, 118 + size + 26, 88, Lettering.HEAVY, BLACK)
	draw(canvas, string.format("HIGHEST JUMP %d M", leap), MARGIN, 560, 24, Lettering.TEXT, BLACK)
	draw(canvas, if count >= best then "YOUR BEST DAY YET" else string.format("BEST DAY %d", best), MARGIN, 598, 24, Lettering.TEXT, BLACK)
	draw(canvas, "HOLD TO SWIM AGAIN", MARGIN, 676, 27, Lettering.TEXT, BLACK)
end

-- `hop` lifts the little fish when one is caught, 0 to 1.
function Hud.drawCount(canvas: Canvas, count: number, hop: number, fish: Sklo.Bitmap, inks: Inks.Inks)
	local color = Inks.color(inks.text)
	local width = draw(canvas, tostring(count), 0, 24, 74, Lettering.NUMBER, color)
	canvas:drawImage(fish, width + 18, 58 - hop * 20, 70, 36, { tint = Inks.color(inks.fish) })
end

export type Stats = { mode: string, quality: number, frame: number, main: number, workers: number }

function Hud.drawStats(canvas: Canvas, stats: Stats, inks: Inks.Inks)
	local text = string.format("%s %d%%   %d FPS   DRAWING %.1f MS   SHADERS %.1f MS", string.upper(stats.mode), stats.quality * 100, math.round(1000 / math.max(stats.frame, 1)), stats.main, stats.workers)
	draw(canvas, text, Hud.STATS_WIDTH - measure(text, 11.5, Lettering.TEXT), 7, 11.5, Lettering.TEXT, Inks.color(inks.crest))
end

return Hud
