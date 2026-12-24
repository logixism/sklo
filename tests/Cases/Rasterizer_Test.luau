-- Coverage must equal the exact geometric area, including when shapes leave the image.
return function(t)
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local Path = require(ReplicatedStorage.Sklo.Path)
	local Rasterizer = require(ReplicatedStorage.Sklo.Rasterizer)
	local Stroke = require(ReplicatedStorage.Sklo.Stroke)
	local expect = t.expect

	local function area(pixels)
		local total = 0
		for at = 3, buffer.len(pixels) - 1, 4 do
			total += buffer.readu8(pixels, at)
		end
		return total / 255
	end

	local function fill(path, size, a, b, c, d, e, f)
		local points, ends = path:flatten(a or 1, b or 0, c or 0, d or 1, e or 0, f or 0, 0.02)
		return area(Rasterizer.fill(points, ends, 0, 0, size, size, path.evenOdd))
	end

	local function stroke(path, width, join, cap, dash)
		local points, ends, closed = path:flatten(1, 0, 0, 1, 0, 0, 0.02)
		local outline, outlineEnds = Stroke.outline(points, ends, closed, width, join, cap, 4, 0.02, dash, 0)
		return area(Rasterizer.fill(outline, outlineEnds, 0, 0, 64, 64, false))
	end

	t.test("fractional rectangle covers its exact area", function()
		expect.near(fill(Path.new():addRect(2.25, 3.5, 10.5, 5.25), 32), 10.5 * 5.25, 0.15)
	end)

	t.test("rotation and mirroring keep the area", function()
		local rect = Path.new():addRect(-20, -10, 40, 20)
		local cos, sin = math.cos(0.5), math.sin(0.5)
		expect.near(fill(rect, 64, cos, sin, -sin, cos, 32, 32), 800, 1)
		expect.near(fill(rect, 64, -1, 0, 0, 1, 32, 32), 800, 0.01)
	end)

	-- Edges beyond the left border must still count towards the winding of visible pixels.
	t.test("shapes crossing any border are clipped exactly", function()
		local half = math.pi * 40 * 40 / 2
		expect.near(fill(Path.new():addCircle(0, 64, 40), 128), half, 5)
		expect.near(fill(Path.new():addCircle(128, 64, 40), 128), half, 5)
		expect.near(fill(Path.new():addCircle(64, 0, 40), 128), half, 5)
		expect.near(fill(Path.new():addCircle(64, 128, 40), 128), half, 5)
	end)

	t.test("nested contours follow the fill rule", function()
		local rings = Path.new():addCircle(32, 32, 20):addCircle(32, 32, 10)
		expect.near(fill(rings, 64), math.pi * 400, 3)
		expect.near(fill(rings:setEvenOdd(true), 64), math.pi * 300, 3)
	end)

	t.test("a large mask does not leak into the next small one", function()
		fill(Path.new():addCircle(60, 60, 70), 128)
		expect.near(fill(Path.new():addRect(0, 0, 0.0001, 0.0001), 64), 0, 0.01)
	end)

	t.test("caps extend a line by the right amount", function()
		local segment = Path.new():moveTo(10, 20):lineTo(50, 20)
		expect.near(stroke(segment, 6, "miter", "butt"), 240, 0.1)
		expect.near(stroke(segment, 6, "miter", "square"), 276, 0.1)
		expect.near(stroke(segment, 6, "miter", "round"), 240 + math.pi * 9, 0.5)
	end)

	t.test("joins shape the corners of a stroked rectangle", function()
		local rect = Path.new():addRect(12, 12, 30, 20)
		local mitred = 34 * 24 - 26 * 16
		expect.near(stroke(rect, 4, "miter", "butt"), mitred, 0.2)
		expect.near(stroke(rect, 4, "bevel", "butt"), mitred - 8, 0.3)
		expect.near(stroke(rect, 4, "round", "butt"), mitred - 4 * (4 - math.pi), 0.5)
	end)

	-- The join fan rounds to -pi here and would subtract coverage if it wound backwards.
	t.test("a line that doubles back keeps its round end", function()
		local back = Path.new():moveTo(20, 20):lineTo(40, 20):lineTo(20, 20)
		expect.near(stroke(back, 6, "round", "butt"), 120 + math.pi * 4.5, 0.6)
	end)

	t.test("dashes restart cleanly along a line", function()
		local segment = Path.new():moveTo(10, 20):lineTo(50, 20)
		expect.near(stroke(segment, 2, "miter", "butt", { 6, 4 }), 48, 0.1)
	end)

	t.test("SVG arcs accept packed flags and relative commands", function()
		expect.near(fill(Path.fromSVG("M12 32a20 20 0 0140 0z"), 64), math.pi * 200, 2)
		expect.near(fill(Path.fromSVG("m10 10h20v10h-20z"), 64), 200, 0.01)
		expect.throws(function()
			Path.fromSVG("M0 0 L5")
		end)
	end)
end
