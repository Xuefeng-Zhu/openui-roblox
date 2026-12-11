--!strict

local View = require("@self/view")

export type View = View.View
export type Options = View.Options

return table.freeze({ mount = View.mount })
