# openui-roblox plan (Burn The Chat, Renderer track)

Deadline: 2026-12-20 23:59 PT. Judged on spec coverage, streaming quality, code quality.
Shape: a pure-Luau Roblox library (Rojo project + Wally package), strict-typed (`--!strict`), string
`require("./x")` paths so the same sources run under Lune (tests/CI) and in Roblox.
Bar: match the official renderers (lang-core / React / Swift / Compose). Every phase ends with GAP_REVIEW.md
(feature matrix vs official + openui-godot) and fixes before it is called done.

## Phase 1: language core + headless conformance (Lune)
- Lexer, streaming parser (push/finish; batch == stream), LibrarySpec (bundled 82+2 default signatures),
  positional args, refs/forward refs, root selection, unresolved/orphans/incomplete, §8 error codes +
  diagnostics, evaluator + builtins, reactive state, actions, queries/mutations (tool provider),
  editing merge (§7), forms + 9 validation rules, serializer/roundtrip, prompt generator from the library.
- Lune runners: level-1 59/59, level-2 12/12 (headless doubles), unit tests for streaming edge cases.

## Phase 2: native Roblox GUI renderer (mocked Instance tree under Lune)
- `OpenUIView`: ScreenGui/Frame/ScrollingFrame/TextLabel/TextButton/TextBox/ImageLabel/UIListLayout/
  UIGridLayout/UIPadding/UICorner/UIStroke/UITextSizeConstraint ... for the default library.
- Streaming reconcile by statement id + slot + occurrence (stable identity, no flicker), §4.5 omit pending,
  placeholders/skeletons, theme (dark/light + overrides), custom component API, charts via Frames.
- Level-2 interactions through the rendered Instances (12/12); HTML/PNG preview of the mock tree for screenshots.

## Phase 3: LLM streaming in Roblox
- Server Script: HttpService (RequestAsync / streaming where available, chunked fallback) to an
  OpenAI-compatible endpoint (Nebius / OpenUI gateway), RemoteEvent chunk relay to the client renderer,
  system prompt from the active library, tools for queries/mutations, error + retry UI, live-view edit/patch.
- Demo place (Rojo-built .rbxl) with chat + live UI.

## Phase 4: polish + CI
- GitHub Actions: StyLua check, selene, luau-analyze, Lune suites. Accessibility (Selectable/NextSelection,
  gamepad nav, AutomaticSize/text scaling), performance profile of streaming.

## Phase 5: ship
- README (install via Wally/Rojo/.rbxm, 10-line example), demo video (labelled offline replay vs live,
  Cloudflare aura-2-en apollo narration, no zoom), post draft. Push/publish/YouTube/post/submit need Frank's OK.

Not testable here: real Roblox Studio/engine (layout, fonts, HttpService streaming behaviour). Say so.
