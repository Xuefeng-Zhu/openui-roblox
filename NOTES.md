# OpenUI Roblox development notes

## Phase 1 language core

The package is pure Luau. [The public entry point](src/init.luau) exports the parser, interactive runtime, LibrarySpec loader, prompt generator, serializer, validation and stored-message helpers. Rojo builds a single ModuleScript package. The entry point uses `@self` for child modules and the language modules use relative string requires. [Roblox require documentation](https://create.roblox.com/docs/reference/engine/globals/LuaGlobals#require)

- [Parser](src/lang/parser.luau) keeps completed statements and their streaming compilation. It reparses the pending tail with implicit closing, then resolves dependencies and chooses the entry for each frame. Final compilation applies deferred checks such as enum membership.
- [Compiler](src/lang/compiler.luau) and [evaluator](src/lang/evaluator.luau) use ordered positional schemas to recover invalid branches, omit pending values and build component and action objects. Diagnostics carry 1-based byte offsets, lines and columns in the original source.
- [Runtime](src/lang/runtime.luau) keeps state and form values across streams and patches. It publishes frames, reports changing diagnostics and sends action events. [Tool providers](src/lang/tools.luau) may yield or throw, and the host can supply a scheduler for query refresh intervals.
- [LibrarySpec](src/lang/library_spec.luau) imports ordered JSON and supports overlays. The [generated default module](src/library/default.luau) loads all 84 component signatures without filesystem access. [Prompt generation](src/lang/prompt.luau) uses the same active library as the parser and includes tool schemas and optional edit and inline instructions.
- [Source framing](src/lang/source.luau) reads and writes stored messages, and [serialization](src/lang/serializer.luau) converts evaluated trees back to positional language source. Keep the original program when preserving queries and mutations through edits.

## Phase 1 verification

| Check | Result |
| --- | ---: |
| Level 1 language conformance | 59/59 |
| Level 2 headless runtime interactions | 12/12 |
| Language unit tests | 22/22 |
| Prompt tests | 5/5 |
| Streaming benchmark | 569.06 ms |

The benchmark streamed 10,166 bytes in 636 chunks of up to 16 bytes using Lune 0.11.2 on Linux ARM64. It timed parse and evaluation through finalization and checked that the completed root was reused. Level 1 checks the upstream fixtures at their recorded partitions and at additional chunkings, including one-byte input.

The four prompt snapshots matched lang-core at `1d57534909714a1006ad5614444a6bfb3532dc1d` in Node and matched the Luau generator byte for byte. The fifth test verifies schema-derived signatures and tool metadata for a custom active library. StyLua, the generated library check and Rojo's model build also passed.

## Known limits

- `@Sort` uses deterministic case and accent weights for common Latin and modern Greek text. Supported composed and decomposed spellings compare equally and keep their input order. Other scripts, locale tailoring and some punctuation can differ from JavaScript's `localeCompare`.
- Completed syntax is cached. Each published frame still rebuilds metadata and evaluates the tree. A framed response can rescan its source to check the prepared prefix.
- Lexical and evaluation depth, regex work and JSON depth have bounds. Validation implements the 1.0 pattern subset and absolute URL checks with a scheme and host.
- Roblox Studio execution remains unverified. CI runs StyLua and the Lune suites. Selene and `luau-analyze` remain open.

## Phase 2 native renderer

[The view](src/render/view.luau) coalesces incoming chunks on Heartbeat before parsing and mounting. [Reconciliation](src/render/tree.luau) retains native Instances by parent, slot, statement ID and occurrence. Edits merge on the same view and keep compatible TextBoxes and typed values. The opt-in stream placeholder is a single view-level skeleton, while query progress and errors appear independently of the stream setting.

[Forms](src/render/forms.luau) register scoped fields with the runtime, show all nine validation rules inline, and route Enter to a scoped submit button. Native buttons send action plans through the shared dispatcher. [Tool status](src/render/status.luau) exposes loading, refresh, failure and Retry. The runtime retains successful query data through a failed refresh. [Registration](src/render/registry.luau) builds the active library used by mounting and prompt generation. Factories can keep local UI state, mount child slots, bind fields and dispatch actions.

| Phase 2 check | Result |
| --- | ---: |
| Level 2 through native mock Instances | 12/12 |
| Bundled component signatures | 84/84 |
| Mock lifecycle and scheduling | 2/2 |
| Renderer identity, omission, validation and edit tests | 4/4 |
| Query recovery and custom component integration | 2/2 |
| Native stream benchmark | 730.47 ms total, 1.001 ms median, 2.634 ms p95 |

The benchmark sends 9,782 bytes in 612 chunks of up to 16 bytes, with one simulated Heartbeat per chunk. It includes parsing, evaluation, reconciliation and mock property updates. Studio layout and GPU time are outside this measurement. Headless Chromium rendered four previews from the same mock Instance tree.

The bundled controls have Roblox-specific presentations. Charts use GUI Frames and sample caps, dates use text entry, and sliders use stepped buttons. The modal is an in-flow dismissible panel. Use Roblox asset URIs for images. Unsupported or unloaded images display their alt text. The Markdown subset handles headings, emphasis, strikethrough, bullets, quotes and inline code. Browser links in Markdown are styled text, while action links emit `open_url`. Verify native layout, device focus, asset loading and soft keyboards in Studio. [Roblox ImageLabel documentation](https://create.roblox.com/docs/reference/engine/classes/ImageLabel)

## Phase 3 chat and streaming

- [LLM core](src/llm/init.luau) parses incremental SSE, frames stored assistant turns and builds Chat Completions requests from the active library. History records each turn after successful completion. The default cap is 12 history pairs and 128 KiB, and request encoding drops older pairs to fit the 192 KiB request cap.
- [OpenUIServer](src/llm/server.luau) owns credentials, the model request, per-player history, edit sources and tool handlers. The default limits are ten chat requests and sixty tool requests per player per minute, 12 KiB for input, 64 KiB for assembled output, 2 MiB for raw SSE, and a 90-second response deadline. Host tool handlers enforce game-specific authorization and argument checks.
- [OpenUIChat](src/llm/chat.luau) mounts an embedded native view per new answer, turns `continue_conversation` actions into chat requests and applies completed edits in place. Stop and Retry share the original turn. On failure, a new answer retains its partial view and an edit keeps the previous view and typed fields.
- The Studio demo defaults to offline replay without live configuration. Set `RelayURL` and the relay token secret for incremental delivery. The standard-library Python relay reads provider SSE while the Roblox server polls for available fragments. Buffered provider playback is explicitly selectable. Roblox Studio HTTP, Secrets Store access, replication, layout and input remain unverified.
- Headless Chromium captured the recorded dashboard through the mock server and chat panel. [Chat screenshot](docs/screenshots/chat-dashboard.png)

The manual live smoke used the local incremental relay and Nebius `Qwen/Qwen3-30B-A3B-Instruct-2507`. Times start immediately before the HTTP request and include relay polling and the mock-render tick. The recordings retain the raw model deltas.

| Recorded turn | Deltas | First mounted Instance | Total | Final diagnostics |
| --- | ---: | ---: | ---: | ---: |
| Dashboard | 282 | 1,337 ms | 9,528 ms | 0 |
| Crew form | 274 | 1,187 ms | 9,184 ms | 0 |
| Supply shop | 219 | 1,331 ms | 10,167 ms | 0 |

The first supply shop attempt had one action type mismatch. A more explicit prompt asked for the reservation button as a separate Stack child and captured a new, unmodified answer with zero diagnostics. The offline Studio edit examples are short authored patches against the recorded views. [Dashboard recording](examples/replays/dashboard.json) · [Form recording](examples/replays/form.json) · [Supply shop recording](examples/replays/inventory.json)

## Judge follow-up verification

| Suite | Passed |
| --- | ---: |
| Level 1 language conformance | 59/59 |
| Level 2 runtime interactions | 12/12 |
| Level 2 mock native interactions | 12/12 |
| Language unit tests | 23/23 |
| Prompt tests | 5/5 |
| Roblox mock | 3/3 |
| Native renderer | 7/7 |
| Bundled widgets | 84/84 |
| Native integration | 4/4 |
| LLM and chat | 9/9 |
| **Lune total** | **218/218** |
| HTTP loopback, run separately | 1/1 |

The clean-checkout CLI checks used Lune 0.11.2, Rojo 7.7.1 and StyLua 2.6.0. Both Rojo outputs build at the repository root. The demo source map puts the server Script in `ServerScriptService` and the LocalScript in `StarterPlayerScripts`. The generated library, StyLua and five HTML previews passed. [CI workflow](.github/workflows/ci.yml)

The two-event loopback runs the default relay transport over HTTP with synthetic SSE. Its upstream waits for an acknowledgement triggered by the first visible mock TextLabel. The test checks that the response remains active and the second label is absent at that point, then checks both labels and relay cleanup. In the clean clone, text was visible at 53 ms and the response completed at 72 ms. The manual smoke, recording and bundling commands also passed with a local upstream replaying the checked-in Nebius deltas. [HTTP loopback](tests/loopback_stream.py) · [Visible-text assertions](tests/loopback_stream.luau)

Regression coverage includes all-false required groups, empty plans for rejected actions and source round trips for deferred actions. The collation cases use expected results from Node 22.23.5 with ICU 78.3 and the `en-US` locale. Custom factory recovery restores properties passed through `ctx.part` and tracked direct writes to retained Instances. Errors are deduplicated per frame and clear after a successful redraw. [Click tests](tests/run_render_tests.luau) · [Collation tests](tests/run_language_tests.luau) · [Factory integration tests](tests/run_integrations.luau)
