--!strict

local Registry = require("@self/registry")
local Tree = require("@self/tree")
local View = require("@self/view")

export type View = View.View
export type Options = View.Options
export type ComponentContext = Tree.Context

return table.freeze({ mount = View.mount, register = Registry.register, getLibrary = Registry.get })
