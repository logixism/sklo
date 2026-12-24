--!strict
--!optimize 2

-- Retained scene node: a transform, an optional draw callback, children, and pointer events.
-- Fields are plain values; assign them freely and the next frame picks them up.
local Canvas = require("./Canvas")

export type Pointer = {
	-- Identifies one finger or the mouse for as long as it is down.
	id: any,
	-- Position in the receiving node's local coordinates, then in stage coordinates.
	x: number,
	y: number,
	stageX: number,
	stageY: number,
	touch: boolean,
}

export type Handler = (node: any, pointer: Pointer) -> ()

export type Props = {
	name: string?,
	x: number?,
	y: number?,
	width: number?,
	height: number?,
	anchorX: number?,
	anchorY: number?,
	scaleX: number?,
	scaleY: number?,
	rotation: number?,
	alpha: number?,
	visible: boolean?,
	zIndex: number?,
	interactive: boolean?,
	draw: ((canvas: Canvas.Canvas, node: any) -> ())?,
	contains: ((node: any, x: number, y: number) -> boolean)?,
	onPress: Handler?,
	onMove: Handler?,
	onRelease: Handler?,
	onTap: Handler?,
	onEnter: Handler?,
	onLeave: Handler?,
}

local Node = {}
Node.__index = Node

export type Node = typeof(setmetatable(
	{} :: {
		name: string,
		-- Position of the anchor in the parent. The local origin is the node's top-left corner.
		x: number,
		y: number,
		width: number,
		height: number,
		-- 0 to 1 across the node; rotation and scale pivot here too.
		anchorX: number,
		anchorY: number,
		scaleX: number,
		scaleY: number,
		-- Radians, clockwise.
		rotation: number,
		alpha: number,
		visible: boolean,
		-- Order among siblings; ties keep insertion order.
		zIndex: number,
		-- Set by having a handler. A node that is not interactive lets pointers through.
		interactive: boolean?,
		draw: ((canvas: Canvas.Canvas, node: any) -> ())?,
		-- Overrides the rectangular hit area. Receives local coordinates.
		contains: ((node: any, x: number, y: number) -> boolean)?,
		-- After onPress, onMove and onRelease keep arriving even outside the node.
		onPress: Handler?,
		onMove: Handler?,
		onRelease: Handler?,
		-- Released over the node it was pressed on.
		onTap: Handler?,
		onEnter: Handler?,
		onLeave: Handler?,
		parent: any?,
		-- Stage position of the layer a root node belongs to. Kept up to date by the stage.
		offsetX: number,
		offsetY: number,
		children: { any },
	},
	Node
))

function Node.new(props: Props?): Node
	local node = {
		name = "Node",
		x = 0,
		y = 0,
		width = 0,
		height = 0,
		anchorX = 0,
		anchorY = 0,
		scaleX = 1,
		scaleY = 1,
		rotation = 0,
		alpha = 1,
		visible = true,
		zIndex = 0,
		offsetX = 0,
		offsetY = 0,
		children = {},
	} :: any
	for key, value in (props or {}) :: any do
		node[key] = value
	end
	return setmetatable(node, Node)
end

-- Adds a child and returns it.
function Node.add(self: Node, child: Node): Node
	child:remove()
	child.parent = self
	table.insert(self.children, child)
	return child
end

function Node.remove(self: Node)
	local parent = self.parent
	if parent then
		local index = table.find(parent.children, self)
		if index then
			table.remove(parent.children, index)
		end
		self.parent = nil
	end
end

-- Insertion sort: stable, and free when the order has not changed.
local function sortChildren(children: { any })
	for i = 2, #children do
		local child = children[i]
		local j = i - 1
		while j >= 1 and children[j].zIndex > child.zIndex do
			children[j + 1] = children[j]
			j -= 1
		end
		children[j + 1] = child
	end
end

function Node.render(self: Node, canvas: Canvas.Canvas)
	if not self.visible or self.alpha <= 0 then
		return
	end
	canvas:save()
	canvas:translate(self.x, self.y)
	if self.rotation ~= 0 then
		canvas:rotate(self.rotation)
	end
	if self.scaleX ~= 1 or self.scaleY ~= 1 then
		canvas:scale(self.scaleX, self.scaleY)
	end
	canvas:translate(-self.anchorX * self.width, -self.anchorY * self.height)
	if self.alpha < 1 then
		canvas:multiplyAlpha(self.alpha)
	end
	if self.draw then
		self.draw(canvas, self)
	end
	if #self.children > 0 then
		sortChildren(self.children)
		for _, child in self.children do
			child:render(canvas)
		end
	end
	canvas:restore()
end

-- Converts parent coordinates to this node's local coordinates.
function Node.fromParent(self: Node, x: number, y: number): (number, number)
	x -= self.x
	y -= self.y
	if self.rotation ~= 0 then
		local cos, sin = math.cos(self.rotation), math.sin(self.rotation)
		x, y = cos * x + sin * y, cos * y - sin * x
	end
	return x / self.scaleX + self.anchorX * self.width, y / self.scaleY + self.anchorY * self.height
end

-- Converts stage coordinates to this node's local coordinates.
function Node.fromStage(self: Node, x: number, y: number): (number, number)
	local parent = self.parent
	if parent then
		x, y = parent:fromStage(x, y)
	else
		x, y = x - self.offsetX, y - self.offsetY
	end
	return self:fromParent(x, y)
end

local function isInteractive(node: Node): boolean
	if node.interactive ~= nil then
		return node.interactive :: boolean
	end
	return (node.onPress or node.onTap or node.onEnter or node.onMove) ~= nil
end

-- Topmost interactive node under a point given in parent coordinates.
function Node.hit(self: Node, x: number, y: number): Node?
	if not self.visible or self.alpha <= 0 or self.scaleX == 0 or self.scaleY == 0 then
		return nil
	end
	local localX, localY = self:fromParent(x, y)
	for i = #self.children, 1, -1 do
		local found = self.children[i]:hit(localX, localY)
		if found then
			return found
		end
	end
	if isInteractive(self) then
		local inside
		if self.contains then
			inside = self.contains(self, localX, localY)
		else
			inside = localX >= 0 and localY >= 0 and localX < self.width and localY < self.height
		end
		if inside then
			return self
		end
	end
	return nil
end

return Node
