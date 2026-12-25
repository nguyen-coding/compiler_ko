# compiler_ko — The .ko Programming Language

A compiler for the **.ko** language written entirely in **Zig** (a single language for the frontend, semantic/IR layer, and backend/runtime — the VM, bytecode, C++, and Java pieces described by older versions of this document no longer exist in this repository). A .ko program is compiled into a native program that runs directly on the CPU, or packaged into a standalone executable with `ko build`.

> **Version status:** unified on `0.1.0` — `build.zig.zon`, `ko --version`, README, and the git tag `v0.1.0` all agree (M0 of [`ROADMAP.md`](ROADMAP.md)). The toolchain is pinned: **Zig 0.17.1**.
>
> Official specification: [`documentation/SPECIFICATION.md`](documentation/SPECIFICATION.md) (Vietnamese) · [`documentation/SPECIFICATION.en.md`](documentation/SPECIFICATION.en.md) (English) · index & detail mapping: [`documentation/SPEC_INDEX.md`](documentation/SPEC_INDEX.md).

## Table of contents

- [Requirements & Build](#requirements--build)
- [Quick start](#quick-start)
- [CLI](#cli)
- [The .ko language](#the-ko-language)
- [Architecture & backends](#architecture--backends)
- [Module Store & Import](#module-store--import)
- [Examples](#examples)
- [Testing & CI](#testing--ci)
- [Repository structure](#repository-structure)
- [Packaging](#packaging)
- [Related documentation](#related-documentation)

## Requirements & Build

You need Zig `0.17.1` on your `PATH` (pinned in `build.zig.zon`).

```bash
zig build          # produces zig-out/bin/ko
zig build test     # run the full test suite
```

`zig build` currently produces only the `ko` executable (`zig-out/bin/ko`, with an `.exe` suffix on Windows) — it does **not** produce any shared libraries under `zig-out/lib/` (see the caveat in [Packaging](#packaging)).

Quick check after building:

```bash
./zig-out/bin/ko --help
./zig-out/bin/ko --version
```

## Quick start

Create a file `hello.ko`:

```ko
[
    <printf>^("Hello World\n")
]
```

Run it in one of these ways (verified behavior):

```bash
./zig-out/bin/ko hello.ko            # compile and run a file
./zig-out/bin/ko run hello.ko        # equivalent
./zig-out/bin/ko run '<code>'        # run inline code (see the note below)
```

The first two print `Hello World` and exit with code `0` (verified).

> **Verified caveat — inline mode on Windows:** `ko run '<code>'` currently **panics** (`OBJECT_NAME_INVALID` in `fileExists`, `src/main.zig`) when the code contains characters that are invalid in Windows file names, such as `< > " |` — which means most real .ko code containing `<printf>` triggers it. Plain-text code (e.g. `hello`) is handled as inline source normally. On Windows, run programs from a `.ko` file; this bug needs fixing in `fileExists` (do not call `Dir.access` with the code string) before the 0.1.0 release.

Bundled examples (real output):

```bash
$ ./zig-out/bin/ko run examples/simple.ko
Hello World
$ ./zig-out/bin/ko run examples/medium.ko
Sum: 30Sum is greater than 25
```

## CLI

Command surface (verbatim from `ko --help`):

| Command | Meaning |
|---|---|
| `ko <file.ko>` | Compile and run a file |
| `ko run <file.ko\|code>` | Run a file, or inline source code |
| `ko repl` | Interactive REPL (type `exit` to quit; state stored in `.ko_repl_state.txt`) |
| `ko build <file.ko>` | Build a standalone executable into `build/` (`.exe` suffix on Windows) |
| `ko module install <name>` | Install a library from the Module Store (see [Module Store](#module-store--import)) |
| `ko module list` | List locally installed modules (`<name> v<version> [<language>]`) |
| `ko module search <query>` | Search the Module Store (JSON output) |
| `ko module plugins` | List plugin directories |
| `ko --generate-completion <bash\|zsh\|fish>` | Print the completion script for the given shell |
| `ko --version` · `ko --help` (`-h`) | Print the version / help |

Running with no command prints usage plus a standardized coded error, and exits `1`:

```
UsageError [E2001]
    = no command specified
    = hint: run 'ko --help' or 'ko run <file.ko>'
```

### Exit codes

| Code | Meaning |
|---|---|
| `0` | Success |
| `1` | CLI usage / build failure (`UsageError [E2001]`, `BuildFailed [E2007]`, import `E2004`–`E2006`, …) |
| `2` | Syntax error (`SyntaxError [E0001]`, with line/column position and a hint) |
| `3` | Named runtime error (e.g. `DivideByZeroError`, `KeyError`, `IndexError`, `RangeError`) |
| `4` | End of stdin while reading `<input>` (`EndOfInput`) |

Diagnostics always carry an error code, a position, and a `= hint:` line when available, for example:

```
SyntaxError [E0001] hello.ko:1:13
  = expected '^' after <printf>
```

The full error-code table is in [`documentation/detail/vi/STDERR.md`](documentation/detail/vi/STDERR.md).

## The .ko language

The detailed specification for each topic lives in [`documentation/detail/vi/`](documentation/detail/vi/) (English counterpart in `detail/en/`). Every code snippet below has been run for real with the current `ko`; where a snippet only works on the default backend, that is stated explicitly.

### Data types & variables

| Type | Declaration | Notes |
|---|---|---|
| `int` | `int(10)~x` | 64-bit integer |
| `freal` | `freal(2.5)~f` | Floating point |
| `string` | `string("hi")~s` | String |
| `booling` | `booling(\True\)~b` | Boolean — prints as `True`/`False` |
| `bytes` | `bytes(<encode(`UTF-8`)>^("OK"))~b` | Byte buffer (default backend, see Backends) |
| list | `('a', 'b', 'c')~letters` | `(...)` composite; access via `letters<0>`, slices via `n<0:3>` |
| dict | `(1{"a"}, 2{"b"})~dic` | `key{value}` pairs; access via `dic{1}` |
| `null` / `none` | see `TYPE.md` | `null` = a cell with no value yet; a variable destroyed by `<memory>dete` no longer exists (see Memory) |

Variables are declared with `<type>(<value>)~<name>`; assign in place with `<now>(<new>)><target>`:

```ko
[
    int(10)~x
    freal(2.5)~f
    string("hi")~s
    booling(\True\)~b
    <printf>^("x={x} f={f} s={s} b={b}\n")
    <now>(x - 10)>x
    <printf>^("x={x}\n")
]
```
```
x=10 f=2.5 s=hi b=True
x=0
```

### Output

Two system tags produce output (both require the `^` marker):

- `<printf>^("<template>")` — prints a template string, with `{variable}` interpolation and escapes (`\n`, `\t`, `\u{...}`, …).
- `<print>^(<expression>)` — prints one expression; typed form `<print>string^(...)`; the `f"n"`/`f"t"`/`f"u"` suffix appends control characters to the end of the output.

Related helpers: `<len>^(<value>)` returns a length, `<encode(`UTF-8`)>^("<string>")` encodes a string to bytes.

### Conditionals & loops

```ko
[
    int(10)~hp
    <if>(hp > 0) [
        <printf>^("alive\n")
    ]
    <else> [
        <printf>^("dead\n")
    ]
    <for>(~i=1&=3) [
        <printf>^("{i} ")
    ]
    <printf>^("\n")
]
```
```
alive
1 2 3
```

`<for>(~i=<start>&=<end>)` is the counting loop; an optional step goes in parentheses, e.g. `<for>(~i=1(2)&=5)`. A step of `0` raises `LoopError`. The loop engine (`src/loop_engine/`) optimizes while preserving observable semantics — it does not unroll yet (planned in `ROADMAP.md` M5).

### Functions

Functions are declared **outside** the main program block `[ ... ]`, and called with a `~` before the name:

```ko
add2(int~a, int~b) [
    int(a + b)~r
    <return>(r)
]
[
    int(~add2(20, 22))~s
    <printf>^("s={s}\n")
]
```
```
s=42
```

Recursion works through the same mechanism (`<return>(n * ~fact(n - 1))`). Details: [`FUNC.md`](documentation/detail/vi/FUNC.md).

### Catching errors with `<catch>`

```ko
[
    int(10)~a
    int(0)~b
    int(a / b)~c
    <printf>^("c={c}\n")
    <catch>(`DivideByZeroError`) [
        <printf>^("div0 caught\n")
    ]
]
```
```
div0 caught
```

> Note: `<catch>` currently runs only on the **default (transpile) backend**; the KO-ABI x86_64 backend reports `BuildFailed [E2007]` (statement outside its subset). See [Backends](#architecture--backends).

### Input

`<input>` reads exactly one line from stdin and exists only as a statement (never as an expression). Three forms: prompt only `<input>("<prompt>")`; read into an already-declared variable `<input>(<variable name>)`; prompt + declare a new variable `<input>("<prompt>")&=<type>(<initial>)~<name>`:

```ko
[
    string("")~name
    <input>("Name: ")&=name
    <printf>^("hi {name}\n")
]
```

With `Phong` on stdin, the output is `Name: hi Phong`. Running out of stdin mid-read raises `EndOfInput` (exit code `4`); malformed numeric input raises `ParseError`. Details: [`INPUT.md`](documentation/detail/vi/INPUT.md).

### Lists & dicts

```ko
[
    ('a', 'b', 'c')~letters
    <printf>^("{letters<0>} {letters<2>}\n")
    (1{"a"}, 2{"b"})~dic
    <printf>^("dic={dic} first={dic{1}}\n")
    int(<len>^(dic))~n
    <printf>^("n={n}\n")
]
```
```
a c
dic={1: "a", 2: "b"} first=a
n=2
```

Accessing a missing index/key raises `IndexError`/`KeyError` (exit code `3`). Details: [`LIST.md`](documentation/detail/vi/LIST.md), [`DIC.md`](documentation/detail/vi/DIC.md).

### Classes

```ko
Monster !class [
    @private [
        string("Dragon")~name
        int(100)~hp
        describe() [
            <return>(name)
        ]
    ]
]
[
    ~Monster~m1
    string($m1~describe())~dn
    <printf>^("name={dn} hp={$m1~hp}\n")
]
```
```
name=Dragon hp=100
```

Create an instance with `~<Class>~<variable>`; call methods / read fields with `$<variable>~<member>`. `@girc` (type parameters) is not allowed on class methods. Details: [`CLASS.md`](documentation/detail/vi/CLASS.md), [`GENERICS.md`](documentation/detail/vi/GENERICS.md).

> **Known limitation:** generics `@girc(T)` currently only performs type-conflict detection (a compile error with exit code `2` on conflict); full monomorphization is not implemented yet — see `ROADMAP.md` §5.

### Low-level memory

Every lvalue owns a cell with a stable handle:

```ko
int(0)~h
int(<memory>^h)~a1    | take the handle of the cell holding h (an int, > 0)
<memory>dete(h)       | free the cell of h: the variable ceases to exist entirely
```

A handle is only for identity comparison — it is not a pointer (the language has no dereference operator). `dete` on a variable that still holds a value raises `MemoryError`. Details: [`MEMORY-ko.md`](documentation/detail/vi/MEMORY-ko.md).

## Architecture & backends

The compiler is a single Zig codebase; the three tiers run in one process, with no IPC and no serialization boundary:

```
.ko source
  │
  ▼  src/frontend/        lexer → parser → AST (arena-allocated)
  │   src/core/, src/diagnostics.zig   (multi-diagnostics, E#### codes)
  ▼  src/semantic/       resolver (symbol table / scopes) + type_checker
  │   src/ir/             lowering → SSA IR, CFG, dominance, phi, verify
  ▼  src/backend/        codegen facade — selected by KO_BACKEND (below)
     src/runtime/         shared runtime (gen_runtime, format, input, …)
     src/import_subsystem/  module loading & installation
     src/loop_engine/     loop optimization, semantics-preserving
```

### The three code-generation paths

The `KO_BACKEND` environment variable selects the backend:

| Value | Backend | Scope |
|---|---|---|
| *(unset)* | **Transpile** (default): generates Zig source (`emit_x86_64.zig`) and compiles it | Broadest — currently the only path that runs `<catch>` and `<encode>` |
| `koabi` | KO-ABI x86_64 native emitter (`emit_koabi_x86_64.zig`) | A large subset (scalars, string/bytes, list/dict/slice, functions, classes, `<input>`); constructs outside the subset are compile errors (`BuildFailed [E2007]`), never silently miscompiled |
| `koabi-aarch64` | KO-ABI aarch64 emitter (`emit_koabi_aarch64.zig`) | **Initial vertical slice**: basic int/freal/booling/string/bytes, `<printf>`, `<if>`, `<for>`/`<while>`, `<now>`, `<return>`; anything outside the subset is a loud compile error with the source line |

The same program, when it stays within the subset, produces identical output/exit/stderr on all three backends (the test harness checks transpile × koabi-x86_64 side by side — see Testing). A full per-feature parity matrix is item M2 in `ROADMAP.md`. The shared runtime ABI (`ko_rt_*`) is described in [`ABI.md`](documentation/detail/vi/ABI.md).

#### Per-feature parity matrix (M2)

| Feature group | Transpile (default) | KO-ABI x86_64 (`koabi`) | KO-ABI aarch64 (`koabi-aarch64`) |
|---|---|---|---|
| scalars: int/freal/booling/byte, arithmetic, comparisons, logic | ✅ | ✅ | ✅ (subset) |
| string/bytes + `<printf>` interpolation | ✅ | ✅ | ✅ (subset) |
| bytes `==`/`!=` equality + concat `+` + `<len>` | ✅ | ✅ | ✅ (subset) |
| bytes arithmetic `-`/`*`/`/`/`%`, order comparison | ✅ | — (`E2007`) | — (`E2007`) |
| list / dict / slice | ✅ | ✅ | — (outside subset) |
| functions / classes / methods | ✅ | ✅ | — (outside subset) |
| `<input>` | ✅ | ✅ | — (outside subset) |
| `<catch>` / error handling | ✅ | — (`E2007`) | — (`E2007`) |
| generics `@girc(T)` (conflict detection only) | ✅ | — (`E2007`) | — (`E2007`) |
| standalone `ko build` | ✅ | ✅ | — (subset only) |

✅ = parity verified by `test_harness.zig` (exact stdout + stderr + exit code).
— = outside the backend's subset; emits a loud compile error (`BuildFailed [E2007]`) naming the construct and its source line, never silently miscompiled. aarch64 smoke tests run on real ARM hardware in CI.

Constructs outside a KO-ABI backend's subset always fail loudly with the construct name and source line (`unsupported(...)` in the emitter); they never produce wrong code silently. Tests for each unsupported group live in `testing/test_harness.zig` (`koabi backend subset`, `dicts`, `loops`, …).

### Standalone executables

```bash
./zig-out/bin/ko build hello.ko     # → build/hello (build\hello.exe on Windows)
```

The artifact embeds the source in a footer and runs without `ko`. If the footer is corrupt, the binary reports `BuildFailed [E2007]` with a hint to rebuild using the original `ko build`. Details: [`STANDALONE.md`](documentation/detail/vi/STANDALONE.md).

## Module Store & Import

The Module Store is a REST service (default base `https://ko-lang.ai.studio`, overridable with the `KO_MODULE_STORE_URL` environment variable):

```bash
GET {base}/api/module            # list
GET {base}/api/module/<name>     # detail (includes githubLink)
```

Commands shipped in this repo:

```bash
./zig-out/bin/ko module install <name>    # prints "Installed <name> v<version>" on success
./zig-out/bin/ko module list             # local modules: "<name> v<version> [<language>]"
./zig-out/bin/ko module search <query>   # JSON
./zig-out/bin/ko module plugins          # plugin directories
```

The `install` pipeline (`src/import_subsystem/installer.zig`):

1. Validate the name (`[a-z0-9_-]`, at most 64 characters) — else `InvalidLibraryName [E2004]`.
2. Fetch metadata from the Module Store — network failure: `NetworkError [E2006]`; missing/invalid data: `ModuleInstallFailed [E2005]`.
3. `git clone --depth 1` the repository from `githubLink` into a temp directory `.ko_temp_<...>` (always cleaned up afterwards, including on failure).
4. The repo must contain **exactly one** `.zip`; the archive is path-checked (absolute/`..` entries rejected) and extracted.
5. Require `module.json` with `name`, `version`, `language` fields — currently only `language = "zig"` is accepted; the entry defaults to `<name>.zig` (or the `entry` field).
6. Build the entry with `zig build-lib -dynamic` into `lib<name>.so` (`<name>.dll` on Windows) and register it in the local store `.ko/modules/<name>/` (re-scanned by `module list`).

Import a module with `@import($<module>)~<var>` (the `$` is mandatory) — details in [`IMPORT.md`](documentation/detail/vi/IMPORT.md) and [`INSTALL.md`](documentation/detail/vi/INSTALL.md).

> Descriptions from the previous README (Firestore API, the Python `api_server.py` server, Java/C/C++/Node/Python/Lua module support) **no longer match the code** and have been removed from this document.

## Examples

| File | Run command | Real output |
|---|---|---|
| `examples/simple.ko` | `ko run examples/simple.ko` | `Hello World` |
| `examples/medium.ko` | `ko run examples/medium.ko` | `Sum: 30Sum is greater than 25` |
| `examples/loop_algo_test.ko` | `ko run examples/loop_algo_test.ko` | Runs, but its output is currently **not the intended sample semantics** (`10! = 1`, Fibonacci all zeros) — legacy sample awaiting a fix per `ROADMAP.md` |
| `examples/test.ko` | `ko run examples/test.ko` | Currently fails with `SyntaxError [E0001]` (legacy `Import...@also` syntax) — not usable as a working example |
| `testing/ko.ko` | `ko run testing/ko.ko` | `Hello` |

## Testing & CI

```bash
zig build test                 # 6 suites: test_value, test_frontend, test_ir,
                               # test_harness, test_cli, test_modules
zig build test --summary all   # with a per-step summary
```

`testing/test_harness.zig` runs many .ko programs through both the transpile and KO-ABI backends and **asserts exact stdout + stderr + exit code** (not merely crash-freedom).

CI (`.github/workflows/ci.yml`, Zig 0.17.1):

- **test-x86_64** (`ubuntu-latest`): `zig build test` plus direct `ko` and KO-ABI runs.
- **test-aarch64** (`ubuntu-24.04-arm`): `zig build test` plus real aarch64 KO-ABI smokes (asserting output, exit code, and the `DivideByZeroError` message).

## Repository structure

```
compiler_ko/
├── build.zig / build.zig.zon     # build graph, package version 0.1.0, Zig 0.17.1
├── src/
│   ├── main.zig                  # entry point, CLI/REPL/standalone dispatch
│   ├── cli.zig                   # command parsing, completion, --help/--version
│   ├── diagnostics.zig           # multi-diagnostics, E#### codes
│   ├── testing_imports.zig
│   ├── core/                     # arena, source, value, env
│   ├── frontend/                 # tokens, lexer, parser, ast
│   ├── semantic/                 # resolver, type_checker
│   ├── ir/                       # ir, ssa, cfg, dominance, lowering, pass_manager, verify
│   ├── backend/                  # codegen facade, emit_x86_64 (transpile),
│   │                             # emit_koabi_x86_64, emit_koabi_aarch64, emit_aarch64,
│   │                             # abi, regalloc, stacklayout, standalone
│   ├── runtime/                  # gen_runtime, builtins, dispatch, format,
│   │                             # input, interpolation, memory, output
│   ├── import_subsystem/         # import, installer, loader, module_store
│   └── loop_engine/              # loop, loop_codegen
├── testing/                      # 6 Zig test suites + a few sample .ko files
├── examples/                     # simple.ko, medium.ko, test.ko, loop_algo_test.ko
├── documentation/                # SPECIFICATION.md/.en.md, SPEC_INDEX.md, detail/vi|en/
├── plugins/compiler-ko/          # sample plugin (TypeScript)
├── scripts/build-deb.sh          # .deb packaging (see Packaging caveat)
├── .github/workflows/            # ci.yml, release.yml, web-terminal.yml
├── Dockerfile
├── ROADMAP.md                    # path to the 0.1.0 release (M0–M7, release gates)
├── AGENTS.md / MEMORY.md / CHECKPOINTS.md
└── README.md
```

## Packaging

**Docker** (present in this repo): a builder stage uses the official Zig 0.17.1 release, runs `zig build`, then copies `ko` into an Alpine runtime image (`ENTRYPOINT ["./ko"]`, `CMD ["--help"]`).

```bash
docker build -t compiler-ko .
docker run --rm compiler-ko --help
```

> **Honest caveat:** `scripts/build-deb.sh` and `.github/workflows/release.yml` still expect `zig-out/lib/*.so` / `mod_check` artifacts that `build.zig` **no longer produces** — those two pipelines are not currently guaranteed to work and await an audit in `ROADMAP.md` M7. Do not rely on them for 0.1.0 until fixed; the reliable release path today is building from source with `zig build`.

## Related documentation

- [`documentation/SPECIFICATION.md`](documentation/SPECIFICATION.md) — the language & architecture specification (Vietnamese); [`SPECIFICATION.en.md`](documentation/SPECIFICATION.en.md) — English version.
- [`documentation/SPEC_INDEX.md`](documentation/SPEC_INDEX.md) — maps the main SPEC to the detail files (`documentation/detail/vi/*.md` | `detail/en/*.md`): ABI, CATCH, CLASS, CLI, DIC, FUNC, GENERICS, IFELSE, IMPORT, INPUT, INSTALL, IR, LIST, LOOP, MEMORY-ko, NOW, PRINT, PROCESS, Region_Type, SCOPE, STANDALONE, STDERR, TYPE, file-organization.
- [`ROADMAP.md`](ROADMAP.md) — the path to a complete 0.1.0 release for the whole repo (gates, milestones M0–M7, out-of-scope items).
- [`AGENTS.md`](AGENTS.md) — the project's Zig-only architecture rules and working agreements; [`SECURITY.md`](SECURITY.md) — security policy; [`GLOSSARY.md`](GLOSSARY.md) — terminology.

## License

MIT — see [`LICENSE`](LICENSE) (Copyright © 2026 Nguyên Games).