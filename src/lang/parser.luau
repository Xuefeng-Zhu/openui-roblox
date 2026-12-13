--!strict

local Model = require("./model")
local Compiler = require("./compiler")
local Dependencies = require("./dependencies")
local Errors = require("./errors")
local Evaluator = require("./evaluator")
local LibrarySpec = require("./library_spec")
local Lexer = require("./lexer")
local Source = require("./source")
local Syntax = require("./syntax")
local Values = require("./values")

type Statement = Model.Statement
type Object = Model.Object
type Diagnostic = Model.Diagnostic
type Result = Model.Result
type Library = LibrarySpec.Library

export type Program = {
	statements: { Statement },
	byName: { [string]: Statement },
	raw: { [string]: Statement },
	order: { string },
	entry: string?,
	final: boolean,
	incomplete: boolean,
	errors: { Diagnostic },
	unresolved: { string },
	orphans: { string },
	defaults: Object,
	queries: { [string]: Dependencies.QueryReads },
	cycles: { [string]: boolean },
}

type State = {
	library: Library,
	functions: Evaluator.Functions,
	_source: string,
	_framed: boolean,
	_prepared: string,
	_cursor: Lexer.Cursor,
	_raw: { [string]: Statement },
	_order: { string },
	_cache: { [Statement]: Compiler.Compiled },
	_limited: Model.Position?,
	_pending: Syntax.Segment?,
	_finished: Program?,
}

local Parser = {}
Parser.__index = Parser
export type Parser = typeof(setmetatable({} :: State, Parser))

function Parser.new(library: Library?, functions: Evaluator.Functions?): Parser
	return setmetatable({
		library = library or LibrarySpec.default(),
		functions = functions or {},
		_source = "",
		_prepared = "",
		_framed = false,
		_cursor = Lexer.start(),
		_raw = {},
		_order = {},
		_cache = setmetatable({}, { __mode = "k" }),
		_limited = nil,
		_finished = nil,
	}, Parser)
end

function Parser.begin(self: Parser)
	self._source, self._prepared, self._framed = "", "", false
	self._cursor = Lexer.start()
	table.clear(self._raw)
	table.clear(self._order)
	table.clear(self._cache)
	self._limited, self._finished, self._pending = nil, nil, nil
end

local function put(map: { [string]: Statement }, order: { string }, statement: Statement)
	if not map[statement.id] then
		table.insert(order, statement.id)
	end
	map[statement.id] = statement
end

local function chooseEntry(raw: { [string]: Statement }, order: { string }, rootComponent: string?): string?
	if raw.root then
		return "root"
	end
	if rootComponent then
		for _, name in order do
			local statement = raw[name]
			local node = statement.expression
			if
				statement.kind == "value"
				and node.kind == "call"
				and not node.prefixed
				and node.name == rootComponent
			then
				return name
			end
		end
	end
	return nil
end

