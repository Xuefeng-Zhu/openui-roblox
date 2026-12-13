# OpenUI Lang conformance

OpenUI Roblox 0.1.0 · Lune 0.11.2 with mock Roblox Instances · `lune run tests/run_all`

Pass indicates that the automated checks passed under Lune or Python. Unverified marks checks awaiting a run for the current implementation. The standalone Hello check requires Roblox Studio.

| ID | Behavior | Test | Status |
|---|---|---|---|
| C1 | OpenUI 1.0 programs and runtime and mounted interactions | [Programs](tests/run_conformance.luau) and [interactions](tests/run_interactions.luau) | Unverified |
| C2 | Signup validates both fields and submits only that form | [Signup validation and form scope](tests/run_render_tests.luau) | Unverified |
| C6 | Rejected actions emit no events and an actionless button sends its label | [Rejected custom actions and plain buttons](tests/run_render_tests.luau) | Unverified |
| C15 | Completed streams match batch parsing across chunk boundaries | [Split-point parsing](tests/run_language_tests.luau) | Unverified |
| C17 | Text and resolved form controls appear before completion | [Streaming controls and late siblings](tests/run_render_tests.luau) | Unverified |
| C24 | Chat presents each delta in order, saves the completed reply once and leaves interrupted replies nonfinal | [Chat stream completion and interruption](tests/run_llm_tests.luau) | Unverified |
| C26 | Mixed children render in order and nullable lists preserve siblings | [Native widget smoke tests](tests/run_widget_smoke.luau) | Unverified |
| H1 | Nullable tags and gallery images display in order. Editing the second slider thumb changes [1, 3] to [1, 4]. | [Native widget checks](tests/run_widget_smoke.luau) | Unverified |
| H2 | Component registration rejects malformed schemas. Factory failures preserve mounted content and report diagnostics until recovery. | [Registration, setup and render recovery](tests/run_integrations.luau) | Unverified |
| H3 | CI checks exit status and both output streams, and runs nullable content assertions | [Workflow probes](tests/ci_shell.py) and [nullable tags](tests/run_widget_smoke.luau) | Unverified |
| H4 | Offline playback streams a form, confirms submitted input and refreshes stock after a reservation | [Replay interactions](tests/run_integrations.luau) | Unverified |
| H4 (Studio) | Standalone Studio installation renders Hello | [Studio steps](README.md#play-the-offline-studio-demo) and [Hello LocalScript](tests/hello.client.luau) | Unverified |
| H5 | Edits retain independent queries, mutations and their arguments until explicit deletion | [Language tests](tests/run_language_tests.luau) | Unverified |
| H6 | Form writes validate across button styles and submissions exclude removed fields while retaining drafts | [Form tests](tests/run_render_tests.luau) | Unverified |
| H7 | Pending actions, object keys and conditionals preserve compatible content. Late bindings protect typed input. | [Language tests](tests/run_language_tests.luau) and [render tests](tests/run_render_tests.luau) | Unverified |
| H8 | Chat suspends polls during edits and resumes after completion, failure or cancellation | [Chat tests](tests/run_llm_tests.luau) | Unverified |
| H9 | Malformed children preserve valid siblings and a new stream clears previous diagnostics | [Parser tests](tests/run_language_tests.luau) and [error signals](tests/run_render_tests.luau) | Unverified |
| H10 | Stacked bars use positive and negative totals. The mock rejects invalid layout enum members. | [Native control tests](tests/run_native_controls.luau) | Unverified |
