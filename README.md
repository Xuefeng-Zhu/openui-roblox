# OpenUI Roblox

Render OpenUI Lang 1.0 as native Roblox GUI Instances. The package includes a pure Luau parser and runtime, an 84-component library, and a native view that accepts streamed responses. Rojo maps `src` to the OpenUI ModuleScript.

## Mount a view

Run this in a LocalScript with a ScreenGui parented to the player's PlayerGui. Adjust the require path to your installation.

```luau
local OpenUI = require(game.ReplicatedStorage.OpenUI)

local view = OpenUI.mount(screenGui, {
    theme = "dark",
    onAction = function(event)
        if event.type == "continue_conversation" then
            print(event.humanFriendlyMessage, event.formState)
        elseif event.type == "open_url" then
            print(event.params.url)
        end
    end,
})

view:push('root = Stack([heading, reply])\n')
view:push('heading = CardHeader("Station operations", "Shift report")\n')
view:push('reply = Button("Review report", Action([@ToAssistant("Review the report")]))')
view:finish()

view:edit('heading = CardHeader("Station operations", "Shift complete")')
view.stateChanged:Connect(function(snapshot)
    print(snapshot.state, snapshot.forms)
end)
view.errors:Connect(function(diagnostics)
    for _, diagnostic in diagnostics do warn(diagnostic.message) end
end)
```

Use `view:setResponse(source)` for complete responses. `push` batches chunks until the next Heartbeat, and `finish` flushes any queued text. Pending nodes are omitted by default. Set `placeholders = true` to display a placeholder while a response is incomplete. `edit` merges a patch into the current response and keeps compatible Instances mounted.

Save progress with `view:getState()` and restore it with `view:setState(snapshot)`. `view:instanceFor("reply")` gives the control for a statement ID. `view:reset()` clears the response and state, and `view:destroy()` removes the view. The `view.action` signal carries the same event as `onAction`. Roblox hosts receive `open_url` as an event.

Supply query and mutation handlers as `tools = { provider = { toolName = handler } }`. A handler receives the evaluated arguments and may yield or raise an error. The view shows query progress and Retry, retaining the last successful result during a refresh or after a failed refresh.

## Themes and custom components

Choose `"light"`, `"dark"`, or a token override table such as `{ mode = "light", accent = Color3.fromRGB(39, 90, 199) }`. See [theme tokens](src/render/theme.luau) for the available colors, fonts, and spacing.

Call `OpenUI.register(name, schema, factory)` before mounting. A factory receives the current props, local state, active theme and injected Roblox environment. Use `ctx.part` to reuse native Instances, `ctx.mount` to render children, `ctx.bind` to register and write a field, `ctx.listen` for native events, and `ctx.dispatch` to run an action. Order positional props with `OpenUI.object(properties, keys)`. Generate the prompt with `OpenUI.Prompt.generate(view.library)` or `OpenUI.Prompt.generate(OpenUI.getLibrary())`. [InventorySlot example](examples/inventory_slot.luau)

## Verify locally

```sh
lune run tests/run_all
rojo build -o build/OpenUI.rbxm
lune run tools/preview
```

The preview tool writes self-contained HTML under `out/preview`. The screenshots show the mock layout in headless Chromium. [Dashboard](docs/screenshots/dashboard.png) · [Form validation](docs/screenshots/validation.png) · [Query retry](docs/screenshots/query-retry.png) · [Light theme](docs/screenshots/light-theme.png)
