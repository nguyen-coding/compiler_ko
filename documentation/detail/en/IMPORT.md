# Module Import (`@import`) - Detail

Detailed companion to `SPECIFICATION.md` Sections VII.1-VII.3 (import and the standard library) and XVI (dispatch). This is the **target design** for `.ko` imports (not yet fully implemented): every rule below is the design standard for implementing and testing against, including points SPEC leaves open, which are decided explicitly in this file (**design decisions**). Related files: downloading a module to the machine in `INSTALL.md`; the native-module loading contract in `ABI.md`; `$` references and auxiliary variables in `MEMORY-ko.md`; distinguishing call mechanisms in `FUNC.md`.

## Overview

`@import` is a **global declaration** binding a module already present on the machine to an alias: it downloads nothing from the network (downloading is `ko module install`'s job, see INSTALL.md); instead it loads the module at program compile time and registers its exported functions under that alias, so every later call goes through the `<$<alias>>(<arguments>)` form.

| Aspect | Rule |
|--------|------|
| Syntax | `@import($<Module>)~<alias>` - `$` before the module name is **mandatory** |
| Placement | Only in SECTION A (import declarations) of the file - **design decision** |
| Binding scope | Global: the alias is visible from main, every function and every class in the same file after the declaration |
| Binding nature | A special module-holding variable: not reassignable, not dete-able, not passable as an ordinary value (see Module Binding Nature) |
| Calls | Only through the `<$<alias>>(<arguments>)` tag head - the bare `<name>(...)` form is not a module call |

## Syntax

```ko
@import($Random)~random
@import($Os)~os
@import($Website)~web
```

- The module name in `$<Module>` is a capitalized module-style identifier (`Random`, `Os`, `Website` in the standard library); a missing `$` before the module name is a syntax error (**mandatory** per SPEC VII.1) - the bare `@import(Random)~random` is not accepted.
- The `~<alias>` part is the binding name the program uses from then on; the alias is an ordinary identifier (`random`, `os`, `web`). There is no accompanying scope suffix - every import binding is global-scoped as in Scope below.
- A file may import many modules, and the same module may be imported under several different aliases (**design decision**: each alias is a separate binding pointing at one single module load, see Module Loading); declaring the same alias twice is a duplicate-binding error (`TypeError` at the semantic layer).

## Module Loading (Compile Time)

`@import` is processed **at program compile time** by the compiler's import subsystem - not per-statement at run time (see ABI.md, Native Modules, for the other half of the contract):

1. **Name resolution:** the system looks the module name up in (a) the toolchain's built-in standard library, or (b) the workspace's local module store via that module's `module.json` manifest (minimum fields: name, version, language). Found in neither -> `ImportError` at program compile time, with a hint to run `ko module install <name>` (**design decision**: `@import` never downloads from a URL while compiling a program).
2. **Library loading:** open the module's precompiled shared library, read its export table through `ko_module_info` and check `KO_ABI_VERSION` matches the supported ABI version - a mismatch is `ImportError`.
3. **Initialization:** call `ko_module_init` with the runtime function table (`KoRuntimeApi`); the module registers its exported functions for this alias.
4. **Registration:** the alias becomes a module binding in global scope; exported function names are callable only through the `<$<alias>>` tag head and do not leak out as bare global-scope functions.

The same module imported twice under two aliases: the library loads only once, and both aliases share that single load and the module's single internal state (**design decision**) - calls through either alias reach the same exported functions, unless the module distinguishes by initialization (it receives no alias as an argument, so there is no way to distinguish).

## Module Binding Nature

An `@import` alias is a special binding, not an ordinary variable:

- **Not reassignable:** `<now>(...)>random`, rebinding with `&=`, or passing the alias as an ordinary argument (`f(random)`) are all `TypeError`. A module binding has no `KoValue` content to read as a value - it exists only to head a call tag `<$random>(...)`.
- **Not freeable:** `<memory>dete(random)` is `TypeError` - a loaded module lives to process end (ABI.md: no dynamic unload in v1); no operation closes a module mid-flight.
- **Not dangerously shadowed by an ordinary variable of the same name:** module calls always write the `<$<alias>>` tag head, so an ordinary variable sharing the alias name in an inner scope creates no syntactic confusion - `<$random>(...)` is always the module, while bare `random` is the nearest visible ordinary variable.

## Calling Module Functions

```ko
int(<$random>(1, 100))~rand_val
<$os>("data.txt")~file_var
<$web>("https://api.example.com")
```

- Syntax: `<$<alias>>(` then arguments then `)`. The `$` right after `<` is mandatory and is the marker distinguishing it from ordinary system tags (`<printf>`, `<len>`...) as well as from user-function calls `~name(...)` and method calls `$obj~method(...)`.
- Arguments are evaluated at the call point in the caller scope, left to right, like every other call; afterwards they cross the ABI boundary under the parameter-passing/ownership rules in ABI.md (each argument is a `KoValue` prepared by the caller, borrowed by the module function during the call). A wrong argument count versus the exported function is `ArgumentError`.
- The return value is an ordinary `.ko` value allocated by the module through the runtime (ownership transfers to the caller): usable right away in declarations, operations, and as an argument to other calls. Errors raised by the module at run time are mapped by name from `KoStatus` and propagate like every other runtime error, catchable by the `<catch>` enclosing the call scope.
- Calling an alias that was never imported (`<$missing>(...)`) is `NameError` at the naming layer; there is no per-name function selection inside the tag in this syntax - the alias itself is the call unit, and the module decides which exported function is invoked through the call's arguments per its export contract.

## Scope of Imported Bindings

- **Global and durable:** after the declaration is registered at compile time, the alias is visible from the main block, every function body and every method in the same file. There is no function/class-local import form (**design decision**, following the SECTION A layout in SPEC XVII.1): an `@import` inside a function body, class body or branch is a syntax error.
- The order of import declarations relative to functions/classes does not affect callability: loading and registration happen before the program's code is emitted, so a function declared before the import can still call the module through its alias.
- An import binding is untouched by `<now>`/`<memory>dete` on an ordinary variable of the same name (see Module Binding Nature).

## Built-in Standard Library

Three standard modules ship with the toolchain, imported with exactly the syntax above; the table lists only the illustrative calls from SPEC VII.3 and does not define their full APIs:

| Module | Sample alias | Illustrative call | Role |
|--------|--------------|-------------------|------|
| `$Random` | `~random` | `int(<$random>(1, 100))~rand_val` | Random numbers (called with a min/max range for integers) |
| `$Os` | `~os` | `<$os>("data.txt")~file_var` | Operating-system operations (a file path in the example) |
| `$Website` | `~web` | `<$web>("https://api.example.com")` | Web/HTTP access to a given URL |

## Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| Syntax error | Missing `$` before the module name; missing `~<alias>`; `@import` placed in a function/class/branch body instead of SECTION A | Compile time |
| `ImportError` | Module absent from both the standard library and the local store; shared library cannot be opened; `KO_ABI_VERSION` mismatch; `ko_module_init` failure | Compile time (module loading), carrying a `.ko` error name for consistent display |
| `TypeError` | Duplicate alias; reassigning/reading as an ordinary value/`dete` on a module binding; argument types the module detects as wrong at the ABI boundary | Compile time for duplicate aliases, runtime otherwise |
| `NameError` | Calling `<$<alias>>` that was never imported | Naming layer at compile/run time |
| `ArgumentError` | Wrong argument count versus the exported function called through the alias | Runtime at the call point |
| Module-raised errors | The module function returns an error status (`KoStatus`) at run time | Runtime, catchable by the `<catch>` enclosing the call scope |

## Responsible Functions/Files (Target Design)

| Target file | Responsibility | Designed functions/entry points |
|-------------|----------------|---------------------------------|
| `src/frontend/parser.zig` | Parses `@import($<Module>)~<alias>` and `<$<alias>>(<arguments>)` calls | `parseImportStmt` |
| `src/semantic/resolver.zig` | Registers global module bindings, checks duplicate aliases and SECTION A placement | `registerImport` |
| `src/import_subsystem/import.zig` | Handles `@import(...)~<alias>` declarations at compile time: resolves module names, drives loading, registers aliases | `resolveImport` |
| `src/import_subsystem/loader.zig` | Opens shared libraries, checks ABI versions, calls init, keeps the export table per load | `loadModule`, loader-side `ko_module_info`/`ko_module_init` |
| `src/import_subsystem/module_store.zig` | Looks up manifests in the local store (and the built-in standard library) by module name | `findModuleManifest` |
| `src/backend/codegen.zig` | Emits direct calls to the loaded export function pointers for each `<$<alias>>(...>` | `emitModuleCall` |

Current-state note (not the target standard): the parser already has `parseImportStmt` (`src/parser.zig:457`); module loading/running currently goes through `callBuiltin` in `src/vm_value_ops.zig` with leftover routes of the Java era (the `javac failed`/`java failed` error strings at lines 1220/1229 and `Import failed` at 1238) - the Zig loader route through `import_subsystem/loader.zig` under the ABI.md contract is what must replace those routes. Local-store manifest scanning currently lives in `scanModuleStore` in `src/main.zig`, reading `src/module/<name>/module.json` of the current working directory.

## Import Test Checklist

1. Syntax: a missing `$` before the module name is an error; `@import` inside a function/class/branch body is an error; a missing `~alias` is an error.
2. Loading: standard modules (`$Random`, `$Os`, `$Website`) load; a local-store module loads; an absent module yields `ImportError` with an install hint; an ABI version mismatch is rejected before any call.
3. Bindings: the alias is visible from main, ordinary functions and methods; a duplicate alias is an error; reassigning/reading as a value/`dete` on the alias is `TypeError`; the same module under two aliases shares one load.
4. Calls: `<$alias>(...)` evaluates arguments at the call site and returns a directly usable value; a wrong argument count is `ArgumentError`; module-raised errors propagate and are catchable by the enclosing `<catch>`.
5. Syntax distinctions: `<$random>(...)` (module) differs from `<printf>^...` (system tag), `~function(...)` (user function) and `$obj~method(...)` (method) on the same test set.