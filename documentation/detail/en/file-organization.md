# File Organization - Detail

Detailed companion to `SPECIFICATION.md` Sections IV.7.5 and XVII.2. Those sections are an **overview only**; this file is the detailed, file-by-file organization: responsibility, key interfaces, and where to insert new code (plug-in points) for each file.

Status note: this is the **target** Zig-only layout. The current repository still uses the flat `src/` layout (see the migration map below and SPECIFICATION.md Section IV.7.5); files named here do not all exist yet. In particular, execution in the target design is direct native machine code: there is no virtual machine and no interpreted execution at run time (the execution engine still in the repository is superseded; see SPECIFICATION.md Known Sync Notes).

## Migration map (current flat `src/` -> target tree)

| Current file | Target file |
|--------------|-------------|
| `src/main.zig` | `src/main.zig` (+ `src/cli.zig` extracted) |
| `src/lexer.zig` | `src/frontend/lexer.zig` (+ `src/frontend/tokens.zig`) |
| `src/parser.zig` | `src/frontend/parser.zig` |
| `src/ast.zig` | `src/frontend/ast.zig` |
| `src/vm.zig` | `src/backend/codegen.zig` (native code generation), `src/semantic/symbol_table.zig` (Scope chain), `src/runtime/dispatch.zig` (native catch helper, loop/import routing) |
| `src/value.zig` | `src/core/value.zig` |
| `src/compiler.zig`, `src/bytecode.zig` | `src/backend/codegen.zig` (direct native code generation; replaces both) |
| `src/builtins.zig` | `src/runtime/builtins.zig` (handler registry) |
| `src/installer.zig` | `src/import_subsystem/installer.zig` (+ `module_store.zig`, `loader.zig`, `import.zig`) |
| `src/module/<Name>/` (native modules) | `src/modules/<Name>/<Name>.zig` |

## Root files

| File | Responsibility | Insert here when |
|------|----------------|------------------|
| `build.zig` | Build graph: `ko` executable, native-module shared libraries, standalone/module test binaries, all test suites | adding a module, a test suite, or a build artifact |
| `build.zig.zon` | Package metadata and minimum Zig version pin | changing version requirements |

## `src/main.zig`, `src/cli.zig`, `src/diagnostics.zig`

| File | Responsibility | Key interfaces | Plug-in point |
|------|----------------|----------------|---------------|
| `main.zig` | Process entry: arena setup, selects run/repl/build/install path | `mainInner`-style orchestration | new top-level mode dispatch |
| `cli.zig` | Argument parsing (`run`, `repl`, `build`, `module install`, `module list`, `module search`, `module plugins`, `--help`), exit codes | parsed-options struct consumed by `main.zig` | **new CLI command**: add flag parsing here, dispatch in `main.zig` |
| `diagnostics.zig` | Source spans and error rendering shared by every tier | span type + report functions used by lexer/parser/semantic | **new diagnostic kind**: add here, emit from the owning tier |

## `src/core/` - shared types

| File | Responsibility | Key interfaces |
|------|----------------|----------------|
| `value.zig` | `Value` tagged union and the unified value algebra (arithmetic, comparison, equality, `clone`, `toBool`, `deinit`) | all tiers depend on this; strict typing lives here |
| `source.zig` | Source text holder, span (offset/line/column) computation | consumed by `diagnostics.zig` |
| `arena.zig` | Arena/GPA ownership helpers (thin wrappers over `std.mem.Allocator` patterns) | parse-phase arena + runtime GPA split |

## `src/frontend/` - Zig frontend tier

| File | Responsibility | Key interfaces | Plug-in point |
|------|----------------|----------------|---------------|
| `tokens.zig` | Token kinds: sigils, system tags, keywords, literals | token enum consumed by lexer/parser | **new syntax token/system tag**: declare here first |
| `lexer.zig` | DFA scanner: source text -> token stream | `tokenize` | new lexical rule (e.g. new sigil) |
| `parser.zig` | Recursive-descent parser: tokens -> AST, priority-statement handling | `parse`, expression parsing | new statement/expression form |
| `ast.zig` | AST node types and `deinit` chains | node types consumed by semantic/ir/backend | new AST node kind (then update every exhaustive `switch`) |

