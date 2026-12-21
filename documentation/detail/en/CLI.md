# Command-Line Interface (CLI) - Detail

Detailed companion to `SPECIFICATION.md` Sections VII.4 (module install commands), XI (implementation status) and XIII (process visibility). This is the **target design** for the `.ko` CLI (not yet fully implemented): every rule below is the design standard for implementing and testing against, including points SPEC leaves open, which are decided explicitly in this file (**design decisions**). Related files: file organization in `file-organization.md` (the plug-in point for a new CLI command); program input in `INPUT.md`; program output in `PRINT.md`.

## Overview: The Commands

| Command | Syntax | Purpose | Exit code on success |
|---------|--------|---------|----------------------|
| Run a file (default) | `ko <file.ko>` | Compile and run a program file | 0 |
| Run file/inline | `ko run <file.ko>` or `ko run '<.ko code>'` | Run a file, or run code passed directly as an argument | 0 |
| REPL | `ko repl` | Interactive session reading statement blocks from stdin | 0 on clean exit via `exit`/`quit`/EOF |
| Standalone build | `ko build <file.ko>` | Check the program, then package it as a standalone executable at `build/<name>` | 0 |
| Install a library | `ko module install <name>` | Download, verify and install a library from the Module Store | 0 |
| List libraries | `ko module list` | Modules in the local store | 0 |
| Search libraries | `ko module search <query>` | Query the Module Store URL by name, returns JSON to stdout | 0 |
| Plugin list | `ko module plugins` | Plugin directories found | 0 |
| Version | `ko --version` | Print the compiler version | 0 |
| Help | `ko --help` (or `-h`) | Print help | 0 |
| Completion | `ko --generate-completion <bash|zsh|fish>` | Print the shell completion script | 0 |

Outside these commands, an executable packaged by `ko build` **ignores all of argv** and runs the program embedded inside it (see Standalone Build).

## Argument Parsing Flow

Startup priority for the `ko` process:

1. **Embedded program (standalone):** if the running executable itself carries a program footer packed by `ko build`, it runs that program immediately and never looks at argv again.
2. **No arguments:** print usage and the error `No command specified` to stderr, exit 1.
3. **Global flags:** `--version`, `--help`/`-h` are handled immediately at the first argument position.
4. **Subcommands:** `module install`, `module list`, `module search`, `module plugins`, `run`, `build`, `repl`, `--generate-completion` in the `module` group; `ko module` without a subcommand, or an unknown subcommand under `module`, is a usage error (stderr, exit 1) - each consumes the remaining arguments per its own syntax; a missing required argument is a usage error (stderr, exit 1).
5. **Default:** a first argument matching no command is treated as a `.ko` file path and run directly (which is why `ko file.ko` and `ko run file.ko` are equivalent).

**Design decision:** only the first operand after the command name is consumed; further excess arguments are ignored as in the current version (`.ko` programs have no argv in the language semantics, so no data path is lost). An argument starting with `-` that matches no command/flag is a usage error in the target (stderr + exit 1) instead of falling through to the file-path default as currently.

### Output and Standard Streams

- Help, version, `module list`/`module search` results, completion scripts and all program output go to **stdout**.
- Command usage errors, compile/run diagnostics and library-management command error messages go to **stderr**.
- A `.ko` program uses the process's stdin for `<input>`; in `repl` mode that same stdin is where interactive commands are read (see REPL).

## Running Programs: Default, `run` and Inline

- `ko <file.ko>` and `ko run <file.ko>` do exactly one thing: read the file, compile, run, and turn the exit code of `executeCode` into the process exit code (exit-code table below). A failed file read currently exits 1 without printing a message (**design decision** for the target: print `Error: ...` with the offending path to stderr before exiting 1 - fixing that silence).
- Distinguishing file from inline code for `run`: the argument counts as a file path if it ends with `.ko` **or** points at an existing file; otherwise the whole argument is inline source code (displayed source name `<repl>`). Consequence to be aware of: inline code that happens to equal the name of an existing file in the working directory will be read as that file.
- The source name passed into the execution layer is the file path as given (or `<repl>`/`<standalone>`) - this is the base value of the `file:main-function` process visibility (SPEC Section XIII) while a function is running.

## REPL: `ko repl`

### Behavior

