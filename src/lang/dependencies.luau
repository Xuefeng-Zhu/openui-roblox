--!strict

local Model = require("./model")
type Node = Model.Node
type Statement = Model.Statement
type Set = { [string]: boolean }
type ReferenceMap = { [string]: { string } }
type Map = { [string]: Statement }
type Visit = { name: string, leaving: boolean? }

local Dependencies = {}

function Dependencies.references(root: Node): { string }
	local names = {}
	local pending: { { node: Node, scope: Set } } = { { node = root, scope = {} } }
	while #pending > 0 do
		local work = table.remove(pending) :: { node: Node, scope: Set }
		local node, scope = work.node, work.scope
		local function add(value: Node)
			table.insert(pending, { node = value, scope = scope })
		end
		if node.kind == "ref" then
			if not scope[node.name] then
				table.insert(names, node.name)
			end
		elseif node.kind == "assign" then
			table.insert(names, node.name)
			add(node.value)
		elseif node.kind == "call" then
			for index = #node.args, 1, -1 do
				local variable = node.args[2]
				if
					node.prefixed
					and node.name == "Each"
					and index == 3
					and variable.kind == "literal"
					and type(variable.value) == "string"
				then
					local nested = table.clone(scope)
					nested[variable.value] = true
					table.insert(pending, { node = node.args[index], scope = nested })
				else
					add(node.args[index])
				end
			end
		elseif node.kind == "array" then
			for index = #node.items, 1, -1 do
				add(node.items[index])
			end
		elseif node.kind == "object" then
			for index = #node.entries, 1, -1 do
				add(node.entries[index].value)
			end
		elseif node.kind == "member" or node.kind == "index" then
			add(node.key)
			add(node.value)
		elseif node.kind == "binary" then
			add(node.right)
			add(node.left)
		elseif node.kind == "unary" then
			add(node.value)
		elseif node.kind == "ternary" then
			add(node.no)
			add(node.yes)
			add(node.test)
		end
	end
	return names
end

function Dependencies.reachable(
	statements: Map,
	order: { string },
	refs: ReferenceMap,
	entry: string?,
	editing: boolean?
): (Set, Set)
	local reached, active, unresolved = {}, {}, {}
	local pending: { Visit } = {}
	for index = #order, 1, -1 do
		local name = order[index]
		local kind = statements[name].kind
		if name ~= entry and (kind == "state" or (not editing and kind ~= "value")) then
			table.insert(pending, { name = name })
		end
	end
	if entry then
		table.insert(pending, { name = entry })
	end
	while #pending > 0 do
		local item = table.remove(pending) :: Visit
		local name = item.name
		if item.leaving then
			active[name] = nil
		elseif active[name] or not statements[name] then
			unresolved[name] = true
		elseif not reached[name] then
			reached[name], active[name] = true, true
			table.insert(pending, { name = name, leaving = true })
			local children = refs[name]
			for index = #children, 1, -1 do
				local target = children[index]
				local statement = statements[target]
				if editing then
					if statement then
						table.insert(pending, { name = target })
					end
				elseif not target:match("^%$") and (not statement or statement.kind == "value") then
					table.insert(pending, { name = target })
				end
			end
		end
	end
	return reached, unresolved
end

export type QueryReads = { queries: { string }, state: { string }, mutations: { string } }

function Dependencies.queryReads(statement: Statement, statements: Map, refs: ReferenceMap): QueryReads
	local call = statement.expression
	local pending: { string } = {}
	if call.kind == "call" then
		for index = 1, math.min(#call.args, 2) do
			for _, ref in Dependencies.references(call.args[index]) do
				table.insert(pending, ref)
			end
		end
	end
	local result: QueryReads = { queries = {}, state = {}, mutations = {} }
	local seen: Set = {}
	while #pending > 0 do
		local name = table.remove(pending) :: string
		if seen[name] then
			continue
		end
		seen[name] = true
		local target = statements[name]
		if name:match("^%$") then
			table.insert(result.state, name)
		elseif target and target.kind == "query" then
			table.insert(result.queries, name)
		elseif target and target.kind == "mutation" then
			table.insert(result.mutations, name)
		elseif target and target.kind == "value" then
			for _, ref in refs[name] do
				table.insert(pending, ref)
			end
		end
	end
	table.sort(result.queries)
	table.sort(result.state)
	table.sort(result.mutations)
	return result
end

function Dependencies.queryCycles(graph: { [string]: QueryReads }, order: { string }): { { string } }
	-- Kosaraju's algorithm keeps chains of queries off the call stack.
	local reverse: ReferenceMap = {}
	for name in graph do
		reverse[name] = {}
	end
	for name, reads in graph do
		for _, dependency in reads.queries do
			table.insert(reverse[dependency], name)
		end
	end
	local seen, finished = {}, {}
	for _, name in order do
		if not graph[name] then
			continue
		end
		local pending: { Visit } = { { name = name } }
		while #pending > 0 do
			local item = table.remove(pending) :: Visit
			if item.leaving then
				table.insert(finished, item.name)
			elseif not seen[item.name] then
				seen[item.name] = true
				table.insert(pending, { name = item.name, leaving = true })
				for _, dependency in graph[item.name].queries do
					table.insert(pending, { name = dependency })
				end
			end
		end
	end
	table.clear(seen)
	local cycles = {}
	for index = #finished, 1, -1 do
		local name = finished[index]
		local cycle = {}
		local pending = { name }
		while #pending > 0 do
			local target = table.remove(pending) :: string
			if not seen[target] then
				seen[target] = true
				table.insert(cycle, target)
				for _, dependency in reverse[target] do
					table.insert(pending, dependency)
				end
			end
		end
		if #cycle > 1 or (#cycle == 1 and table.find(graph[name].queries, name)) then
			table.sort(cycle)
			table.insert(cycles, cycle)
		end
	end
	return cycles
end

return Dependencies
