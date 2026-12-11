# OpenUI Roblox

A pure Luau implementation of OpenUI Lang 1.0 for Roblox and Lune. The language core parses streamed responses, evaluates the component tree, and runs state, forms, actions and tools through a shared runtime.

```luau
local OpenUI = require("./OpenUI")
local parser = OpenUI.Parser.new()
parser:push('root = Stack([title])\n')
parser:push('title = TextContent("Hello, Roblox!")')
local frame = parser:finish()
print(frame.root)
```

Use `OpenUI.Runtime.new(options)` for interactive sessions. It accepts tool providers and host callbacks for frames, diagnostics and actions. For a custom LibrarySpec, pass the same library to the runtime and to `OpenUI.Prompt.generate(library, options)`.

## Development

```sh
lune run tests/run_all
lune run tools/gen_library --check
rojo build -o /tmp/OpenUI.rbxm
```

The Rojo project builds the library model. The Wally manifest declares `xuefeng-zhu/openui-roblox`. Native GUI rendering is planned for Phase 2 and model transport for Phase 3.
