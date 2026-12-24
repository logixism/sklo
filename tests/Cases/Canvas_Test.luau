-- Pixel-level behaviour of the canvas, read back from real bitmaps.
return function(t)
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local Sklo = require(ReplicatedStorage.Sklo)
	local expect = t.expect

	local RED, BLUE, WHITE = Color3.new(1, 0, 0), Color3.new(0, 0, 1), Color3.new(1, 1, 1)

	local function draw(width, height, callback)
		local bitmap = Sklo.Bitmap.new(width, height)
		bitmap:draw(callback)
		return bitmap
	end

	local function pixel(bitmap, x, y)
		local at = (y * bitmap.width + x) * 4
		local pixels = bitmap:getPixels()
		return buffer.readu8(pixels, at),
			buffer.readu8(pixels, at + 1),
			buffer.readu8(pixels, at + 2),
			buffer.readu8(pixels, at + 3)
	end

	local function alphaSum(bitmap)
		local pixels, total = bitmap:getPixels(), 0
		for at = 3, buffer.len(pixels) - 1, 4 do
			total += buffer.readu8(pixels, at)
		end
		return total / 255
	end

	t.test("half-transparent paint blends over an opaque background", function()
		local r, _, b, a = pixel(
			draw(8, 8, function(canvas)
				canvas:drawRect(0, 0, 8, 8, { color = BLUE })
				canvas:drawRect(0, 0, 8, 8, { color = RED, alpha = 0.5 })
			end),
			4,
			4
		)
		expect.near(r, 128, 2)
		expect.near(b, 128, 2)
		expect.equal(a, 255)
	end)

	-- Large rectangles are assembled from slices, small ones are one sprite; both must agree.
	t.test("sliced rounded rectangles cover the same area as whole ones", function()
		local function area(width, height)
			local expected = width * height - (4 - math.pi) * 144
			local solid = alphaSum(draw(width + 8, height + 8, function(canvas)
				canvas:drawRoundRect(3.25, 3.5, width, height, 12, { color = RED })
			end))
			expect.near(solid, expected, expected * 0.002 + 1)
		end
		area(60, 40)
		area(300, 200)
	end)

	t.test("translucent sliced rectangles have no seams", function()
		local bitmap = draw(220, 160, function(canvas)
			canvas:drawRoundRect(5, 5, 210, 150, 14, { color = RED, alpha = 0.5 })
		end)
		local pixels = bitmap:getPixels()
		for x = 6, 213 do
			expect.near(buffer.readu8(pixels, (80 * 220 + x) * 4 + 3), 128, 1)
		end
		for y = 6, 153 do
			expect.near(buffer.readu8(pixels, (y * 220 + 110) * 4 + 3), 128, 1)
		end
	end)

	t.test("clipRect hides everything outside it", function()
		local bitmap = draw(40, 40, function(canvas)
			canvas:save()
			canvas:clipRect(10, 10, 20, 20)
			canvas:drawCircle(20, 20, 30, { color = RED })
			canvas:restore()
		end)
		expect.near(alphaSum(bitmap), 400, 0.01)
	end)

	t.test("clipRoundRect rounds whatever is drawn inside", function()
		local bitmap = draw(60, 60, function(canvas)
			canvas:save()
			canvas:clipRoundRect(10, 10, 40, 40, 10)
			canvas:drawRect(0, 0, 60, 60, { color = RED })
			canvas:restore()
		end)
		expect.near(alphaSum(bitmap), 1600 - (4 - math.pi) * 100, 2)
	end)

	t.test("saveLayer fades overlapping shapes as one group", function()
		local bitmap = draw(30, 30, function(canvas)
			canvas:saveLayer({ alpha = 0.5 })
			canvas:drawRect(0, 0, 20, 20, { color = RED })
			canvas:drawRect(10, 10, 20, 20, { color = BLUE })
			canvas:restore()
		end)
		local r, _, b, a = pixel(bitmap, 15, 15)
		expect.near(a, 128, 1)
		expect.equal(r, 0)
		expect.equal(b, 255)
	end)

	t.test("erase removes alpha and leaves the rest alone", function()
		local bitmap = draw(20, 10, function(canvas)
			canvas:drawRect(0, 0, 20, 10, { color = RED })
			canvas:drawRect(0, 0, 10, 10, { blend = "erase" })
		end)
		expect.near(alphaSum(bitmap), 100, 0.01)
	end)

	t.test("multiply treats alpha as strength", function()
		local r, g = pixel(
			draw(8, 8, function(canvas)
				canvas:drawRect(0, 0, 8, 8, { color = WHITE })
				canvas:drawCircle(4, 4, 20, { color = RED, alpha = 0.5, blend = "multiply" })
			end),
			4,
			4
		)
		expect.equal(r, 255)
		expect.near(g, 128, 2)
	end)

	-- The gradient strip is rotated by the engine; a wrong sign would mirror it.
	t.test("diagonal gradients run from the first point to the second", function()
		local bitmap = draw(64, 64, function(canvas)
			canvas:drawRect(0, 0, 64, 64, {
				shader = Sklo.Gradient.linear(0, 0, 64, 64, {
					{ offset = 0, color = Color3.new(0, 0, 0) },
					{ offset = 1, color = WHITE },
				}),
			})
		end)
		expect.near((pixel(bitmap, 2, 2)), 10, 6)
		expect.near((pixel(bitmap, 61, 61)), 245, 6)
		expect.near((pixel(bitmap, 61, 2)), 128, 6)
	end)

	t.test("gradients stay in canvas space when the canvas is rotated", function()
		local bitmap = draw(64, 64, function(canvas)
			canvas:rotate(math.pi / 2, 32, 32)
			canvas:drawRect(0, 0, 64, 64, {
				shader = Sklo.Gradient.linear(0, 0, 64, 0, {
					{ offset = 0, color = Color3.new(0, 0, 0) },
					{ offset = 1, color = WHITE },
				}),
			})
		end)
		expect.near((pixel(bitmap, 32, 3)), 14, 8)
		expect.near((pixel(bitmap, 32, 60)), 241, 8)
	end)

	t.test("scaled sprites keep their colour right to the edge", function()
		local sprite = draw(32, 32, function(canvas)
			canvas:drawCircle(16, 16, 12, { color = WHITE })
		end)
		local bitmap = draw(40, 40, function(canvas)
			canvas:drawImage(sprite, 4.3, 4.7, 19, 19)
			canvas:rotate(0.3, 20, 20)
			canvas:drawImage(sprite, 14, 14, 21, 21)
		end)
		local pixels = bitmap:getPixels()
		for at = 0, buffer.len(pixels) - 1, 4 do
			if buffer.readu8(pixels, at + 3) > 0 then
				expect.truthy(buffer.readu8(pixels, at) >= 250)
			end
		end
	end)

	t.test("large drawings survive a tiny sprite budget", function()
		local budget = Sklo.Cache.budget
		Sklo.Cache.budget = 0
		local bitmap = draw(600, 600, function(canvas)
			for i = 1, 40 do
				canvas:drawCircle(300, 300, 290 - i, {
					shader = Sklo.Gradient.linear(i, 0, 600, 600, { { offset = 0, color = RED }, { offset = 1, color = BLUE } }),
				})
			end
		end)
		Sklo.Cache.budget = budget
		expect.near(alphaSum(bitmap), math.pi * 289 * 289, 300)
	end)

	t.test("unbalanced save is reported and leaves the bitmap usable", function()
		local bitmap = Sklo.Bitmap.new(10, 10)
		expect.throws(function()
			bitmap:draw(function(canvas)
				canvas:save()
			end)
		end)
		bitmap:draw(function(canvas)
			canvas:drawRect(0, 0, 10, 10, { color = RED })
		end)
		expect.near(alphaSum(bitmap), 100, 0.01)
	end)
end