local function build(
	self: Parser,
	raw: { [string]: Statement },
	order: { string },
	hasText: boolean,
	incomplete: boolean,
	final: boolean,
	limited: Model.Position?,
	pending: Syntax.Segment?
): Program
	local entry = chooseEntry(raw, order, self.library.root)
	local refs: { [string]: { string } } = {}
	local statements: { Statement } = {}
	local byName: { [string]: Statement } = {}
	local compiled: { [string]: Compiler.Compiled } = {}
	local stateNames = {}
	for _, name in order do
		local source = raw[name]
		local cached = self._cache[source]
		local item = if cached and not final
			then cached
			else Compiler.compile(source, self.library, final, if cached then cached.references else nil)
		if not final and self._raw[name] == source then
			self._cache[source] = item
		end
		refs[name], byName[name], compiled[name] = item.references, item.statement, item
		table.insert(statements, item.statement)
		for _, ref in item.references do
			if
				ref:sub(1, 1) == "$"
				and not (pending and pending.statement == source and pending.growingState == ref)
			then
				stateNames[ref] = true
			end
		end
	end
	local reached, unresolved = Dependencies.reachable(raw, order, refs, entry)
	local diagnostics: { Diagnostic } = {}
	if limited then
		table.insert(
			diagnostics,
			Errors.new(
				"parser",
				"parse-exception",
				"Program exceeds the expression nesting limit",
				nil,
				limited
			)
		)
	end
	local orphans, queries = {}, {}
	for _, name in order do
		if entry and not reached[name] then
			table.insert(orphans, name)
		end
		if reached[name] then
			for _, problem in compiled[name].errors do
				table.insert(diagnostics, problem)
			end
		end
		if raw[name].kind == "query" then
			queries[name] = Dependencies.queryReads(raw[name], raw, refs)
		end
	end
	local cycles = {}
	for _, cycle in Dependencies.queryCycles(queries, order) do
		local name = cycle[1]
		local problem = Errors.new(
			"parser",
			"query-cycle",
			"Queries depend on each other: " .. table.concat(cycle, ", "),
			name,
			raw[name].pos
		)
		problem.component = "Query"
		table.insert(diagnostics, problem)
		for _, id in cycle do
			cycles[id] = true
		end
	end
	if final then
		if #order == 0 and hasText and not limited then
			table.insert(diagnostics, Errors.new("parser", "parse-failed", "No statements in the response"))
		elseif not entry and not limited then
			table.insert(diagnostics, Errors.new("parser", "no-root", "No entry statement"))
		end
	end

	local defaults = Model.object()
	local evaluator = Evaluator.new({
		library = self.library,
		statements = byName,
		state = defaults,
		final = final,
		defaultsOnly = true,
	})
	for _, statement in statements do
		if statement.kind == "state" then
			defaults[statement.id] =
				Values.normalize(evaluator.expression(statement.expression, statement.id))
		end
	end
	for name in stateNames do
		if defaults[name] == nil then
			defaults[name] = Model.null
		end
	end
	return {
		raw = raw,
		order = order,
		final = final,
		incomplete = incomplete,
		entry = entry,
		statements = statements,
		byName = byName,
		errors = diagnostics,
		unresolved = Model.keys(unresolved),
		orphans = orphans,
		defaults = defaults,
		queries = queries,
		cycles = cycles,
	}
end

