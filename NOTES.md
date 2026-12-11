# OpenUI Roblox development notes

## Phase 1 language core

The package is pure Luau. [The public entry point](src/init.luau) exports the parser, interactive runtime, LibrarySpec loader, prompt generator, serializer, validation and stored-message helpers. Rojo builds a single ModuleScript package. The entry point uses `@self` for child modules and the language modules use relative string requires. [Roblox require documentation](https://create.roblox.com/docs/reference/engine/globals/LuaGlobals#require)

- [Parser](src/lang/parser.luau) keeps completed statements and their streaming compilation. It reparses the pending tail with implicit closing, then resolves dependencies and chooses the entry for each frame. Final compilation applies deferred checks such as enum membership.
- [Compiler](src/lang/compiler.luau) and [evaluator](src/lang/evaluator.luau) use ordered positional schemas to recover invalid branches, omit pending values and build component and action objects. Diagnostics carry 1-based byte offsets, lines and columns in the original source.
- [Runtime](src/lang/runtime.luau) keeps state and form values across streams and patches. It publishes frames, reports changing diagnostics and sends action events. [Tool providers](src/lang/tools.luau) may yield or throw, and the host can supply a scheduler for query refresh intervals.
- [LibrarySpec](src/lang/library_spec.luau) imports ordered JSON and supports overlays. The [generated default module](src/library/default.luau) loads all 84 component signatures without filesystem access. [Prompt generation](src/lang/prompt.luau) uses the same active library as the parser and includes tool schemas and optional edit and inline instructions.
- [Source framing](src/lang/source.luau) reads and writes stored messages, and [serialization](src/lang/serializer.luau) converts evaluated trees back to positional language source. Keep the original program when preserving queries and mutations through edits.

## Verification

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

- Collation uses deterministic common Latin weights, including accents and case, following Godot. Full Unicode collation and locale tailoring can differ.
- Completed syntax is cached. Each published frame still rebuilds metadata and evaluates the tree. A framed response can rescan its source to check the prepared prefix.
- Lexical and evaluation depth, regex work and JSON depth have bounds. Validation implements the 1.0 pattern subset and absolute URL checks with a scheme and host.
- Roblox Studio execution and native interactions remain unverified. Selene and `luau-analyze` are scheduled for Phase 4 CI.

## Phase 2 handoff

Mount native Instances from the shared runtime's `onFrame` callback. Reconcile by component slot, statement ID and occurrence, and omit unresolved children. Register field lifetimes against the relevant form scope, route changes through `writeField`, and route buttons through `press`. Use the runtime's injected scheduler for refresh intervals and replay all 12 Level 2 cases through the mounted Instances.
