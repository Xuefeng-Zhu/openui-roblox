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

- `@Sort` uses CLDR 48 weights and Unicode 17 canonical normalization. The [generator](tools/gen_collation.mjs) selects explicit weights for the covered code-point ranges, decimal digits and matching contractions. Other code points fall back to deterministic code-point order. Locale tailoring and some mixed numeric/text lists can differ from JavaScript's `localeCompare`.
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

- Sliders capture mouse and touch movements beyond the track, snap when configured and write the bound number array. Range thumb movement preserves ordering. The same control accepts keyboard and gamepad steps. [Slider implementation](src/render/forms.luau)
- DatePicker renders a seven-column Gregorian calendar next to the text field. Single selection writes an ISO date. Selecting both range endpoints writes a `{start, end}` object, including ranges that cross months. [Calendar implementation](src/render/calendar.luau)
- Modals use a ScreenGui above the host when mounted in a ScreenGui. The backdrop and scrollable dialog stay outside the content scroller. Native selection stays within the top modal, and dismissal restores previous focus. [Modal implementation](src/render/content.luau) · [Focus management](src/render/focus.luau)
- Charts calculate domains and ticks across all samples. Line, area, scatter and radar plots draw at most 64 samples per series by retaining endpoints and bucket extrema. Bar charts average samples in shared category buckets. Proportional charts group excess slices under Other. Some chart variants share the same rendering geometry. [Chart implementation](src/render/data.luau)

