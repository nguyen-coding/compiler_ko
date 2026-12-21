@AGENTS.md

# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Summary

`compiler_ko` implements the `.ko` language — a multi-paradigm language (imperative, OO, low-level memory, upward exception handling) — with a Zig-based compiler, bytecode VM, C++/Java/Python native subsystems, and a module store package manager. Target Zig version: **0.17.1** (enforced via `build.zig.zon`).

Formal language specification: `documentation/SPECIFICATION.md`.

## Common Commands

```bash
# Build
zig build

# Run a .ko file
./zig-out/bin/ko <file.ko>
./zig-out/bin/ko run <file.ko>
./zig-out/bin/ko run '<inline .ko code>'

# Test (close stdin to prevent hangs)
zig build test < /dev/null

# Run a single test suite
zig build test < /dev/null  # all suites (see testing/test_harness.zig)
zig build test 2>&1 | grep "test_harness"  # filter output

# REPL
./zig-out/bin/ko repl

# Standalone binary build
./zig-out/bin/ko build <file.ko>   # produces build/<name>

# Local module store API server
python3 src/api_server.py --port 8080 --data-dir ./module_store_data

# CLI help
./zig-out/bin/ko --help
```

### Key Environment Notes

- Zig 0.17.1 is required. If `zig` is not in PATH, use the full path or install via the Dockerfile approach.
- `zig build test` writes to stdout via the test runner protocol; always redirect stdin from `/dev/null` to avoid deadlocks.
- Shared libraries (`libko_os.so`, `libko_random.so`, `libko_website.so`, `libko_loop.so`) must be built before module tests run. `zig build test` handles this automatically.


### Language Syntax Quick Reference

| Construct | Syntax |
|-----------|--------|
| Variable decl | `int(10)~x`, `string("hi")~s`, `freal(3.14)~pi` |
| Block | `[ statement... ]` |
| Function | `name(param1, param2) [ body ]` |
| Class | `ClassName !class [ @private [ ... ] ]` |
| Class instantiation | `~ClassName~instanceName` |
| Method call | `$instance~method()` or `string($instance~method())~result` |
| Control flow | `<if>(cond) [ ... ] <elif>(cond) [ ... ] <else> [ ... ]` |
| Loops | `**Loop** <for>(~i=1&=5) [ ... ]`, `**Loop** <for.f.whle>@also [ ... ]` |
| Import | `**Import**($Module)@also%~alias!`global`:alias` |
| Output | `<printf>^("text\n")` |
| Input | `<input>(varName)` or `<input>("prompt")&=string("")~var` |
| Comments | `| comment |` |
| Priority | `{N} statement` |
| Return | `<return>(expr)` |
| Exception catch | `<catch>(`ErrorType`) [ ... ]` |
| Immediate mutation | `<now>(value)>varName` |
| Memory address | `<memory>^varName` |
| Memory free | `<memory>dete(varName)` |
| Encode | `<encode(`UTF-8`)>^("text")` |
| Length | `<len>^("hello")` |
| Null/none | `null~x` or `()~x`, `none~x` |
| Dict | `(1{'key': 'value'})~d` or `d{key}` to access |
| Tuple/list | `(1, 2)~t` |

### Built-in C Modules

Each module lives in `src/module/<Name>/` with:
- `<Name>.c` — implementation
- `<Name>.h` — C header
- `module.json` — manifest (name, version, language, exports, compiler)

Modules are compiled as shared libraries by `build.zig` and loaded at runtime via `std.DynLib` (dlopen). Exports use the `ko_` prefix and are called from Zig via `VM.dispatchLoop` or `callBuiltin`.

### C++ Loop Engine (`src/Loop.cpp`)

Provides optimized loop execution via C ABI (`ko_loop_*` functions). The Zig VM loads `libko_loop.so` dynamically and calls into it for `**Loop**` constructs. The engine supports unroll factors, cache-line alignment, and bounded iterations to prevent infinite loops.

### Java Import Subsystem (`src/Import.java`)

Reference implementation of module import. Handles dynamic path resolution, GitHub repository cloning, ZIP extraction, compilation/linking, and scope registration. The Zig runtime can invoke this via subprocess for Java-based modules.

### Package Manager (`src/installer.zig`)

`ko module install <library>` pipeline:
1. Query Module Store API (Firestore or local REST)
2. Clone library's GitHub repository
3. Inspect for `.zip` package
4. Auto-detect language and compile
5. Register scope

### CLI Exit Codes

| Code | Meaning |
|------|---------|
| 0 | Success |
| 1 | Usage error, file I/O error, or missing argument |
| 2 | Compile error (lexer or parser failure) |
| 3 | Runtime error (VM execution failure) |
| 4 | Input error (EndOfInput) |

### Testing

- `testing/test_harness.zig` — 15 smoke tests covering basic programs
- `testing/test_3600.zig` — comprehensive end-to-end tests
- `testing/test_lexer_extended.zig` — lexer tokenization tests
- `testing/test_parser_extended.zig` — parser error/span tests
- `testing/test_modules.zig` — shared library ABI tests via `mod_check.c`
- `testing/test_value.zig` — value type and operator tests

Tests use `VM.setInputBuffer()` and `VM.setOutputWriter()` to stay hermetic. Always close stdin when running manually.

### Standalone Binary Build

`ko build <file.ko>` appends the source code and a footer (length + magic bytes) to a copy of the `ko` executable. At startup, `readStandaloneSource` checks for the footer and executes the embedded source if present. This produces a self-contained executable under `build/<name>`.

### Memory Management

- `executeCode` in `main.zig` uses an `ArenaAllocator` for parser and VM lifetime.
- `Value` types are freed via `Value.deinit()` — strings, bytes, dicts, and nested containers are recursively freed.
- `Scope` owns its variables map; `Scope.deinit()` frees all keys and values.
- Shared library handles are kept alive in `VM.loaded_libs` for the duration of execution.

### Conventions

- All Zig code uses `std.mem.Allocator` explicitly; no global allocator state.
- `const` correctness is enforced on all pointer/value types where applicable.
- Error handling uses Zig error unions (`!T`); never suppress errors with `_ = catch {}` (per AGENTS.md).
- C modules use `-std=gnu11 -fPIC -D_GNU_SOURCE` flags for compatibility.
- C++ modules use `-std=c++17 -fPIC` with `KO_LOOP_NO_MAIN` macro.
- The `booling` type name is intentional (not a typo) — it appears in lexer, parser, and value types.