local function advance(self: Parser, final: boolean, completeSource: boolean?): Program
	local prepared = if self._framed then Source.prepare(self._source, final) else self._source
	if self._framed and self._cursor.offset > 1 then
		local prefixEnd = self._cursor.offset - 1
		if
			prepared:sub(1, prefixEnd) ~= self._prepared:sub(1, prefixEnd)
			or Lexer.lookahead(prepared, self._cursor.offset, true) == "?"
		then
			self._cursor = Lexer.start()
			table.clear(self._raw)
			table.clear(self._order)
			table.clear(self._cache)
			self._limited = nil
		end
	end
	-- Only reuse a provisional parse while extending the very same statement.
	local previous = self._pending
	if self._framed and prepared:sub(1, #self._prepared) ~= self._prepared then
		previous = nil
	end
	self._prepared = prepared

	local pending: Syntax.Segment? = nil
	while self._cursor.offset <= #prepared do
		local segment = Syntax.segment(prepared, self._cursor, final, self.library.unprefixed, completeSource)
		if segment.next then
			previous = nil
			self._cursor = segment.next
			self._limited = self._limited or segment.limited
			if segment.statement then
				put(self._raw, self._order, segment.statement)
			end
		else
			pending = segment
			break
		end
	end
	if
		not final
		and pending
		and pending.incomplete
		and not pending.statement
		and not pending.limited
		and previous
	then
		pending.statement = previous.statement
		pending.growingState = previous.growingState
	end
	self._pending = pending
	local raw, order = table.clone(self._raw), table.clone(self._order)
	if pending and pending.statement then
		if final or not pending.incomplete or not raw[pending.statement.id] then
			put(raw, order, pending.statement)
		end
	end
	local limited = self._limited or (if pending then pending.limited else nil)
	local incomplete = if pending then pending.incomplete else false
	-- A malformed closing bracket is ignored, and comments alone are empty source.
	local hasText = #order > 0 or (final and Lexer.lookahead(prepared, 1) ~= "")
	return build(self, raw, order, hasText, incomplete, final, limited, pending)
end

local function protectedAdvance(self: Parser, final: boolean, completeSource: boolean?): Program
	local success, program = pcall(advance, self, final, completeSource)
	if success then
		return program
	end
	return {
		raw = {},
		order = {},
		final = final,
		incomplete = false,
		statements = {},
		byName = {},
		errors = { Errors.new("parser", "parse-exception", tostring(program)) },
		unresolved = {},
		orphans = {},
		defaults = Model.object(),
		queries = {},
		cycles = {},
	}
end

function Parser.pushProgram(self: Parser, chunk: string): Program
	if self._finished then
		self:begin()
	end
	if not self._framed then
		local tail = self._source:sub(-2) .. chunk
		self._framed = tail:find("```", 1, true) ~= nil or tail:find("]]>", 1, true) ~= nil
	end
	self._source ..= chunk
	return protectedAdvance(self, false)
end

function Parser.finishProgram(self: Parser): Program
	if not self._finished then
		self._finished = protectedAdvance(self, true)
	end
	return self._finished :: Program
end

function Parser.evaluate(
	self: Parser,
	program: Program,
	state: Object?,
	tools: Object?,
	toolErrors: { Diagnostic }?
): Result
	local snapshot = Model.object(table.clone(state or program.defaults))
	local evaluator = Evaluator.new({
		library = self.library,
		statements = program.byName,
		state = snapshot,
		tools = tools,
		functions = self.functions,
		final = program.final,
	})
	local diagnostics = table.clone(program.errors)
	local root: Model.Element? = nil
	if program.entry then
		local name = program.entry
		local success, candidate = pcall(evaluator.statement, name)
		if success and Model.isElement(candidate) then
			root = candidate
		elseif not success then
			table.insert(
				diagnostics,
				Errors.new("runtime", "runtime-error", tostring(candidate), name, program.byName[name].pos)
			)
		end
		if program.final and (not root or name ~= "root") then
			local node = program.byName[name].expression
			local static = node.kind == "literal"
				or node.kind == "array"
				or node.kind == "object"
				or node.kind == "ref"
				or node.kind == "omit"
			local errorSource = if root or static then "parser" else "runtime"
			local problem = Errors.new(
				errorSource,
				"no-root",
				if root then "Using " .. name .. " as the entry" else "Entry does not evaluate to a component",
				name,
				program.byName[name].pos
			)
			problem.severity = if root then "warning" else nil
			table.insert(diagnostics, problem)
		end
	end
	for _, problem in evaluator.errors do
		table.insert(diagnostics, problem)
	end
	for _, problem in toolErrors or {} do
		table.insert(diagnostics, problem)
	end
	return {
		root = root,
		errors = diagnostics,
		unresolved = program.unresolved,
		orphans = program.orphans,
		incomplete = program.incomplete,
		state = snapshot,
		statements = program.statements,
		entry = program.entry,
		resolveDeferred = evaluator.deferred,
	}
end

function Parser.push(self: Parser, chunk: string): Result
	return self:evaluate(self:pushProgram(chunk))
end

function Parser.finish(self: Parser): Result
	return self:evaluate(self:finishProgram())
end

function Parser.parse(self: Parser, source: string): Result
	local batch = Parser.new(self.library, self.functions)
	batch._source = source
	batch._framed = source:find("```", 1, true) ~= nil or source:find("]]>", 1, true) ~= nil
	return batch:finish()
end

function Parser.merge(self: Parser, current: string, patch: string): string
	local function read(text: string): Program
		local parser = Parser.new(self.library)
		parser._source, parser._framed = text, true
		return protectedAdvance(parser, true, true)
	end
	local old, changes = read(current), read(patch)
	local raw, order = old.raw, old.order
	for _, name in changes.order do
		local statement = changes.raw[name]
		local node = statement.expression
		if node.kind == "literal" and Model.isNull(node.value) then
			raw[name] = nil
			local index = table.find(order, name)
			if index then
				table.remove(order, index)
			end
		else
			put(raw, order, statement)
		end
	end
	local kept: { [string]: boolean }? = nil
	if raw.root then
		local refs = {}
		for _, name in order do
			refs[name] = Dependencies.references(raw[name].expression)
		end
		kept = Dependencies.reachable(raw, order, refs, "root")
	end
	local lines = {}
	for _, name in order do
		if not kept or kept[name] then
			table.insert(lines, raw[name].source)
		end
	end
	return table.concat(lines, "\n")
end

return Parser