## `src/semantic/` - Zig middleware tier

| File | Responsibility | Key interfaces | Plug-in point |
|------|----------------|----------------|---------------|
| `symbol_table.zig` | Scope chain (global/main/func/class), variable storage | `Scope`, lookup via parent chain | new scope kind |
| `resolver.zig` | Name resolution and registration (imports, functions, classes) | registration entry points used by `import.zig` | new registrable declaration kind |
| `type_checker.zig` | Strict type compatibility checks; generics validation (future) | checker invoked between parse and lowering | new type rule |

## `src/ir/`

| File | Responsibility | Key interfaces |
|------|----------------|----------------|
| `ir.zig` | Core IR types: module/function/basic block, SSA instructions, phis, terminators, type lattice, builder API and text dump | Full design in `detail/en/IR.md`; consumed by lowering/pass manager/backend |
| `lowering.zig` | AST -> IR lowering per the rules table in IR.md (memory cells for named variables, phis for short-circuit/SSA temporaries, landing blocks for catch) | Output feeds loop optimization and backend |
| `cfg.zig` | Computes predecessors/successors, splits critical edges, recognizes natural loops |
| `dominance.zig` | Dominator tree (idom) and dominance frontiers, per-function analysis versioning |
| `verify.zig` | IR verification (structure, SSA/phis, types, cells, calls, handlers) |
| `pass_manager.zig` | Pass registration, required analyses, `-O0`/`-O1` pipelines, analysis invalidation and rollback on post-pass verify failure |

## `src/backend/` - Zig backend tier

| File | Responsibility | Key interfaces | Plug-in point |
|------|----------------|----------------|---------------|
| `codegen.zig` | Backend coordinator (facade): walks final IR, emits machine code directly or runtime/module calls under KO-ABI | `emitNative`-style entry used by the build (`ko run` compiles then runs the binary; `ko build` writes it out) | **new backend/target**: add `emit_<target>.zig` and register it in this facade |
| `abi.zig` | Per-target C ABI description and the KO-ABI v1 calling shape (out/args, alignment, shadow space, status checks) | Contract in `detail/en/ABI.md` | new target C ABI: add a target description here |
| `regalloc.zig` | Register allocation from SSA values, respecting caller-saved registers around runtime calls | Consumes liveness analyses from the pass manager | allocation policy shared across targets where possible |
| `stacklayout.zig` | Stack frame layout: local/auxiliary `KoValue` slots, outgoing argument area, spill slots, shadow space | - | frame layout changes |
| `emit_x86_64.zig` | x86_64 machine-code emission from IR through `abi.zig` (**per-target plug-in point**) | Called by the facade for the selected target | x86_64 target: edit this file only |
| `emit_aarch64.zig` | AArch64 machine-code emission from IR through `abi.zig` (**per-target plug-in point**) | Called by the facade for the selected target | AArch64 target: edit this file only |
| `standalone.zig` | `ko build` output: writes the generated native executable | used by `cli.zig` build path | output-format changes |

## `src/runtime/`

| File | Responsibility | Key interfaces | Plug-in point |
|------|----------------|----------------|---------------|
| `memory.zig` (**new proposed file**) | Runtime cell store: `KoValue` cells, content alloc/free, path resolution to cell pointers (three memory domains in MEMORY-ko.md) | `MemoryStore` called by every handler | cell/slot policy changes |
| `format.zig` (**new proposed file**) | Formats every value per print spec (PRINT.md) | `formatValue(...)` for builtins | new format conversion |
| `output.zig` (**new proposed file**) | 4096-byte stdout buffer + per-statement staged writes (PRINT.md) | `writeStaged`, `flushOutput` | flush policy changes |
| `input.zig` (**new proposed file**) | Shared stdin reader + per-target-type line parsing (INPUT.md) | `readLine` + type parsers for builtins | new readable target type |
| `builtins.zig` | Native runtime implementations of the system tags (`<printf>`, `<input>`, `<len>`, `<encode>`, `<memory>`, `<now>`, `<enone>`), linked into generated binaries (**plug-in point**) | native library functions called directly from generated code | **new builtin/system tag**: register handler here (+ token in `frontend/tokens.zig`) |
| `interpolation.zig` | `printf` `{var}` substitution and index-access printing (`<idx>`, `{key}`) | used by the `<printf>` handler | new interpolation form |
| `dispatch.zig` | Native runtime support linked into generated binaries: `<catch>` helper preserving by-scope semantics; direct-call helpers for loop/import results | called from generated machine code (catch landing pads, module calls) | new runtime-helper rule |

