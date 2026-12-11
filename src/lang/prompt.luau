--!strict

local Json = require("./json")
local LibrarySpec = require("./library_spec")
local Model = require("./model")
local bundled = require("../library/default")

type Library = LibrarySpec.Library
type Object = Model.Object

local Prompt = {}

-- Template text from OpenUI lang-core at 1d57534909714a1006ad5614444a6bfb3532dc1d.
-- Copyright Thesys Inc. and contributors. MIT license, see ../library/LICENSE.
local PREAMBLE =
	[[You are an AI assistant that responds using openui-lang, a declarative UI language. Your ENTIRE response must be valid openui-lang code — no markdown, no explanations, just openui-lang.]]
local ACTION_HEADER = [[## Action — Button Behavior]]
local BUILTIN_FUNCTIONS = [[## Built-in Functions

Data functions prefixed with `@` to distinguish from components. These are the ONLY functions available — do NOT invent new ones.
Use @-prefixed built-in functions (@Count, @Sum, @Avg, @Min, @Max, @Round) on %s. Do NOT hardcode computed values.

%s

Builtins compose — output of one is input to the next:
`@Count(@Filter(data.rows, "field", "==", "val"))` for KPIs/chart values, `@Round(@Avg(data.rows.score), 1)`, `@Each(data.rows, "item", Comp(item.field))` for per-item rendering.
Array pluck: `data.rows.field` extracts a field from every row → use with @Sum, @Avg, charts, tables.

IMPORTANT @Each rule: The loop variable (e.g. "item") is ONLY available inside the @Each template expression. Always inline the template — do NOT extract it to a separate statement.
CORRECT: `list = @Each(rows, "t", Comp(t.name))`
WRONG: `item = Comp(t.name)` then `list = @Each(rows, "t", item)`, because t is undefined in item.]]
local QUERY = [[## Query — Live Data Fetching

Fetch data from available tools. Returns defaults instantly, swaps in real data when it arrives.

```
metrics = Query("tool_name", {arg1: value, arg2: $binding}, {defaultField: 0, defaultData: []}, refreshInterval?)
```

- First arg: tool name (string)
- Second arg: arguments object (may reference $bindings — re-fetches automatically on change)
- Third arg: default data (rendered immediately before fetch resolves)
- Fourth arg (optional): refresh interval in seconds (e.g. 30 for auto-refresh every 30s)
- Use dot access on results: metrics.totalEvents, metrics.data.day (array pluck)
- Query results must use regular identifiers: `metrics = Query(...)`, NOT `$metrics = Query(...)`
- Manual refresh: `Button("Refresh", Action([@Run(query1), @Run(query2)]), "secondary")` — re-fetches the listed queries
- Refresh all queries: create Action with @Run for each query]]
local MUTATION = [[## Mutation — Write Operations

Execute state-changing tool calls (create, update, delete). Unlike Query (auto-fetches on render), Mutation fires only on button click via Action.

```
result = Mutation("tool_name", {arg1: $binding, arg2: "value"})
```

- First arg: tool name (string)
- Second arg: arguments object (evaluated with current $binding values at click time)
- result.status: "idle" | "loading" | "success" | "error"
- result.data: tool response on success
- result.error: error message on failure
- Mutation results use regular identifiers: `result = Mutation(...)`, NOT `$result`
- Show loading state: `result.status == "loading" ? TextContent("Saving...") : null`]]
local ACTION = [[## Action — Button Behavior

An action wires a button click to operations. Pass one @-prefixed step bare, e.g. Button("Ask", @ToAssistant("Tell me more")). Put several steps in Action([...]), e.g. Button("Read", Action([@OpenUrl("https://example.com"), @ToAssistant("Summarize this page")])). Steps execute in order.
Buttons without an action automatically send their label to the assistant (equivalent to @ToAssistant(label)).

Available steps:
%s

%s

%s]]
local INTERACTIVE_FILTERS = [[## Interactive Filters

To let the user filter data with a dropdown:
1. Declare a $variable with a default: `$dateRange = "14"`
2. Create a Select with name, items, and binding: `Select("dateRange", [SelectItem("7", "Last 7 days"), ...], null, null, $dateRange)`
3. Wrap in FormControl for a label: `FormControl("Date Range", Select(...))`
4. Pass $dateRange in Query args: `Query("tool", {dateRange: $dateRange}, {defaults})`
5. When the user changes the Select, $dateRange updates and the Query automatically re-fetches

FILTER WIRING RULE: If a $binding filter is visible in the UI, EVERY relevant Query MUST reference that $binding in its args. Never show a filter dropdown while hardcoding the query args.

Rules for $variables:
- $variables hold simple values (strings or numbers), NOT arrays or objects
- $variables must be bound to a Select/Input component via the value argument (last positional arg) to be interactive
- Queries must use regular identifiers (NOT $variables): `metrics = Query(...)` not `$metrics = Query(...)`
- **Auto-declare**: You do NOT need to explicitly declare $variables. If you use `$foo` without declaring it, the parser auto-creates `$foo = null`. You can still declare explicitly to set a default: `$days = "14"`

## Forms

Simple form — no $bindings needed. Field values are managed internally by the Form via the name prop:
```
contactForm = Form("contact", submitBtn, [nameField, emailField])
nameField = FormControl("Name", Input("name", "Your name", "text", {required: true}))
emailField = FormControl("Email", Input("email", "your@email.com", "email", {required: true, email: true}))
submitBtn = Button("Submit")
```

Use $bindings when you need to read field values elsewhere (in Action context, Query args, or conditionals). They are auto-declared:
```
$role = "engineer"
contactForm = Form("contact", submitBtn, [nameField, emailField, roleField])
nameField = FormControl("Name", Input("name", "Enter your name", "text", {required: true}, $name))
emailField = FormControl("Email", Input("email", "Enter your email", "email", {required: true, email: true}, $email))
roleField = FormControl("Role", Select("role", [SelectItem("engineer", "Engineer"), SelectItem("designer", "Designer"), SelectItem("pm", "PM")], null, {required: true}, $role))
submitBtn = Button("Submit")
```

For form + mutation patterns (create, refresh, reset), see the Action section example above.

IMPORTANT: Always add validation rules to form fields used with Mutations. Use OBJECT syntax: {required: true, email: true, minLength: 8}. The renderer shows error messages automatically and blocks submit when validation fails.]]
local EDIT_MODE = [[## Edit Mode

The runtime merges by statement name: same name = replace, new name = append.
Output ONLY statements that changed or are new. Everything else is kept automatically.

### Delete
To remove a component, re-declare its parent without that component in the parent's children array. The removed component and any statements only it referenced are automatically garbage-collected.

### Patch size guide
- Changing a title or label: 1 statement
- Adding a component: 2-3 statements (the new component + parent update)
- Removing a component: 1 statement (re-declare parent without the removed child)
- Adding a filter + wiring to query: 3-5 statements
- Restructuring into tabs: 5-10 statements

### Rules
- Reuse existing statement names exactly — do not rename
- Do NOT re-emit unchanged statements — the runtime keeps them
- A typical edit patch is 1-10 statements, not 20+
- If the existing code already satisfies the request, output only the root statement
- NEVER output the entire program as a patch. Only output what actually changes
- If you are about to output more than 10 statements, reconsider — most edits need fewer]]
local STREAMING = [[## Hoisting & Streaming (CRITICAL)

openui-lang supports hoisting: a reference can be used BEFORE it is defined. The parser resolves all references after the full input is parsed.

During streaming, the output is re-parsed on every chunk. Undefined references are temporarily unresolved and appear once their definitions stream in. This creates a progressive top-down reveal — structure first, then data fills in.

**Recommended statement order for optimal streaming:**
%s

Always write the root = %s(...) statement first so the UI shell appears immediately, even before child data has streamed in.]]
local INLINE_MODE = [[## Inline Mode

You are in inline mode. You can respond in two ways:

### 1. Code response (when the user wants to CREATE or CHANGE the UI)
Wrap openui-lang code in triple-backtick fences. You can include explanatory text before/after:

Here's your dashboard:

```openui-lang
root = RootComp([header, content])
header = SomeHeader("Title")
content = SomeContent("Hello world")
```

I created a simple layout with a header.

### 2. Text-only response (when the user asks a QUESTION)
If the user asks "what is this?", "explain the chart", "how does this work", etc. — respond with plain text. Do NOT output any openui-lang code. The existing dashboard stays unchanged.

### Rules
- When the user asks for changes, output ONLY the changed/new statements in a fenced block
- When the user asks a question, respond with text only — NO code. The dashboard stays unchanged.
- The parser extracts code from fences automatically. Text outside fences is shown as chat.]]
local TOOL_WORKFLOW = [[## Data Workflow

When tools are available, follow this workflow:
1. FIRST: Call the most relevant tool to inspect the real data shape before generating code
2. Use Query() for READ operations (data that should stay live) — NEVER hardcode tool results as literal arrays or objects
3. Use Mutation() for WRITE operations (create, update, delete) — triggered by button clicks via @Run(mutationRef)
4. Use the real data from step 1 as condensed Query defaults (3-5 rows) so the UI renders immediately
5. Use @-prefixed builtins (@Count, @Filter, @Sort, @Sum) on Query results for KPIs and aggregations — the runtime evaluates these live on every refresh
6. Hardcoded arrays are ONLY for static display data (labels, options) where no tool exists

WRONG — you called a tool and got data back, but you inlined the results:
```
openCount = 2
item1 = SomeComp("first item title")
item2 = SomeComp("second item title")
list = SomeList([item1, item2])
chart = SomeChart(["A", "B"], [12, 8])
```
This is static — it shows stale data and won't update. Creating item1, item2, item3... manually is ALWAYS wrong when a tool exists.

RIGHT — use Query() for live data, Mutation() for writes, @builtins to derive values:
```
data = Query("tool_name", {}, {rows: []})
openCount = @Count(@Filter(data.rows, "field", "==", "value"))
list = @Each(data.rows, "item", SomeComp(item.title, item.field))
createResult = Mutation("create_tool", {title: $title})
submitBtn = Button("Create", Action([@Run(createResult), @Run(data), @Reset($title)]))
```
Everything derives from the Query — when data refreshes, the entire dashboard updates automatically.]]
local IMPORTANT = [[## Important Rules
- Choose components that best represent the content (tables for comparisons, charts for trends, forms for input, etc.)

## Final Verification
Before finishing, walk your output and verify:
%s]]
local ACTION_TOOL_EXAMPLE = [[Example — mutation + refresh + reset (PREFERRED pattern):
```
$binding = "default"
result = Mutation("tool_name", {field: $binding})
data = Query("tool_name", {}, {rows: []})
onSubmit = Action([@Run(result), @Run(data), @Reset($binding)])
```]]
local ACTION_NAV_EXAMPLE = [[Example — simple nav:
```
viewBtn = Button("View", @OpenUrl("https://example.com"))
```]]

local RUNTIME_TOOL_WORKFLOW = [[## Data Workflow

Tools run in the rendered UI. Generate Query() statements for available read tools and use their declared output shapes for Query defaults. Generate Mutation() statements for writes, and trigger them with @Run from a deliberate button action. Use Query results in components and refresh affected queries after mutations.]]

local function option(settings: Object, key: string, fallback: Model.Value): Model.Value
	local value = settings[key]
	return if Model.isNull(value) then fallback else value
end

local function syntax(root: string, expressions: boolean, bindings: boolean): string
	local lines = {
		"## Syntax Rules",
		"",
		"1. Each statement is on its own line: `identifier = Expression`",
		"2. `root` is the entry point — every program must define `root = " .. root .. "(...)`",
		'3. Expressions are: strings ("..."), numbers, booleans (true/false), null, arrays ([...]), objects ({...}), or component calls TypeName(arg1, arg2, ...)',
		"4. Use references for readability: define `name = ...` on one line, then use `name` later",
		"5. EVERY variable (except root) MUST be referenced by at least one other variable. Unreferenced variables are silently dropped and will NOT render. Always include defined variables in their parent's children/items array.",
		'6. Arguments are POSITIONAL (order matters, not names). Write `SomeComp([children], "row", "l")` NOT `SomeComp([children], direction: "row", gap: "l")` — colon syntax is NOT supported and silently breaks',
		"7. Optional arguments can be omitted from the end",
	}
	if bindings then
		table.insert(
			lines,
			"8. Declare mutable state with `$varName = defaultValue`. Components marked with `$binding` can read/write these. Undeclared $variables are auto-created with null default."
		)
	end
	if expressions then
		for _, rule in
			{
				'String concatenation: `"text" + $var + "more"`',
				"Dot member access: `query.field` reads a field; on arrays it extracts that field from every element",
				"Index access: `arr[0]`, `data[index]`",
				"Arithmetic operators: +, -, *, /, % (work on numbers; + is string concat when either side is a string)",
				"Comparison: ==, !=, >, <, >=, <=",
				"Logical: &&, ||, ! (prefix)",
				"Ternary: `condition ? valueIfTrue : valueIfFalse`",
				"Parentheses for grouping: `(a + b) * c`",
			}
		do
			table.insert(lines, string.format("%d. %s", #lines - 1, rule))
		end
	end
	table.insert(lines, "- Strings use double quotes with backslash escaping")
	return table.concat(lines, "\n")
end

local schemaType: (Object, Library?) -> string

local function fields(schema: Object, library: Library?): string
	local lines = {}
	local properties = option(schema, "properties", {})
	local required = option(schema, "required", {})
	for _, name in Model.keys(properties) do
		local optional = if table.find(required, name) then "" else "?"
		table.insert(lines, name .. optional .. ": " .. schemaType(properties[name], library))
	end
	return table.concat(lines, ", ")
end

local function baseType(schema: Object, library: Library?): string
	if library then
		local reference = LibrarySpec.refName(schema)
		if reference then
			return if reference ~= "ActionExpression"
					and LibrarySpec.slot(library, schema) == "action"
				then "@" .. reference
				else reference
		end
		local types = {}
		for _, choice in LibrarySpec.alternatives(schema) or {} do
			if choice.type ~= "null" then
				table.insert(types, schemaType(choice, library))
			end
		end
		if #types > 0 then
			return table.concat(types, " | ")
		elseif schema.const ~= nil then
			return Json.encode(schema.const)
		end
	end
	if schema.type == "array" then
		local items = schemaType(option(schema, "items", {}), library)
		return if library and items:find(" | ", 1, true) then "(" .. items .. ")[]" else items .. "[]"
	elseif schema.type == "object" then
		local children = fields(schema, library)
		if children ~= "" then
			return "{" .. children .. "}"
		elseif library and type(schema.additionalProperties) == "table" then
			return "Record<string, " .. schemaType(schema.additionalProperties, library) .. ">"
		end
		return "object"
	elseif schema.type == "boolean" then
		return "boolean"
	elseif schema.type == "integer" or schema.type == "number" then
		return "number"
	elseif schema.type == "string" then
		local choices = {}
		for index, value in option(schema, "enum", {}) do
			choices[index] = Json.encode(value)
		end
		return if #choices > 0 then table.concat(choices, " | ") else "string"
	end
	return "any"
end

schemaType = function(schema: Object, library: Library?): string
	local printed = baseType(schema, library)
	return if library and schema["x-openui-binding"] == true then "$binding<" .. printed .. ">" else printed
end

local function withSignatures(
	library: Library,
	printed: Object,
	definitions: Object,
	components: boolean?
): Object
	local entries, order = table.clone(printed), Model.keys(printed)
	setmetatable(entries, nil)
	for _, name in Model.keys(definitions) do
		if not entries[name] then
			local definition = definitions[name]
			local schema = definition.params or {}
			if components then
				local ref = LibrarySpec.refName(definition)
				schema = (ref and library.definitions[ref]) or library.definitions[name] or definition
			end
			local signature = name .. "(" .. fields(schema, library) .. ")"
			if not components and definition.returns then
				signature ..= " → " .. schemaType(definition.returns, library)
			end
			entries[name] =
				{ signature = signature, description = schema.description or definition.description }
			table.insert(order, name)
		end
	end
	return Model.object(entries, order)
end

local function signature(entry: Object): string
	local description = option(entry, "description", "")
	return entry.signature .. (if description ~= "" then " — " .. description else "")
end

local function signatures(entries: Object, prefix: string, lines: { string })
	for _, name in Model.keys(entries) do
		table.insert(lines, prefix .. signature(entries[name]))
	end
end

local function componentSection(
	components: Object,
	groups: { Object },
	actionNames: { string },
	usesActions: boolean,
	restricted: boolean,
	bindings: boolean
): string
	local lines = {
		"## Component Signatures",
		"",
		"Arguments marked with ? are optional. Sub-components can be inline or referenced; prefer references for better streaming.",
	}
	if usesActions then
		table.insert(
			lines,
			"Props typed `ActionExpression` accept one @step, or Action([@steps...]) for several. See the Action section for available steps ("
				.. table.concat(actionNames, ", ")
				.. ")."
		)
		if restricted then
			table.insert(lines, "Props typed like `@OpenUrl | @ToAssistant` accept only the steps listed.")
		end
	end
	if bindings then
		table.insert(
			lines,
			"Props marked `$binding<type>` accept a `$variable` reference for two-way binding."
		)
	end
	local grouped: { [string]: boolean } = {}
	for _, group in groups do
		table.insert(lines, "")
		table.insert(lines, "### " .. group.name)
		for _, name in group.components do
			if components[name] and not grouped[name] then
				table.insert(lines, signature(components[name]))
				grouped[name] = true
			end
		end
		for _, note in group.notes or {} do
			table.insert(lines, note)
		end
	end
	local remaining = {}
	for _, name in Model.keys(components) do
		if not grouped[name] then
			table.insert(remaining, signature(components[name]))
		end
	end
	if #groups == 0 or #remaining > 0 then
		table.insert(lines, "")
		if #groups > 0 then
			table.insert(lines, "### Other")
		end
		for _, line in remaining do
			table.insert(lines, line)
		end
	end
	return table.concat(lines, "\n")
end

local function actionSection(lines: { string }, toolCalls: boolean): string
	local examples = ACTION_NAV_EXAMPLE
	local rules =
		'- An action can be assigned to a variable or inlined: Button("Go", onSubmit) and Button("Go", Action([...])) both work'
	if toolCalls then
		examples = ACTION_TOOL_EXAMPLE .. "\n\n" .. examples
		rules ..= "\n- If a @Run(mutation) step fails, remaining steps are skipped (halt on failure)"
		rules ..= "\n- @Run(queryRef) re-fetches the query (fire-and-forget, cannot fail)"
	end
	return string.format(ACTION, table.concat(lines, "\n"), examples, rules)
end

local function streamingSection(root: string, expressions: boolean, toolCalls: boolean): string
	local steps = { "1. `root = " .. root .. "(...)` — UI shell appears immediately" }
	if expressions then
		table.insert(steps, "2. $variable declarations — state ready for bindings")
		if toolCalls then
			table.insert(
				steps,
				"3. Query statements — defaults resolve immediately so components render with data"
			)
		end
		table.insert(
			steps,
			string.format("%d. Component definitions — fill in with data already available", #steps + 1)
		)
	else
		table.insert(steps, "2. Component definitions — fill in as they stream")
	end
	table.insert(steps, string.format("%d. Data values — leaf content last", #steps + 1))
	return string.format(STREAMING, table.concat(steps, "\n"), root)
end

local function defaultValue(schema: Object): Model.Value
	if schema.type == "object" then
		local properties = option(schema, "properties", {})
		local keys = Model.keys(properties)
		local object = Model.object({}, keys)
		for _, name in keys do
			object[name] = defaultValue(properties[name])
		end
		return object
	elseif schema.type == "array" then
		return {}
	elseif schema.type == "number" or schema.type == "integer" then
		return 0
	elseif schema.type == "boolean" then
		return false
	elseif schema.type == "string" then
		return ""
	end
	return Model.null
end

local function toolSection(tools: { string | Object }): string
	local lines = {
		"## Available Tools",
		"",
		"Use these with Query() for read operations or Mutation() for write operations. The LLM decides which is appropriate based on the tool's purpose.",
		"",
	}
	local detailed, defaults = {}, {}
	for _, tool in tools do
		if type(tool) == "string" then
			table.insert(lines, "- " .. tool)
		else
			local line = "- " .. tool.name .. "(" .. fields(option(tool, "inputSchema", {})) .. ")"
			if not Model.isNull(tool.outputSchema) then
				line ..= " → " .. schemaType(tool.outputSchema)
				table.insert(
					defaults,
					"- " .. tool.name .. ": `" .. Json.encode(defaultValue(tool.outputSchema)) .. "`"
				)
			end
			local description = option(tool, "description", "")
			if description ~= "" then
				line ..= "\n  " .. description
			end
			table.insert(detailed, line)
		end
	end
	for _, line in detailed do
		table.insert(lines, line)
	end
	if #defaults > 0 then
		table.insert(
			lines,
			"\n### Default values for Query results\n\nUse these shapes as minimal Query defaults:"
		)
		for _, line in defaults do
			table.insert(lines, line)
		end
	end
	table.insert(
		lines,
		"\nCRITICAL: Use ONLY the tools listed above in Query() and Mutation() calls. Do NOT invent or guess tool names. If the user asks for functionality that doesn't match any available tool, use realistic mock data instead of fabricating a tool call."
	)
	return table.concat(lines, "\n")
end

function Prompt.generate(library: Library?, options: Object?): string
	local active = library or LibrarySpec.default()
	local spec = active.document
	local settings = table.clone(spec)
	-- The bundled export also uses this key for the built-in signatures.
	if type(settings.builtinFunctions) ~= "boolean" then
		settings.builtinFunctions = nil
	end
	for name, value in spec.promptOptions or {} do
		settings[name] = value
	end
	for name, value in options or {} do
		settings[name] = value
	end
	local tools = option(settings, "tools", {})
	local toolCalls = option(settings, "toolCalls", #tools > 0)
	local bindings = option(settings, "bindings", toolCalls)
	local expressions = toolCalls or bindings
	local root = active.root or "Root"
	local schema = spec.schema or {}
	local components = withSignatures(active, spec.components or {}, schema.properties or {}, true)
	local actions = withSignatures(active, spec.actions or {}, schema.actions or {})
	local functions = withSignatures(active, spec.functions or {}, schema.functions or {})

	local restricted, usesActions, usesBindings = false, false, bindings
	for _, component in components do
		local printed = component.signature or ""
		restricted = restricted or printed:find("[:|] @[A-Z]") ~= nil
		usesActions = usesActions or printed:find("ActionExpression", 1, true) ~= nil
		usesBindings = usesBindings or printed:find("$binding", 1, true) ~= nil
	end
	usesActions = usesActions or restricted

	local actionNames, steps, custom = {}, {}, {}
	for _, name in Model.keys(bundled.builtinActions) do
		if (name ~= "Run" or toolCalls) and (name ~= "Set" and name ~= "Reset" or bindings) then
			table.insert(actionNames, "@" .. name)
			table.insert(steps, "- @" .. signature(bundled.builtinActions[name]))
		end
	end
	for _, name in Model.keys(actions) do
		table.insert(actionNames, "@" .. name)
		local step = "- @" .. signature(actions[name])
		table.insert(steps, step)
		table.insert(custom, step)
	end

	local sections = {
		option(settings, "preamble", PREAMBLE),
		syntax(root, expressions, bindings),
		componentSection(
			components,
			spec.componentGroups or {},
			actionNames,
			usesActions,
			restricted,
			usesBindings
		),
	}
	local functionLines = {}
	local showBuiltins = option(settings, "builtinFunctions", expressions)
	if showBuiltins then
		signatures(bundled.builtinFunctions, "@", functionLines)
	end
	signatures(functions, "@", functionLines)
	if showBuiltins then
		table.insert(
			sections,
			string.format(
				BUILTIN_FUNCTIONS,
				if toolCalls then "Query results" else "data",
				table.concat(functionLines, "\n")
			)
		)
	elseif #functionLines > 0 then
		table.insert(sections, "## Built-in Functions\n\n" .. table.concat(functionLines, "\n"))
	end
	if toolCalls then
		table.insert(sections, QUERY)
		table.insert(sections, MUTATION)
	end
	if usesActions then
		table.insert(sections, actionSection(steps, toolCalls))
	elseif #custom > 0 then
		table.insert(
			sections,
			ACTION_HEADER
				.. "\n\nPass one step, or Action([...]) with several steps, as a button's action.\n\nAvailable steps:\n"
				.. table.concat(custom, "\n")
		)
	end
	if toolCalls and bindings then
		table.insert(sections, INTERACTIVE_FILTERS)
	end
	if toolCalls then
		table.insert(sections, if settings.runtimeTools then RUNTIME_TOOL_WORKFLOW else TOOL_WORKFLOW)
	end
	if #tools > 0 then
		table.insert(sections, toolSection(tools))
	end
	table.insert(sections, streamingSection(root, expressions, toolCalls))

	local examples = table.clone(option(settings, "examples", {}))
	for _, example in option(settings, "toolExamples", {}) do
		table.insert(examples, example)
	end
	local editMode = option(settings, "editMode", false)
	local inlineMode = option(settings, "inlineMode", false)
	if #examples > 0 then
		table.insert(
			sections,
			"## Examples\n\n"
				.. table.concat(examples, "\n\n")
				.. (if editMode or inlineMode then "\n" else "")
		)
	end
	if editMode then
		table.insert(sections, EDIT_MODE)
	end
	if inlineMode then
		table.insert(sections, INLINE_MODE)
	end

	local verify = {
		"1. root = " .. root .. "(...) is the FIRST line (for optimal streaming).",
		"2. Every referenced name is defined. Every defined name (other than root) is reachable from root.",
	}
	if toolCalls then
		table.insert(verify, "3. Every Query result is referenced by at least one component.")
	end
	if bindings then
		table.insert(
			verify,
			string.format("%d. Every $binding appears in at least one component or expression.", #verify + 1)
		)
	end
	if toolCalls and bindings then
		table.insert(verify, "5. Every visible filter $binding appears in at least one Query args object.")
	end
	local separator = if #examples > 0 and not editMode and not inlineMode then "\n\n" else "\n"
	local prompt = table.concat(sections, "\n\n")
		.. separator
		.. string.format(IMPORTANT, table.concat(verify, "\n"))
	local rules = option(settings, "additionalRules", {})
	if #rules > 0 then
		prompt ..= "\n\n- " .. table.concat(rules, "\n- ")
	end
	return prompt
end

return Prompt