Use Roblox asset URIs for images. Unsupported or unloaded images display their alt text. The Markdown subset handles headings, emphasis, strikethrough, bullets, quotes and inline code. Browser links in Markdown are styled text, while action links emit `open_url`. Studio verification remains open for native layout, device focus, asset loading and soft keyboards. [Roblox ImageLabel documentation](https://create.roblox.com/docs/reference/engine/classes/ImageLabel)

## Phase 3 chat and streaming

- [LLM core](src/llm/init.luau) parses incremental SSE, frames stored assistant turns and builds Chat Completions requests from the active library. History records each turn after successful completion. The default cap is 12 history pairs and 128 KiB, and request encoding drops older pairs to fit the 192 KiB request cap.
- [OpenUIServer](src/llm/server.luau) owns credentials, the model request, per-player history, edit sources and tool handlers. The default limits are ten chat requests and sixty tool requests per player per minute, 12 KiB for input, 64 KiB for assembled output, 2 MiB for raw SSE, and a 90-second response deadline. Host tool handlers enforce game-specific authorization and argument checks.
- [OpenUIChat](src/llm/chat.luau) mounts an embedded native view per new answer, turns `continue_conversation` actions into chat requests and applies completed edits in place. Stop and transport failures retain any partial new view and offer Retry. The server checks the proposed root before committing a turn. Invalid edits preserve the previous program, controls and typed fields, and the chat displays the error with Retry.
- The Studio demo defaults to offline replay without live configuration. With provider credentials in Studio, the server opens a direct authenticated WebStreamClient POST in RawStream mode and feeds bytes to the SSE decoder. Published servers skip that Studio-only API. Auto can use the configured Python relay and then buffered playback when direct delivery is unavailable. Roblox Studio HTTP, Secrets Store access, replication, layout and input remain unverified. [HttpService API](https://create.roblox.com/docs/reference/engine/classes/HttpService#CreateWebStreamClient) · [Stream events and Close](https://create.roblox.com/docs/reference/engine/classes/WebStreamClient) · [Roblox streaming availability](https://devforum.roblox.com/t/http-streaming-now-supports-server-sent-events-in-studio/3905367/1)
- Headless Chromium captured the recorded dashboard through the mock server and chat panel. [Chat screenshot](docs/screenshots/chat-dashboard.png)

The manual live smoke used the local incremental relay and Nebius `Qwen/Qwen3-30B-A3B-Instruct-2507`. Times start immediately before the HTTP request and include relay polling and the mock-render tick. The recordings retain the raw model deltas.

| Recorded turn | Deltas | First mounted Instance | Total | Final diagnostics |
| --- | ---: | ---: | ---: | ---: |
| Dashboard | 282 | 1,337 ms | 9,528 ms | 0 |
| Crew form | 274 | 1,187 ms | 9,184 ms | 0 |
| Supply shop | 219 | 1,331 ms | 10,167 ms | 0 |

The first supply shop attempt had one action type mismatch. A more explicit prompt asked for the reservation button as a separate Stack child and captured a new, unmodified answer with zero diagnostics. The offline Studio edit examples are short authored patches against the recorded views. [Dashboard recording](examples/replays/dashboard.json) · [Form recording](examples/replays/form.json) · [Supply shop recording](examples/replays/inventory.json)

## Current verification

| Suite | Passed |
| --- | ---: |
| Level 1 language conformance | 59/59 |
| Level 2 runtime interactions | 12/12 |
| Level 2 mock-native interactions | 12/12 |
| Language unit tests | 28/28 |
| Prompt tests | 5/5 |
| Roblox mock | 3/3 |
| Native renderer | 11/11 |
| Bundled widgets | 89/89 |
| Native controls and focus | 9/9 |
| Native integration | 7/7 |
| LLM and chat | 14/14 |
| **Lune total** | **249/249** |
| HTTP relay loopback, run separately | 1/1 |

Both README Rojo builds, StyLua and the generated library check passed in the a63 round. Earlier clean-clone checks verified both demo script placements and all five HTML previews. The vendored 1.0 fixtures matched the upstream checkout. CLDR data and the six Node sort cases regenerated without a diff using Node's ICU 78.3. [CI workflow](.github/workflows/ci.yml) · [Sort fixture generator](tools/gen_sort_fixtures.mjs)

The direct-stream mock verifies an authenticated POST and shows its first TextLabel while the stream is open and before the provider sends the second event. The separate HTTP loopback runs the fallback relay. Its synthetic upstream waits for the first visible mock label before it sends the second event. The a63 run showed the first label at 21 ms and completed at 42 ms. [Direct stream tests](tests/run_llm_tests.luau) · [Relay loopback](tests/loopback_stream.py)

The parser benchmark processed 636 chunks in 645 ms. The native mock benchmark processed 612 chunks in 1,022 ms with 4.29 ms p95 per chunk. These are headless parser and mock-tree timings.

## Shared reference behavior reviewed in the a63 round

- React Button ties form validation to button style. The official merger begins reachability at `root`, which can drop independent queries. The React state hook leaves existing query timers active during streamed edits. [Button](https://github.com/thesysdev/openui/blob/1d575349/packages/react-ui/src/genui-lib/Button/index.tsx#L40-L62) · [Merge](https://github.com/thesysdev/openui/blob/1d575349/packages/lang-core/src/parser/merge.ts#L51-L74) · [Query lifecycle](https://github.com/thesysdev/openui/blob/1d575349/packages/react-lang/src/hooks/useOpenUIState.ts#L194-L224)
- Truncated redefinitions that retain the old statement, stale `$state` on a truncated redefinition and missing fresh query defaults were part of the official streaming calibration and outside this round. [Streaming parser](https://github.com/thesysdev/openui/blob/1d575349/packages/lang-core/src/parser/parser.ts#L665-L708) · [React streaming state](https://github.com/thesysdev/openui/blob/1d575349/packages/react-lang/src/hooks/useOpenUIState.ts#L120-L141)
- The official action evaluator drops an unresolved or null `@Run` target while flattening the plan, so later steps can still run. It stops the plan when a valid mutation step fails at dispatch. [Action evaluator](https://github.com/thesysdev/openui/blob/1d575349/packages/lang-core/src/runtime/evaluator.ts#L423-L460) · [Action dispatch](https://github.com/thesysdev/openui/blob/1d575349/packages/lang-core/src/runtime/renderer/actions.ts#L76-L96)

## Round 7 fixes

- Query and mutation arguments and deferred `@Set` values now send evaluator errors through the same host diagnostics as rendered expressions. A successful reevaluation clears the diagnostic. The official tool and `@Set` paths use an evaluation context without the root error reporter. [Evaluation context](https://github.com/thesysdev/openui/blob/1d575349/packages/react-lang/src/hooks/useOpenUIState.ts#L192-L206) · [Native regression](tests/run_integrations.luau)
- Edit merges now write the parser's implicit quotes and brackets into retained source before joining the statements. This preserves a child from a truncated response when an edit adds a sibling. [Language regressions](tests/run_language_tests.luau)
- Chat starts automatic follow-ups after the action plan finishes, including awaited mutations, and sends them in event order. Host action callbacks still see each event and its form state at the corresponding step. [Chat regression](tests/run_llm_tests.luau)
- Drawing diagnostics publish when the stream finishes. A transient factory failure stays within the view, and a persistent failure emits once and clears after recovery. [Native regression](tests/run_integrations.luau)