## `src/import_subsystem/` - plug-in point: module loading

| File | Responsibility | Key interfaces | Plug-in point |
|------|----------------|----------------|---------------|
| `import.zig` | Handles `@import($<module>)~<var>`: binds the variable, triggers loading, registers into the global scope | called by `runtime/dispatch.zig` | import-binding semantics changes |
| `installer.zig` | `ko module install`/`ko module list`/`ko module search` pipeline: clone, zip inspection, language/package checks, cleanup on failure | CLI entry from `cli.zig` | install-pipeline steps |
| `module_store.zig` | Module Store REST API client (list/load library metadata) | HTTP client used by `installer.zig` | **new store/source**: implement list/load here, pipeline unchanged |
| `loader.zig` | Compiles/loads a native Zig module shared library; looks up its exports by name | export-lookup used to register identifiers | **new native module**: no change needed here if exports follow the naming convention |

## `src/loop_engine/` - plug-in point: loops

| File | Responsibility | Key interfaces | Plug-in point |
|------|----------------|----------------|---------------|
| `loop.zig` | Loop optimization passes over IR (unrolling, register/cache hints) (**plug-in point**) | pass interface over `ir/ir.zig` blocks | **new optimization pass**: add a pass here, register in the pass list |
| `loop_codegen.zig` | Emits the optimized loop as native code in the generated binary | called by `backend/codegen.zig` during emission | loop emission strategy changes |

## `src/modules/<Name>/` - native Zig modules (plug-in point)

Each native module is one folder with one Zig source file (e.g. `src/modules/Os/Os.zig`) whose exported functions are looked up by `import_subsystem/loader.zig` and registered into the scope table. To add a module: create the folder/file, register its build in `build.zig`, follow the export-naming convention, and add coverage in `testing/test_modules.zig`.

## `testing/`

| File | Responsibility |
|------|----------------|
| `test_harness.zig` | Smoke tests: basic programs end to end |
| `test_lexer_extended.zig` | Lexer tokenization tests |
| `test_parser_extended.zig` | Parser tests incl. error/span cases |
| `test_value.zig` | `core/value.zig` algebra and strict-typing tests |
| `test_spec_new.zig` | Conformance tests derived from `SPECIFICATION.md` |
| `test_modules.zig` | Native-module ABI tests: builds modules, runs the module check binary, asserts exports behave |

Tests stay hermetic by compiling `.ko` snippets to native binaries and running them with piped stdin and captured stdout; stdin must be closed when running `zig build test` manually.

## Plug-in checklist (quick reference)

1. **Builtin/system tag:** token in `frontend/tokens.zig` -> parse support in `frontend/parser.zig` -> handler in `runtime/builtins.zig` -> tests in `testing/`.
2. **Native module:** `src/modules/<Name>/<Name>.zig` + `build.zig` registration -> loader picks it up -> `@import($<Name>)~<alias>` in `.ko` code -> ABI test in `testing/test_modules.zig`.
3. **Import source:** implement list/load in `import_subsystem/module_store.zig`; `installer.zig` and `import.zig` unchanged.
4. **Loop optimization:** add pass in `loop_engine/loop.zig` over `ir/ir.zig`; `loop_codegen.zig` emission unchanged.
5. **Backend/target:** add `backend/emit_<target>.zig` and register it in the `backend/codegen.zig` facade (sharing `abi.zig`/`regalloc.zig`/`stacklayout.zig`); frontend/semantic/IR/runtime unchanged, contract in `detail/en/ABI.md`.
6. **CLI command:** parse in `cli.zig`, dispatch in `main.zig`, document exit codes.
7. **New AST/IR node:** add type in `frontend/ast.zig` / `ir/ir.zig`, then update every exhaustive `switch` (compiler will flag missed sites).

---

> **Note:** The content above is only an overview; see the remaining files for details on each part.
