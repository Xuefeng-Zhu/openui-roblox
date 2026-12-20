# OpenUI Roblox

Render OpenUI Lang 1.0 as native Roblox GUI Instances. The package includes a pure Luau parser and runtime, an 84-component library, and a native view that accepts streamed responses. Rojo maps `src` to the OpenUI ModuleScript.

## Prerequisites

Install Roblox Studio on Windows or macOS to play the demo. Use the tested CLI versions, Lune 0.11.2 and Rojo 7.7.1. Install the release binaries on your PATH or install those versions with Rokit. [Roblox Studio setup](https://create.roblox.com/docs/studio/setup) · [Lune 0.11.2](https://github.com/lune-org/lune/releases/tag/v0.11.2) · [Rojo 7.7.1](https://github.com/rojo-rbx/rojo/releases/tag/v7.7.1) · [Rokit](https://github.com/rojo-rbx/rokit)

## Play the offline Studio demo

From the repository root, build the place.

```sh
rojo build demo.project.json -o OpenUIDemo.rbxl
```

The place includes the renderer, recorded responses, custom inventory control and per-player tools. It needs no external packages, credentials, HTTP access or downloaded assets for these steps.

1. Open `OpenUIDemo.rbxl` in Studio. Set the **Transport** attribute on **ServerScriptService → OpenUIDemo** to `offline` to skip credential lookup. Open **Output**, press **Play** and check for **OFFLINE REPLAY**.
2. Select **Crew form** (key **2**). Watch **Crew Registration** appear while the rest of the form loads. Wait for streaming to finish.
3. Type `Beacon` and `ada@example.org`, choose **Day Shift** and click **Submit**. The same form should show **Crew details received** and **Registered Beacon**. The server reads the callsign from the submitted form. Callsigns containing characters outside ASCII letters, digits, underscores and hyphens get a generic confirmation.
4. Select **Supply shop** (key **3**). Wait for **Med kit ×8**, then click **Reserve Med Kit** once. The server updates stock and the refreshed query should show **Med kit ×7**. Check Output for client and server errors. Stock resets when the player leaves.

**Dashboard** (key **1**) plays the recorded station overview.

The full-screen demo and Hello LocalScripts hide Roblox chat and the player list while their ScreenGui is mounted. They restore the overlays they hid when the ScreenGui is destroyed. Mounting OpenUI on its own leaves CoreGui settings unchanged.

## Install the module and render Hello

Build the standalone model from the repository root.

```sh
rojo build -o OpenUI.rbxm
```

In a new Studio Baseplate, right-click **ReplicatedStorage** in Explorer, choose **Insert from File**, and select `OpenUI.rbxm`. Keep the imported ModuleScript named **OpenUI** with its children. The model includes the library and runtime resources. No demo scripts, plugins or server setup are required.

Create a **LocalScript** under **StarterPlayer → StarterPlayerScripts** and paste [the Hello smoke test](tests/hello.client.luau) into it. Press **Play**. Expect a visible **Hello** label and `OpenUI Hello passed` in Output with no errors. The script creates its own ScreenGui and checks the native label class, text, placement and size.

## Status

Built for the Burn The Chat Renderer track. The headless suite covers 59 language fixtures and 12 interactions exercised both at runtime and through mock Roblox controls. Four prompt snapshots compare output with lang-core byte for byte. A fifth test covers a custom library. See the [CI runs](https://github.com/Xuefeng-Zhu/openui-roblox/actions) for current totals.

- The mock checks native size, visibility and selected layout properties across all 84 bundled widget signatures and all five optional `Input` types. Password inputs draw bullets over the hidden native editing text. Tables paginate 100 rows at a time and report when they exceed the 16-column display limit.
- Streamed action buttons become available when generation finishes. Regression tests cover exact page-event state across chunk boundaries, ticket-form reset, invalid chat edits and the recorded supply-shop reservation.
- `@Sort` uses Unicode CLDR collation data. Six generated cases compare 2,158 inputs with Node's English sorting, including canonical equivalents, Latin, Greek, Cyrillic, digits and punctuation.
- Live chat defaults to a direct provider stream in Studio. Published servers use a configured relay for incremental delivery. The WebStreamClient mock and relay HTTP loopback verify that the first label is visible before upstream completion. The offline demo bundles three recordings from Nebius. [Roblox streaming availability](https://devforum.roblox.com/t/http-streaming-now-supports-server-sent-events-in-studio/3905367/1)
- CI checks both clean-checkout Rojo builds, the demo script classes and placement, the generated library, StyLua, the Lune suites and the HTTP loopback. [CI workflow](.github/workflows/ci.yml)

Studio Play, native layout and input, string `require` resolution, experience secrets and Roblox networking still need Studio verification. The screenshots show HTML renders of the mock tree. Screen-reader behavior, a Wally release and a short demo video remain open.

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

view.stateChanged:Connect(function(snapshot)
    print(snapshot.state, snapshot.forms)
end)
view.errors:Connect(function(diagnostics)
    for _, diagnostic in diagnostics do warn(diagnostic.message) end
end)

local heartbeat = game:GetService("RunService").Heartbeat
view:push('root = Stack([heading, reply])\n')
heartbeat:Wait()
view:push('heading = TextContent("Station operations")\n')
heartbeat:Wait()
local heading = assert(view:instanceFor("heading"))
assert(heading.Text == "Station operations" and heading.Visible)
view:push('reply = Button("Review report", Action([@ToAssistant("Review the report")]))')
heartbeat:Wait()
view:finish()

view:edit('heading = TextContent("Shift complete")')
```

Use `view:setResponse(source)` for complete responses. `push` batches chunks until the next Heartbeat, and `finish` flushes any queued text. An incomplete action or object key can keep the previous rendering of that statement until more text arrives.

Fields accept edits when their call closes, even while the rest of the response streams. Inside a call that is still streaming, a binding slot such as `value` or a Modal `open` accepts edits once a comma follows it. Whitespace alone does not settle a binding. Later defaults preserve user edits. Set `placeholders = true` to display a placeholder while a response is incomplete.

`edit` merges a patch into the current response and keeps compatible Instances mounted. Independent queries and mutations remain until explicitly deleted with `name = null`. Chat pauses polling while an edit is pending. A fresh response started with `setResponse` or a new `push` after completion resets mutation status and runs queries again at completion.

Save progress with `view:getState()` and restore it with `view:setState(snapshot)`. `view:instanceFor("reply")` gives the control for a statement ID. `view:reset()` clears the response and state, and `view:destroy()` removes the view.

Form submissions include only mounted fields. Removed fields keep their drafts for reinsertion. Form mutations and host submissions validate all fields regardless of button style. A secondary or tertiary button whose `@ToAssistant` message carries no context, such as Back or Cancel in any language, sends without validating the form. Query refreshes and resets also bypass validation. The `view.action` signal carries the same event as `onAction`. Roblox hosts receive `open_url` as an event.

The bundled `@Sort` tables fall back to code point order for unsupported scripts. To supply locale-specific ordering, clone the library with `local library = table.clone(OpenUI.getLibrary())`, set `library.compareStrings` and pass `{ library = library }` to `OpenUI.mount`. The callback takes two strings and returns a negative number, zero or a positive number for less than, equal or greater than. Numeric pairs still use numeric order.

Supply query and mutation handlers as `tools = { provider = { toolName = handler } }`. A handler receives the evaluated arguments and may yield or raise an error. The view shows query progress and Retry, retaining the last successful result during a refresh or after a failed refresh.

## Use the native controls

- Drag a slider with a mouse or touch. A selected slider steps with Left/Right or the gamepad shoulder buttons. Home and End move to its limits. Space or gamepad A changes which thumb a range slider adjusts.
- Open the DatePicker calendar to pick a single date or the two ends of a range. The text field also accepts an ISO date or a range written as `YYYY-MM-DD / YYYY-MM-DD`.
- In an open modal, Tab and Shift+Tab cycle through its controls. A gamepad stays within the dialog. Use Close, the backdrop, Escape or gamepad B to dismiss it.
- Charts label their axes. Stacked bars accumulate positive and negative values separately from zero. Large line, area and scatter series retain end samples and bucket extrema. Bar charts show bucket averages when a series needs more than 64 category slots.

## Themes and custom components

Choose `"light"`, `"dark"`, or a token override table such as `{ mode = "light", accent = Color3.fromRGB(39, 90, 199) }`. See [theme tokens](src/render/theme.luau) for the available colors, fonts, and spacing.

Call `OpenUI.register(name, schema, factory)` before mounting. A factory receives the current props, local state, active theme and injected Roblox environment. Use `ctx.part` to reuse native Instances, `ctx.mount` to render children, `ctx.bind` to register and write a field, `ctx.listen` for native events, and `ctx.dispatch` to run an action. Order positional props with `OpenUI.object(properties, keys)`. Generate the prompt with `OpenUI.Prompt.generate(view.library)` or `OpenUI.Prompt.generate(OpenUI.getLibrary())`. [InventorySlot example](examples/inventory_slot.luau)

## Verify locally
[OpenUI Lang conformance](CONFORMANCE.md)

```sh
lune run tests/run_all
lune run tools/preview
```

The preview tool writes self-contained HTML under `out/preview`. The screenshots show the mock layout in headless Chromium. [Dashboard](docs/screenshots/dashboard.png) · [Form validation](docs/screenshots/validation.png) · [Query retry](docs/screenshots/query-retry.png) · [Light theme](docs/screenshots/light-theme.png)

## Live Studio chat demo

1. In Studio, enable **Allow HTTP Requests** under **File → Experience Settings → Security**. The demo's `BaseURL` and `Model` attributes under **ServerScriptService → OpenUIDemo** default to Nebius and `Qwen/Qwen3-30B-A3B-Instruct-2507`. [Roblox HTTP setup](https://create.roblox.com/docs/cloud-services/http-service)
2. Add `OPENUI_API_KEY` as a Studio local secret scoped to the provider domain. Leave `Transport` at `auto` and press **Play**. The Studio server Script sends an authenticated POST to the provider with `HttpService:CreateWebStreamClient` and parses SSE from the incoming raw chunks. Roblox limits this API to Studio. [Roblox Secrets Store](https://create.roblox.com/docs/cloud-services/secrets) · [WebStreamClient API](https://create.roblox.com/docs/reference/engine/classes/HttpService#CreateWebStreamClient) · [Roblox streaming availability](https://devforum.roblox.com/t/http-streaming-now-supports-server-sent-events-in-studio/3905367/1)
3. For incremental delivery in a published experience or a streaming fallback in Studio, run the standard-library relay with Python 3.10+ or use the Dockerfile in `tools/`. Set `OPENUI_RELAY_TOKEN` and the relay's own `OPENUI_API_KEY` or `NEBIUS_API_KEY`. Serve port 8788 behind an HTTPS reverse proxy, set the demo's `RelayURL` to that URL, and add a Studio or experience secret named `OPENUI_RELAY_TOKEN` scoped to the relay domain. Set `OPENUI_RELAY_UPSTREAM` on the relay to change its provider URL. [Python relay](tools/stream_relay.py) · [Relay Dockerfile](tools/relay.Dockerfile)

| Panel label | Delivery |
| --- | --- |
| **OFFLINE REPLAY** | Replays checked-in answer deltas. The demo uses this mode without live credentials or with `Transport=offline`. |
| **LIVE · DIRECT STREAMING (AUTO)** | Studio tries the provider stream first. For availability failures before a stream opens, it tries the configured relay and then buffered playback. |
| **LIVE · INCREMENTAL STREAMING** | Published servers prefer the relay when configured. In Studio it is the fallback or can be selected with `Transport=incremental`. The server polls for SSE fragments while the upstream runs. |
| **LIVE · BUFFERED PLAYBACK** | The configured provider uses buffered playback when direct streaming and the relay are unavailable, or when `Transport=buffered` selects this mode. `RequestAsync` waits for the entire SSE body before playing its deltas. |

The relay accepts authenticated `POST /streams` with a Chat Completions request and returns a stream ID. `GET /streams/{id}?from=0` long-polls for UTF-8 SSE text fragments and returns `chunks`, the next `next` cursor, `done`, and an optional error code. The cursor counts fragments, so retrying a poll with the same cursor can reread them. `DELETE /streams/{id}` releases the buffer and asks the upstream worker to stop. The Stop button keeps the current UI on screen. The server closes a direct stream promptly, releases a relay stream after any pending poll, or lets an outstanding buffered request finish in the background. A failure after a direct stream opens is reported to the chat for manual retry.

### Mount chat in your experience

In a server Script:

```luau
local HttpService = game:GetService("HttpService")
local storage = game:GetService("ReplicatedStorage")
local OpenUI = require(storage.OpenUI)
local remotes = OpenUI.ChatRemotes.create(storage)

OpenUI.OpenUIServer.start({
    remotes = remotes,
    baseURL = "https://api.tokenfactory.nebius.com/v1",
    model = "Qwen/Qwen3-30B-A3B-Instruct-2507",
    getApiKey = function()
        return HttpService:GetSecret("OPENUI_API_KEY")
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

Chat streams a new view progressively. Follow-up turns use **Edit last** by default, and **New view** starts a separate response. A button's `@ToAssistant` action includes its scoped form values and targets that button's view for editing once it completes. Set `{edit: false}` in the action context to start a new view. Chat checks the proposed root before committing the response. Valid edits keep compatible typed inputs. Invalid edits keep the previous view intact and offer Retry. Stop and transport failures retain any partial new view.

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
