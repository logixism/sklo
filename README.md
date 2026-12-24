# Sklo

A 2D renderer for Roblox. Draw shapes, text, sprites and shaders in Luau, for games and interfaces.

<img src="docs/demo.webp" width="760" alt="A glass dolphin leaps out of a river through Kharkiv, eating red fish. The whole picture is flat colour, and it changes from morning to noon, rain, evening and night at a hard vertical edge that sweeps across the screen.">

This is the demo that comes with it. There isn't a single uploaded image in there, all of it is drawn while you play.

We'll keep this brief.

Sklo (скло, Ukrainian for glass) began with a question: how much can you draw with `EditableImage` before Roblox falls over?

It sounds straightforward. You get a buffer of pixels, so you fill in the pixels. Then you blend one 1024×1024 image over another in Luau, and that alone takes 28 ms on an M5. You had 16.

So Sklo lets Luau do as little as possible. It works out the shape of a thing once and remembers it. The colouring, blending and blurring go to Roblox's own image functions, which do that same blend in 4 ms. Anything that really has to be calculated pixel by pixel runs as a shader, spread over your CPU cores.

That's enough for gradients, blur, clipping, SVG paths, sprites, and vector text in Latin and Cyrillic, at whatever size the window happens to be.

## Try the demo

You need [Rojo](https://rojo.space) and Roblox Studio.

```sh
git clone https://github.com/logixism/sklo
cd sklo
rojo build -o sklo.rbxl
```

Open `sklo.rbxl` and press Play. Hold the mouse, a finger or Space to dive, let go to jump, and eat fish until the day is over.

<img src="docs/kharkiv.png" width="760" alt="The dolphin crosses from a grey, rainy print of the city into a red evening one, with Derzhprom in front of a large yellow sun.">

The river is the Lopan, which runs through Kharkiv and isn't known for its dolphins. On the way you pass Derzhprom, the House with the Spire, both cathedrals, the Mirror Stream and the ferris wheel in Central Park. The TV tower is drawn whole. The real one was partly destroyed by a Russian strike in April 2024.

The look comes from [Vasyl Yermilov](https://en.wikipedia.org/wiki/Vasyl_Yermylov), who designed magazine covers in Kharkiv in the 1920s. Printers there didn't have the letters he wanted, so he drew his own. The game has its own too, built from a handful of thick strokes.

## Use it in your game

Copy `src` into your project as `Sklo`. With Rojo or Argon that's one entry in your project file:

```json
"ReplicatedStorage": {
  "Sklo": { "$path": "sklo/src" }
}
```

Then draw a button that counts its clicks:

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Sklo = require(ReplicatedStorage:WaitForChild("Sklo"))

local stage = Sklo.Stage.new()
local clicks = 0

local root = Sklo.Node.new()
root:add(Sklo.Node.new({
	x = 60,
	y = 120,
	width = 260,
	height = 72,
	draw = function(canvas, node)
		canvas:drawRect(8, 8, node.width, node.height, { color = Color3.fromRGB(24, 22, 24) })
		canvas:drawRect(0, 0, node.width, node.height, { color = Color3.fromRGB(230, 66, 38) })
		canvas:drawText("Clicked " .. clicks, 24, 46, Sklo.Fonts.InterDisplay, 28, { color = Color3.new(1, 1, 1) })
	end,
	onTap = function()
		clicks += 1
	end,
}))

stage:addLayer({ root = root, continuous = true })
stage:start()
```

A shader is a ModuleScript that returns a function. It gets a pixel and gives back a colour:

```lua
-- Plasma
return function(context)
	local time, width, height = context.uniforms.time, context.width, context.height
	return function(x, y)
		local v = math.sin(x / width * 9 + time) + math.sin(y / height * 7 - time)
		return 200 + v * 25, 90 + v * 40, 40, 255 -- red, green, blue, alpha
	end
end
```

```lua
stage:addShader({ module = script.Plasma, scale = 0.4 })
```

Everything else is in [the guide](docs/guide.md): what each module does, how to keep things fast, and what doesn't work.

## Before you publish a game with it

Roblox turns `EditableImage` off in published games until you allow it. In Studio it's under **Experience Settings > Security > Allow Mesh / Image APIs**, and the owner of the experience has to be ID-verified.

And about performance. The demo runs at about 60 fps in Studio on an M5, with around 2 ms of drawing and 4 to 5 ms of shaders per frame. The renderer has 27 tests, and the demo works at phone size in the device simulator. But the simulator borrows your computer's processor, so none of that says much about a real phone. Nobody has tried one yet. If frames run late, Sklo lowers the resolution of its shaders by itself, and we'll see how far that gets us.

If something looks wrong or runs badly, [open an issue](https://github.com/logixism/sklo/issues). A screenshot, your device and the size of your window are usually enough.

## Credits

Sklo is under the [MIT licence](LICENSE). The bundled [Inter](https://github.com/rsms/inter) fonts have their own, the [SIL Open Font License](src/Fonts/OFL.txt). The way you draw things is borrowed from [Skia](https://skia.org), though none of its code is in here.

Thanks for stopping by. Say hi to the dolphin :)
