--!strict

local Model = require("./model")
type Diagnostic = Model.Diagnostic
type Position = Model.Position

local Errors = {
	codes = table.freeze({
		"unknown-component",
		"missing-required",
		"null-required",
		"type-mismatch",
		"excess-args",
		"inline-reserved",
		"unknown-function",
		"query-cycle",
		"no-root",
		"parse-failed",
		"parse-exception",
		"runtime-error",
		"render-error",
		"tool-not-found",
		"tool-error",
		"mcp-error",
	}),
}

function Errors.new(
	source: string,
	code: string,
	message: string,
	statementId: string?,
	position: Position?
): Diagnostic
	return { source = source, code = code, message = message, statementId = statementId, position = position }
end

function Errors.path(parent: string, key: string | number): string
	local escaped = tostring(key):gsub("~", "~0"):gsub("/", "~1")
	return parent .. "/" .. escaped
end

return Errors
