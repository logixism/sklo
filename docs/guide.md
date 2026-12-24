# Guide

## What's in it

| Module | What it's for |
| --- | --- |
| `Stage` | A stack of layers with a frame loop, mouse and touch input, and automatic resolution |
| `Node` | A scene tree with transforms and `onPress`, `onMove`, `onRelease`, `onTap`, `onEnter`, `onLeave` |
| `Canvas` | The drawing itself: rectangles, ovals, arcs, lines, paths, text, images, clips, layers, backdrop blur |
| `Path` | Lines, curves and arcs. `Path.fromSVG` reads icon data |
| `Gradient` | Linear, radial, sweep and image fills |
| `Bitmap` | Pictures you paint on: sprites, sprite sheets, `blurred`, `resized` |
| `Surface` | One drawable area, if you'd rather run your own loop |
| `Shading` | Types and sampling helpers for shaders |
| `Fonts` | Inter in three cuts |
| `Cache` | The memory limit for prepared sprites |

A paint is a plain table: `color`, `alpha`, `style`, `strokeWidth`, `join`, `cap`, `dash`, `shader`, `blend`, `blur`.
Angles are in radians and go clockwise. `drawText` places the baseline, `drawParagraph` wraps text from the top.

The doc comments in `src` cover the rest.

## Layers

A stage shows layers on top of each other, and Roblox combines them on the GPU. There are three kinds:

- `stage:addLayer` gives you a canvas. It redraws every frame with `continuous = true`, otherwise when you call
  `layer:invalidate()`.
- `stage:addImage` shows a `Bitmap` without copying it. With `repeatX` or `repeatY` the picture tiles, `layer:scrollTo`
  moves it and `layer:setTint` colours it.
- `stage:addShader` runs a shader over its area.

## Keeping it fast

- Split layers by how often they change. A busy layer never makes a quiet one redraw.
- Give small things small `bounds`. A toolbar doesn't need a full-screen image.
- Let the GPU move and colour things. Scrolling, tinting, or moving a layer's `container` costs no drawing at all. The
  demo's whole skyline works this way.
- Draw big sprites with `snap = true`. Forty glows of 170 pixels took 1.1 ms instead of 6.2. The catch is that they move
  in whole pixels.
- Keep the number of different tints, sizes and opacities low. Every combination is prepared once and kept.
- If several detailed vector drawings are animated, give each its own `Bitmap` and redraw one per frame.
- Give soft shaders a `scale` of 0.3 to 0.7. If a shader is mostly flat colour, copy whole stretches of a row instead, like
  `RiverShader` in the demo does.

These are the numbers behind all that, for 1024×1024 pixels on an Apple M5:

| Work | In Luau | With Roblox's image functions |
| --- | --- | --- |
| Alpha blend | 28 ms | 4 ms |
| Translucent fill | 17 ms | 3 ms |
| Filtered image | 71 ms | 9 ms |

`--!native` doesn't rescue the Luau side, because it only applies to servers and Android.

## Resolution

`stage:setMode` decides what gives way when Sklo's own work makes frames late.

| Mode | What it lowers |
| --- | --- |
| `layered` (default) | Shaders, and any layer with `adaptive = true`. Text stays sharp |
| `adaptive` | Every layer |
| `fixed` | Nothing |

`layered` won in testing. With 400 sprites, some text and a full-screen shader, 40% resolution made the shader about five
times cheaper in both modes, and lowering the drawing as well only made it blurry.

## Timing

Shaders can only show their pixels after a frame has been rendered. So a stage with shaders updates right after
rendering, which keeps shaders and drawings in step but shows input up to a frame later. If input matters more, pass
`timing = "beforeRender"` to `Stage.new`, and the shaders will trail by a frame instead.

## What doesn't work

- Memory is limited. A desktop client allowed roughly 64 MB of editable images in testing, and phones may allow less. The
  demo shows 28 to 37 MB of them. `Sklo.Cache.budget` limits the prepared sprites, 12 MB by default.
- A shader layer is one image, so it's never larger than 1024 pixels on a side. Bigger ones get stretched.
- Above roughly 8 MB of changed images per frame, part of the screen may update a frame late.
- `drawBackdropBlur` only sees its own layer.
- `add`, `screen`, `multiply` and similar blends change what's already on that layer. Over transparent pixels they do
  nothing.

## Fonts

```sh
pip install fonttools
python tools/build_font.py Font.ttf src/Fonts/Name.luau
```

This needs Python 3.14 or newer. Use the result as `Sklo.Fonts.Name`, and check that the font's licence lets you ship it.

## Tests

They sync to `ServerStorage.UnitTest`. During a playtest, run this on the server:

```lua
require(game.ServerStorage.UnitTest.RunUnitTest)()
```

## Another example

`examples/window-cleaner` is a smaller game about cleaning a rainy window. It shows how to paint on bitmaps and how a shader
can read them while they change. To run it, point `default.project.json` at it.
