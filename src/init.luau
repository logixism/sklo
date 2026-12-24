--!strict

-- Sklo: a Skia-style 2D renderer for Roblox, built on EditableImage.
local Bitmap = require("@self/Bitmap")
local Cache = require("@self/Cache")
local Canvas = require("@self/Canvas")
local Font = require("@self/Font")
local Gradient = require("@self/Gradient")
local Node = require("@self/Node")
local Path = require("@self/Path")
local Shading = require("@self/Shading")
local Stage = require("@self/Stage")
local Surface = require("@self/Surface")

export type Bitmap = Bitmap.Bitmap
export type Canvas = Canvas.Canvas
export type Font = Font.Font
export type Gradient = Gradient.Gradient
export type GradientStop = Gradient.Stop
export type ImageOptions = Canvas.ImageOptions
export type Layer = Stage.Layer
export type LayerOptions = Canvas.LayerOptions
export type Node = Node.Node
export type Paint = Canvas.Paint
export type Path = Path.Path
export type Pointer = Node.Pointer
export type ShaderContext = Shading.Context
export type Stage = Stage.Stage
export type Surface = Surface.Surface

-- Bundled fonts are decoded the first time they are used.
local Fonts = (
	setmetatable({}, {
		__index = function(self: any, name: string)
			local module = (script :: any).Fonts:FindFirstChild(name)
			if not module then
				error(string.format("Sklo has no bundled font %q", name), 2)
			end
			local font = Font.load((require :: any)(module))
			rawset(self, name, font)
			return font
		end,
	}) :: any
) :: { InterRegular: Font.Font, InterSemiBold: Font.Font, InterDisplay: Font.Font }

return {
	Bitmap = Bitmap,
	Cache = Cache,
	Font = Font,
	Fonts = Fonts,
	Gradient = Gradient,
	Node = Node,
	Path = Path,
	Shading = Shading,
	Stage = Stage,
	Surface = Surface,
}
