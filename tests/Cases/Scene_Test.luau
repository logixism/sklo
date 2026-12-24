-- Damage tracking on surfaces, and hit testing through transformed nodes.
return function(t)
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local Sklo = require(ReplicatedStorage.Sklo)
	local expect = t.expect

	local function surface(width, height)
		local result = Sklo.Surface.new(Instance.new("Folder"))
		result:resize(width, height, 1)
		return result
	end

	t.test("a surface redraws only the tiles that changed", function()
		local target = surface(1600, 400)
		expect.equal(#target.tiles, 2)
		local x = 100
		local function scene(canvas)
			canvas:drawRect(0, 0, 1600, 400, { color = Color3.new(0.1, 0.1, 0.2) })
			-- Rebuilt every frame on purpose: identical content must still count as unchanged.
			canvas:drawPath(Sklo.Path.new():moveTo(900, 50):lineTo(1000, 50):lineTo(950, 150):close(), {})
			canvas:drawCircle(x, 200, 30, { color = Color3.new(1, 1, 1) })
		end
		target:draw(scene)
		expect.equal(target.redrawn, 2)
		target:draw(scene)
		expect.equal(target.redrawn, 0)
		x = 101
		target:draw(scene)
		expect.equal(target.redrawn, 1)
		target:destroy()
	end)

	-- The blur reads across the tile border, so a change on one side must refresh both.
	t.test("a backdrop blur is refreshed when the picture behind it changes", function()
		local target = surface(1600, 400)
		local color = Color3.new(1, 0, 0)
		local function scene(canvas)
			canvas:drawRect(700, 100, 95, 200, { color = color })
			canvas:drawBackdropBlur(805, 100, 200, 200, 20, 8)
		end
		target:draw(scene)
		color = Color3.new(0, 1, 0)
		target:draw(scene)
		expect.equal(target.redrawn, 2)
		target:destroy()
	end)

	t.test("pointers reach the topmost node through rotation and scale", function()
		local root = Sklo.Node.new()
		local under = root:add(Sklo.Node.new({ x = 0, y = 0, width = 200, height = 200, onTap = function() end }))
		local over = root:add(Sklo.Node.new({
			x = 100,
			y = 100,
			width = 40,
			height = 10,
			anchorX = 0.5,
			anchorY = 0.5,
			rotation = math.pi / 2,
			scaleX = 2,
			scaleY = 2,
			onTap = function() end,
		}))
		-- Rotated a quarter turn, the 80x20 node is 20 wide and 80 tall.
		expect.equal(root:hit(100, 135), over)
		expect.equal(root:hit(135, 100), under)
		expect.equal(root:hit(250, 100), nil)
		local x, y = over:fromStage(100, 135)
		expect.near(x, 37.5, 1e-6)
		expect.near(y, 5, 1e-6)
	end)

	t.test("higher zIndex wins and hidden nodes are ignored", function()
		local root = Sklo.Node.new()
		local first = root:add(Sklo.Node.new({ width = 10, height = 10, zIndex = 5, onTap = function() end }))
		local second = root:add(Sklo.Node.new({ width = 10, height = 10, onTap = function() end }))
		root:render(setmetatable({}, {
			__index = function()
				return function() end
			end,
		}) :: any)
		expect.equal(root:hit(5, 5), first)
		first.visible = false
		expect.equal(root:hit(5, 5), second)
	end)
end
