--!strict
--!native
--!optimize 2

-- Refracts the view through water. Each pixel of the `drops` image stores a surface normal in red
-- and green, thickness in blue, and coverage in alpha.
local EMPTY = 65 * 16777216

return function(context: any)
	local width: number, height: number = context.width, context.height
	local view = context.images.view
	local live = context.images.drops
	local scene: buffer, sceneWidth: number, sceneHeight: number = view.pixels, view.width, view.height
	local toSceneX, toSceneY = sceneWidth / width, sceneHeight / height
	local bend: number = context.uniforms.bend * width
	local readu8, readu32, writeu8 = buffer.readu8, buffer.readu32, buffer.writeu8

	return {
		row = function(y: number, out: buffer, at: number)
			buffer.fill(out, at, 0, width * 4)
			local drops: buffer = live.pixels
			local source = (y - live.top) * width * 4
			for x = 0, width - 1 do
				local pixel = readu32(drops, source + x * 4)
				if pixel >= EMPTY then
					local nx = (pixel % 256 - 128) / 127
					local ny = (pixel // 256 % 256 - 128) / 127
					local depth = (pixel // 65536 % 256) / 255
					local cover = (pixel // 16777216 - 64) * 2.8

					-- A drop is a lens: it shows the scene behind it upside down.
					local sx = ((x - nx * bend) * toSceneX) // 1
					local sy = ((y - ny * bend) * toSceneY) // 1
					sx = if sx < 0 then 0 elseif sx >= sceneWidth then sceneWidth - 1 else sx
					sy = if sy < 0 then 0 elseif sy >= sceneHeight then sceneHeight - 1 else sy
					local s = (sy * sceneWidth + sx) * 4

					-- Light gathers at the bottom, the rim darkens, and the top left catches a highlight.
					local rim = nx * nx + ny * ny
					local shade = 0.98 + depth * 0.34 + ny * 0.34 - rim * rim * 0.34
					local shine = -nx * 0.55 - ny * 0.8
					local light = 16 + ny * 14 + (if shine > 0.42 then (shine - 0.42) * 520 * depth else 0)
					local r = readu8(scene, s) * shade + light
					local g = readu8(scene, s + 1) * shade + light
					local b = readu8(scene, s + 2) * shade + light + 6
					local o = at + x * 4
					writeu8(out, o, if r > 255 then 255 elseif r < 0 then 0 else r)
					writeu8(out, o + 1, if g > 255 then 255 elseif g < 0 then 0 else g)
					writeu8(out, o + 2, if b > 255 then 255 elseif b < 0 then 0 else b)
					writeu8(out, o + 3, if cover > 255 then 255 else cover)
				end
			end
		end,
	}
end
