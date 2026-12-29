-- Everything the UI library offers. See `:help cryo-ui`.
return {
	scale = require("cryo.ui.scale"),
	line = require("cryo.ui.line"),
	animate = require("cryo.ui.animate"),
	dialog = require("cryo.ui.dialog"),
	bar = require("cryo.ui.widgets.bar").bar,
	sparkline = require("cryo.ui.widgets.bar").sparkline,

	Layout = require("cryo.ui.layout").Layout,
	Buffer = require("cryo.ui.buffer").Buffer,
	Window = require("cryo.ui.window").Window,

	Text = require("cryo.ui.element").Text,
	Flex = require("cryo.ui.flex").Flex,
	List = require("cryo.ui.widgets.list"),
	Table = require("cryo.ui.widgets.table"),
	Tabs = require("cryo.ui.widgets.tabs"),
	Tree = require("cryo.ui.widgets.tree"),
}
