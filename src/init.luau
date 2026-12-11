--!strict

local Actions = require("@self/lang/actions")
local Errors = require("@self/lang/errors")
local LibrarySpec = require("@self/lang/library_spec")
local LLM = require("@self/llm")
local Model = require("@self/lang/model")
local Parser = require("@self/lang/parser")
local Prompt = require("@self/lang/prompt")
local Render = require("@self/render")
local Remotes = require("@self/llm/remotes")
local OpenUIChat = require("@self/llm/chat")
local OpenUIServer = require("@self/llm/server")
local Runtime = require("@self/lang/runtime")
local Serializer = require("@self/lang/serializer")
local Source = require("@self/lang/source")
local State = require("@self/lang/state")
local Tools = require("@self/lang/tools")
local Validation = require("@self/lang/validation")

export type Action = Model.Action
export type Diagnostic = Model.Diagnostic
export type Element = Model.Element
export type Event = Actions.Event
export type Field = State.Field
export type Library = LibrarySpec.Library
export type Parser = Parser.Parser
export type Program = Parser.Program
export type Result = Model.Result
export type Runtime = Runtime.Runtime
export type RuntimeOptions = Runtime.Options
export type Scheduler = Tools.Scheduler
export type Tool = Tools.Tool
export type ComponentContext = Render.ComponentContext
export type View = Render.View
export type ViewOptions = Render.Options

return table.freeze({
	Errors = Errors,
	LibrarySpec = LibrarySpec,
	LLM = LLM,
	OpenUIServer = OpenUIServer,
	OpenUIChat = OpenUIChat,
	ChatRemotes = Remotes,
	Parser = Parser,
	Prompt = Prompt,
	Runtime = Runtime,
	Serializer = Serializer,
	Source = Source,
	Validation = Validation,
	mount = Render.mount,
	register = Render.register,
	getLibrary = Render.getLibrary,
	null = Model.null,
	object = Model.object,
})
