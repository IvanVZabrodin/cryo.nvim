---@meta

---A piece of text with one highlight
---@class Cryo.UI.Span
---@field [1] string text; newlines are shown as spaces
---@field [2] string? highlight group
---@field item any? what this text represents, given to pane callbacks
---@field click fun()? called when the text is clicked

---@class Cryo.UI.Line
---@field [integer] Cryo.UI.Span
---@field hl string? highlight for the whole line
---@field item any? the default `item` for the line's spans
---@field id string? keeps the cursor on this line when the pane is redrawn

---@class Cryo.UI.Context
---@field width integer
---@field height integer

---Anything with a `render` method can be drawn in a pane
---@class Cryo.UI.Element
---@field render fun(self: Cryo.UI.Element, ctx: Cryo.UI.Context): Cryo.UI.Line[]

---@class Cryo.UI.Rect
---@field x integer
---@field y integer
---@field width integer
---@field height integer
