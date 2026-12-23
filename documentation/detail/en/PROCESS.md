# Process Visibility on the Terminal (Process) — Detail

Detailed companion to `SPECIFICATION.en.md` Section XIII (process manager visibility) and the program-running section of `CLI.md` (the source name passed into the execution layer). This file records a single display decision: **the process title is one line, updated in place whenever the running function changes — it prints no extra lines to the terminal per call/return.** Command semantics and I/O channels belong to `CLI.md` and `STDERR.md`; this file owns only how the process is displayed.

## Overview: How It Currently Displays

When a generated binary runs, it exposes itself in the process manager in the one-line format `file:main-function` (SPEC Section XIII). Two states of the same process:

| Running state | Display |
|---|---|
| Inside the `main` block | `test.ko:main` |
| Entered the `test_func` function | `test.ko:main-test_func` |

This lets external tools and debuggers track which file, main block, or function is currently executing.

## Source of the Display Name

- The base part before `:` is the **source name passed in by `CLI.md`**: the file path as given when running a file, or `<repl>` when running inline code, or `<standalone>` when running a standalone artifact (`CLI.md` program-running section).
- The `main` part is fixed for the main program block; while a function is running, the current function name is appended after `-` (`main-test_func`, SPEC Section XIII).
- This file does not redefine how file vs. inline is classified or how the source name is chosen — that rule belongs to `CLI.md`; changing the source name there changes the display here to the same base value.

## In-Place Update, No Consecutive Lines

**Design decision:**

- Entering a function: the running suffix on the **same single title line** changes to that function's name; the function returning restores `file:main`. Each state change rewrites the current line; it is not a new history line.
- Changing functions **prints no line** to stdout or stderr: the process title lives outside the program's two data channels, so program output stays byte-identical to having no process display.
- Testable consequence: a program making many nested calls still has exactly one title line at any moment, and capturing the program's stdout contains no process-display lines.

## Channel Separation

- **Process title** (above): only for the process manager/debugger to observe the running state; not data.
- **stdout**: help, version, library-management command results, and all program data printed — per the channel rules in `CLI.md`.
- **stderr**: compile/run diagnostics and command errors — block format and `E####` codes belong to `STDERR.md`. The REPL prints its prompts and `exit code: <n>` under `CLI.md` rules, not under process visibility.

## Current Status

This section is the target-design standard in the SPEC. Current `src/` has no code that retitles the process (nothing rewrites `argv[0]` or names the generated binary's process) — the real binary still runs under its executable's default name. In the target implementation, the title-setting mechanism belongs to the program-running layer described by `CLI.md` (after the source name has been passed in), with the one-line in-place semantics above; for the concrete responsible target files see the corresponding section in `CLI.md`.

## Testing

1. Drive the path `main` -> enter function -> return: the title is `file:main`, then `file:main-<function>`, then back to `file:main`, all on the same single line.
2. Capture stdout/stderr of a program with nested calls: no process-display lines appear in the output data.
3. Run inline and standalone: the title base is `<repl>` and `<standalone>` respectively instead of a file path.

---