- Prints the banner `ko repl (type 'exit' to quit)`, then loops: shows the primary prompt `ko> ` when the accumulating block is empty/complete, the continuation prompt `... ` while a block is incomplete, reads one line from stdin and accumulates it.
- A block counts as complete when `[ ]`, `{ }`, `( )` brackets balance, no string/comment is left open and nothing went negative (the current `blockComplete` rule); an excess closing bracket makes a block never complete, and it is discarded only when EOF arrives with the block still incomplete.
- Typing exactly `exit` or `quit` (after trimming surrounding whitespace) while the accumulating block is empty/complete ends the session, prints `bye` and exits 0. EOF on stdin: if the accumulating block is a complete non-empty block, run it first, then end.
- Each complete block runs as an independent program through the same compile+execute route as file runs; a block's error prints its exit code (`exit code: <n>`) to stderr and the session **continues** - errors do not kill the session.

### Session State Decision

**Design decision:** the target keeps **one shared execution environment for the whole session** - variable/function/class declarations from one block are visible in later blocks, as interactive use expects. The current version runs each block through a fresh execution initialization (`executeCode` creates a new Executor per block), so state does not survive across blocks - this must change in the target implementation.

**Design decision on `<catch>` in the REPL:** handlers do not persist across blocks even though declarations do - an internal catch of one block scans only while that block runs, and a global SECTION D catch declared in block 1 protects block 1 only (each block is its own compilation unit, see `CATCH.md`); it does **not** protect later blocks. The sole exception travels with the value: a catch inside a function/method body is part of the function definition, so a function declared in block 1 keeps its catches when called from block 2.

Note the interaction with `<input>` inside a REPL block: stdin is shared between interactive commands and the program's `<input>` inside a block, consumed in execution order - an `<input>` prompt appears before its read as usual.

## Standalone Build: `ko build`

