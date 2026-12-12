# OpenUI Lang conformance

OpenUI Roblox 0.1.0 · Lune 0.11.2 with mock Roblox Instances · `lune run tests/run_all`

Pass indicates that the automated checks passed under Lune or Python. The standalone Hello check requires Roblox Studio.

| ID | Behavior | Test | Status |
|---|---|---|---|
| C1 | OpenUI 1.0 programs and runtime and mounted interactions | [Programs](tests/run_conformance.luau) and [interactions](tests/run_interactions.luau) | Pass |
| C2 | Signup validates both fields and submits only that form | [Signup validation and form scope](tests/run_render_tests.luau) | Pass |
| C6 | Rejected actions emit no events and an actionless button sends its label | [Rejected custom actions and plain buttons](tests/run_render_tests.luau) | Pass |
| C15 | Completed streams match batch parsing across chunk boundaries | [Split-point parsing](tests/run_language_tests.luau) | Pass |
| C17 | Text and resolved form controls appear before completion | [Streaming controls and late siblings](tests/run_render_tests.luau) | Pass |
| C24 | Chat presents each delta in order, saves the completed reply once and leaves interrupted replies nonfinal | [Chat stream completion and interruption](tests/run_llm_tests.luau#L315) | Pass |
| C26 | Mixed children render in order and nullable lists preserve siblings | [Native widget smoke tests](tests/run_widget_smoke.luau) | Pass |
| H1 | Nullable tags and gallery images display in order. Editing the second slider thumb changes [1, 3] to [1, 4]. | [Native widget checks](tests/run_widget_smoke.luau) | Pass |
| H2 | Component registration rejects malformed schemas. Factory failures preserve mounted content and report diagnostics until recovery. | [Registration, setup and render recovery](tests/run_integrations.luau) | Pass |
| H3 | CI checks exit status and both output streams, and runs nullable content assertions | [Workflow probes](tests/ci_shell.py) and [nullable tags](tests/run_widget_smoke.luau) | Pass |
| H4 | Offline playback streams a form, confirms submitted input and refreshes stock after a reservation | [Replay interactions](tests/run_integrations.luau) | Pass |
| H4 (Studio) | Standalone Studio installation renders Hello | [Studio steps](README.md#play-the-offline-studio-demo) and [Hello LocalScript](tests/hello.client.luau) | Unverified |
