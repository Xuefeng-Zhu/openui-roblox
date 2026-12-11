# OpenUI Roblox

Render OpenUI Lang 1.0 as native Roblox GUI Instances. The package includes a pure Luau parser and runtime, an 84-component library, and a native view that accepts streamed responses. Rojo maps `src` to the OpenUI ModuleScript.

## Prerequisites

Install Roblox Studio on Windows or macOS to play the demo. Use the tested CLI versions, Lune 0.11.2 and Rojo 7.7.1. Install the release binaries on your PATH or install those versions with Rokit. [Roblox Studio setup](https://create.roblox.com/docs/studio/setup) · [Lune 0.11.2](https://github.com/lune-org/lune/releases/tag/v0.11.2) · [Rojo 7.7.1](https://github.com/rojo-rbx/rojo/releases/tag/v7.7.1) · [Rokit](https://github.com/rojo-rbx/rokit)

## Play the offline Studio demo

From the repository root, build the place.

```sh
rojo build demo.project.json -o OpenUIDemo.rbxl
```

Open `OpenUIDemo.rbxl` in Roblox Studio, press **Play**, and select **Dashboard**. With no server secret, the panel shows **OFFLINE REPLAY** and plays a recorded Nebius answer. Try **Crew form** to submit an offline edit, or **Supply shop** to read and update per-player inventory through server tools. Keys **1**, **2**, and **3** also select the examples.

## Install the module in your place

```sh
rojo build -o OpenUI.rbxm
```

In Studio, right-click **ReplicatedStorage** in Explorer, choose **Insert from File**, and select `OpenUI.rbxm`. The imported OpenUI ModuleScript is available as `game.ReplicatedStorage.OpenUI`.

## Status

Built for the Burn The Chat buildathon (Renderer track). Development continues; this section says what exists today.

**Implemented and tested headlessly (Lune, mocked Roblox Instances):**
- OpenUI Lang 1.0 streaming parser, evaluator, reactive state, diagnostics and prompt generator. Official conformance fixtures: Level 1 59/59, Level 2 12/12 (also 12/12 through the native renderer). Prompt output matches lang-core byte for byte on 5/5 cases.
- Native GUI renderer with stable identity across streamed re-renders, live edit/patch, light and dark themes, custom components, queries and mutations with Retry, forms with validation. All 84 bundled components mount.
- Chat layer: Chat Completions SSE parsing, a server module using `HttpService:RequestAsync`, RemoteEvent delivery to a client chat panel, server-side tools, Stop, Retry and edit turns. Three answers recorded from a live Nebius model are checked in under `examples/replays`.
- `lune run tests/run_all`: 211/211.

**Simplified:** charts, date entry, sliders and modals are basic presentations.

**In progress:** CI (StyLua, selene, luau-analyze, Lune suites), an accessibility pass, a Wally release and a demo video.

**Not yet verified in Roblox Studio:** everything above runs against a mocked Instance tree. Execution in Studio or a live experience, string `require` resolution in Roblox, real layout, device and gamepad focus, experience secrets and Roblox networking still need checking. The screenshots are HTML renders of the mock tree, not Roblox captures.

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
lune run tools/preview
```

The preview tool writes self-contained HTML under `out/preview`. The screenshots show the mock layout in headless Chromium. [Dashboard](docs/screenshots/dashboard.png) · [Form validation](docs/screenshots/validation.png) · [Query retry](docs/screenshots/query-retry.png) · [Light theme](docs/screenshots/light-theme.png)

## Live Studio chat demo

1. Run the Python relay with Python 3.10 or later, or use the container with `tools/` as the build context and `relay.Dockerfile` as the Dockerfile. Set `OPENUI_RELAY_TOKEN` to a private shared token and `OPENUI_API_KEY` (or `NEBIUS_API_KEY`) to the upstream key. The relay uses the Python standard library and listens on port 8788. The script binds to loopback by default and the container binds to all interfaces. Run it behind an HTTPS reverse proxy accessible to Roblox. Set `OPENUI_RELAY_UPSTREAM` to change the default Nebius provider URL. [Python relay](tools/stream_relay.py) · [Relay Dockerfile](tools/relay.Dockerfile)
2. In Studio, enable **Allow HTTP Requests** under **File → Experience Settings → Security**. Under **ServerScriptService → OpenUIDemo**, set the preconfigured `RelayURL` string attribute to your relay's HTTPS URL. The default model is `Qwen/Qwen3-30B-A3B-Instruct-2507`. Edit the `Model` attribute for other models.
3. Add `OPENUI_RELAY_TOKEN` as a Studio local secret for local play or an experience secret for a hosted experience. Scope it to the relay domain. Press **Play** and look for **LIVE · INCREMENTAL STREAMING** in the panel. [Roblox HTTP setup](https://create.roblox.com/docs/cloud-services/http-service) · [Roblox Secrets Store](https://create.roblox.com/docs/cloud-services/secrets)

| Panel label | Delivery |
| --- | --- |
| **OFFLINE REPLAY** | Replays checked-in answer deltas. The demo uses this mode when its live endpoint or server secret is unavailable. |
| **LIVE · INCREMENTAL STREAMING** | Default with `RelayURL`. The server long-polls a relay that reads provider SSE as it arrives, so the game can render while the upstream request is still running. |
| **LIVE · BUFFERED PLAYBACK** | Set `Transport` to `buffered`, set `BaseURL` to the provider URL, and add `OPENUI_API_KEY` scoped to the provider domain. `RequestAsync` waits for the entire SSE body, then the server plays back its deltas. |

The relay accepts authenticated `POST /streams` with a Chat Completions request and returns a stream ID. `GET /streams/{id}?from=0` long-polls for UTF-8 SSE text fragments and returns `chunks`, the next `next` cursor, `done`, and an optional error code. The cursor counts fragments, so retrying a poll with the same cursor can reread them. `DELETE /streams/{id}` releases the buffer and asks the upstream worker to stop. The Stop button immediately keeps the current UI on screen and discards later chunks. In buffered mode an already-running `RequestAsync` can finish in the background. In incremental mode the server releases the relay stream after any outstanding poll returns.

### Mount chat in your experience

In a server Script:

```luau
local HttpService = game:GetService("HttpService")
local storage = game:GetService("ReplicatedStorage")
local OpenUI = require(storage.OpenUI)
local remotes = OpenUI.ChatRemotes.create(storage)

OpenUI.OpenUIServer.start({
    remotes = remotes,
    relayURL = "https://your-relay.example.com",
    model = "Qwen/Qwen3-30B-A3B-Instruct-2507",
    getApiKey = function()
        return HttpService:GetSecret("OPENUI_RELAY_TOKEN")
    end,
})
```

In a LocalScript, mount the panel in an existing ScreenGui or Frame:

```luau
local storage = game:GetService("ReplicatedStorage")
local OpenUI = require(storage.OpenUI)
local chat = OpenUI.OpenUIChat.mount(screenGui, {
    remotes = OpenUI.ChatRemotes.fromFolder(storage:WaitForChild("OpenUIChatRemotes")),
    viewOptions = { theme = "dark" },
})
chat:send("Show my inventory", { edit = false })
```

Chat streams a new view progressively. Follow-up turns use **Edit last** by default, and **New view** starts a separate response. A button's `@ToAssistant` action includes its scoped form values and targets that button's view for editing once it completes. Set `{edit: false}` in the action context to start a new view. Chat applies a completed patch to the existing view, keeping compatible typed inputs. Stop and failed turns retain any partial new view and offer Retry. A failed edit keeps the previous view intact.

Register custom components in both the server Script and LocalScript before starting or mounting. The server generates its prompt from the active library and the `tools` registry. Each registry entry provides a `kind` of `query` or `mutation`, input and output schemas, and a `run(player, args)` handler. The handler should validate arguments and authorize the Roblox player before performing game operations. The demo validates the item name and stock server-side. Queries and mutations run when the client runtime evaluates `Query()` and `Mutation()`. [Demo registry](examples/studio-demo/DemoTools.luau)

### Verify live capture

Run the portable loopback check with Python and Lune. It starts a local upstream and the shipped relay with test credentials. The upstream sends its second event only after the Lune client confirms the first text is visible in the mock GUI.

```sh
python -B tests/loopback_stream.py
```

Start the relay locally and run the manual Lune smoke test in another shell with the same relay token. `OPENUI_BASE_URL` defaults to `http://127.0.0.1:8788`. The relay uses the provider key, and Lune sends the relay token.

```sh
python tools/stream_relay.py
lune run tests/live_smoke
lune run tests/live_smoke -- --record
lune run tools/bundle_replays
```

Use `OPENUI_SMOKE_MODE=buffered` with a direct OpenAI-compatible `OPENUI_BASE_URL` and provider key for a direct HTTP smoke test. Lune prints time to the first mounted mock Instance and final diagnostics. The checked-in captures came from the incremental relay. The dashboard replay screenshot shows the resulting mock chat panel in Chromium. Roblox Studio execution, experience secrets, native networking, device input and layout still need verification. [Live recordings](examples/replays) · [Recorded chat screenshot](docs/screenshots/chat-dashboard.png)

## License

MIT, see [LICENSE](LICENSE). The component library definition (`src/library/openui-library.json`) and the conformance fixtures (`tests/fixtures`) come from [thesysdev/openui](https://github.com/thesysdev/openui) under its MIT license; their notices are kept beside them.