- `ko build <file.ko>` creates a copy of the `ko` executable itself at `build/<filename-without-.ko-suffix>`, with a footer holding length + magic bytes and the full source. When run, the target executable checks the footer before any argv handling and runs the embedded code with source name `<standalone>` (startup flow in Argument Parsing Flow).
- **Design decision (changing current behavior):** `ko build` only **checks compilation** (lex/parse and the target's static checks) then packages - it does not run the program. The current version trial-runs the whole program via `executeCode` before packaging and refuses to package on a non-zero exit code, i.e. the program is executed once at build time with all its side effects; that behavior must be replaced by a no-run check.

## Library Management: `module install`, `module list`, `module search`, `module plugins`

- `ko module install <name>`: downloads a library from the Module Store through the install pipeline in SPEC VII.4 (REST query, clone, `.zip` inspection, language analysis, compile/link, scope registration, auto-cleanup on failure). Invalid library names and every pipeline failure print to stderr and exit 1; success exits 0.
- `ko module list`: scans the **local** module store and prints each manifest as `name v<version> [<language>]` to stdout; this lists what is already installed on the machine, unlike `ko module search`, which looks up the URL and returns JSON.
- `ko module search <query>`: queries the Module Store URL by name (`KO_MODULE_STORE_URL` if set) and prints the result to stdout **as JSON** (an array of library objects in the SPEC VII.4.B shape); a missing/empty query is a usage error exiting 1, and network query failures also exit 1 with a stderr message.
- `ko module plugins`: scans the conventional plugin directories `libs`, `.ko/plugins` in the working directory and `$HOME/.ko/plugins`, printing what it finds; nonexistent directories are skipped silently and the command still exits 0.
- **Design decision:** the default Module Store base address can be overridden by the environment variable `KO_MODULE_STORE_URL`; unset, the SPEC VII.4 default address is used. A library name passed to `ko module install` must match the installation layer's checked name pattern - names containing characters outside the pattern are a usage error exiting 1 before any network access.

## Help, Version and Completion

- `--help`/`-h` prints full help (command list and syntax) to stdout, exits 0; no command argument prints the short usage guide plus an error to stderr, exits 1 (see Argument Parsing Flow).
- `--version` prints `ko <version>` to stdout, exits 0. The version comes from the version constant compiled into the running binary itself.
- `--generate-completion <bash|zsh|fish>` prints the completion script for the chosen shell to stdout, exits 0; a missing or unsupported shell is a stderr error exiting 1. Generated scripts must match the command set in the Overview table at release time.

## Exit Codes

| Code | Meaning | Typical cases |
|------|---------|---------------|
| 0 | Success | Run finished, help/version/completion, successful library install/search/list, clean REPL exit |
| 1 | Usage error or non-program IO error | No command, missing command arguments, file-read failures, library install/search/list failures, REPL read errors |
| 2 | Compile error | Lexer/parser errors (with line:column positions) on any program-running route |
| 3 | Uncaught runtime error | Program-raised execution errors with no matching `<catch>` |
| 4 | Input exhausted | `<input>` meets EOF in an uncaught state (INPUT.md) |
| 5 | Process-level failure | Stack overflow from unbounded recursion hitting the runtime guard; core-runtime out-of-memory leaving no `<catch>` runnable (see `ABI.md`, Error Handling) |

A program run's exit code inside the REPL does not end the session - it is printed to stderr and the session continues. Code 5 is the exception: it is a process-level failure, so the process dies immediately and the REPL session ends with code 5. A standalone executable passes the embedded program's exit code straight through under the same table.

## Command-Line Examples

```bash
ko --version
ko --help

ko hello.ko
ko run hello.ko
ko run '[ <printf>^("hello\n") ]'   | inline code is a whole program (main block included)

ko build hello.ko
./build/hello

ko module install MyLib
ko module list
ko module search My
ko module plugins

ko --generate-completion bash > ko-completion.bash
```

## Responsible Functions/Files (Target Design)

| Target file | Responsibility | Designed functions/entry points |
|-------------|----------------|---------------------------------|
| `src/main.zig` | Process entry: standalone priority, arena/IO setup, turns the returned code into the process exit code | `main`, `readStandaloneSource` |
| `src/cli.zig` (**new file in the target tree**) | Parses argv into a checked command, handles usage errors, prints help/version | `parseArgs`, `printHelp`/`printUsage` |
| `src/main.zig` (program-running part) | File reading and the shared compile+execute route for every run mode (file/inline/REPL/standalone) | `executeCode`, `readSourceFile`, `isFilePath` |
| `src/main.zig` (REPL part) | The session loop: prompts, complete-block accumulation (`blockComplete`), per-block execution | `runRepl`, `blockComplete` |
| `src/main.zig` (packaging part) | Compile-checks, then packages a standalone executable with its footer | `buildStandalone` |
| `src/installer.zig` | Library-management commands on the install/search side and local/plugin store scanning | `Installer.installLibrary`, `Installer.searchLibraries`, `scanModuleStore`, `scanPluginDir` |
| `src/main.zig` (completion part) | Generates completion scripts for bash/zsh/fish | `generateBashCompletion`, `generateZshCompletion`, `generateFishCompletion`, `unsupportedShell` |

Current-state note (not the target standard): all argument parsing and command dispatch currently lives in one large `mainInner` function in `src/main.zig` (from line 193) together with the program-running helpers in the same file - the plug-in point is prepared at the target tree's `cli.zig` layer (see file-organization.md) but not yet split out. Three points differ from this design and must change when implementing: build currently trial-runs the program before packaging, the REPL currently initializes execution afresh per block so state does not persist across blocks, and failed file reads currently exit 1 silently, and the library-management commands above are the target forms - the current parser still accepts the old `-install`/`-list`/`-search`/`-plugins` forms at `args[1]`; moving them under the `module` group without leading dashes is mainInner/`cli.zig` implementation work.

## CLI Test Checklist

1. Argument parsing: no arguments, each command missing its required argument, each global flag, an unknown `-`-prefixed argument - correct output channel (stdout/stderr) and exit code per the table.
2. Program runs: a `.ko` file, an existing extension-less file, inline code for `run` - each route yields exit codes 0/2/3/4 per the program's outcome; a failed file read exits 1 with a stderr message in the target.
3. REPL: primary/continuation prompts match the complete-block state; `exit`/`quit` end the session only on an empty block; EOF runs a final complete block then prints `bye`; one block's error does not kill the session; in the target, declarations from earlier blocks are visible in later ones.
4. Standalone: in the target, `ko build` does not run the program while packaging (no build-time side effects); a packaged binary ignores all argv and runs the embedded program under the same exit-code table.
5. Libraries: `module install` with valid/invalid names, `module list` listing only the local store (no URL query), `module search` querying the URL and returning JSON, `module plugins` skipping absent directories - correct output channels and exit codes for each success/failure case.
6. Help/version/completion: `--help`/`-h` and `--version` print to stdout exiting 0; completion for all three shells prints the right script exiting 0, a wrong/missing shell exits 1 on stderr.