# Stderr - Detail

Detailed companion to `SPECIFICATION.md` Section IX (Error Handling Mechanism) and the exit-code table in `CLI.md`. This is the **target design** for every diagnostic message in the `.ko` system (compile time, run time, CLI): every error is emitted to **stderr** in one single template carrying a stable `E####` error code, readable at a glance - what happened, where, why, and how to fix it. The template and code table below are the standard to implement and test against; whatever current `src/` does not yet do is stated openly in Responsible Functions. Related files: catching errors with `<catch>` in `CATCH.md`; process exit codes and per-command output channels in `CLI.md`; programs print only to stdout in `PRINT.md`.

## Overview

Stderr is the sole diagnostic channel: compile errors, uncaught runtime errors, CLI usage errors and out-of-program IO errors all print to stderr, while stdout belongs to user program output (and legitimate CLI results such as help and search JSON). Each failure prints **exactly one diagnostic block** in the template below - error name, `E####` code, location, the source line with its caret underline, one explanation line contrasting expected vs actual, and one fix-hint line. The `E####` code is the fixed identifier of each error kind, never reused for another meaning, so users can look up and report errors by code instead of quoting the message verbatim.

## Syntax

The diagnostic block template (every block follows exactly this shape; lines after the first may be absent when there is no source location):

```text
<ErrorName> [<Ecode>] at <file>:<line>:<col>
    <original source line>
    <alignment spaces/tabs>^^^^
    = <one-line explanation: expected what, actual what>
    = hint: <one concrete fix suggestion>
```

- Line 1 is the line that matters when skimming: the `.ko` error name, the error code in square brackets, then the source location. Errors without a source location (CLI/IO errors) drop the `at ...` part and instead get an explanation line naming the command/path involved.
- The source line prints the offending line verbatim and the `^^^^` line underlines exactly the error span (at least 1 caret), keeping tabs intact so columns stay aligned - this algorithm already exists in the current parser diagnostics (see Responsible Functions).
- The last two lines always start with `= ` (the explanation) and `= hint: ` (the fix suggestion); their wording is the fixed technical English of the template, while error names, codes and locations stay identical across doc languages.

### Examples

```text
SyntaxError [E0001] at main.ko:3:14
    int(100 ~hp
             ^
    = expected ')' before '~hp'
    = hint: close the parenthesis: int(100)~hp

IndexError [E1003] at main.ko:12:5
    int(ages<5>)~x
        ^^^
    = index 5 is outside the sequence of length 4 (valid: 0..3)
    = hint: check <len>^(ages) before accessing, or slice with ages<0:4>

UsageError [E2001]
    = no command specified
    = hint: run 'ko --help' or 'ko run <file.ko>'
```

## Emission Rules

1. **Right channel:** every diagnostic goes to stderr; stdout never carries diagnostics. An error caught by `<catch>` stays **silent** at the system layer - the handler alone decides what to print to stdout via `<printf>` (**design decision**; current `src/` prints the error line as soon as it is raised, even when still catchable - see the sync note).
2. **Right moment:** compile errors print their blocks before the program runs and the program never runs; a runtime error prints only when it escapes every `<catch>` (uncaught), at the moment the program stops - never in the middle of a user `<printf>` already printing. Several collected compile errors print back to back, one block each, separated by one blank line.
3. **Readable at a glance:** the explanation line names concrete values (the index compared against the length, expected vs actual type, the missing variable/key/member name), never a generic "an error occurred". Every message is a single line: newlines inside details are replaced by spaces so the block shape never breaks.
4. **Source location:** the compiled file name plus the 1-based line:col of the raise point; inline runs use the source name `<inline>`, the REPL uses `<repl>` with the line:col inside the running block (after the diagnostic block, the REPL also prints an `exit code: <n>` line to stderr and the session continues - see `CLI.md`).
5. **Matching exit code:** a diagnostic block always pairs with the exit code of its `E####` group: `E0xxx` exits 2 (compile), `E1xxx` exits 3 (uncaught runtime; `E1013` end-of-input alone exits 4 when uncaught; the process-level exceptions `E1021` and the core-runtime failure case of `E1014` exit 5), `E2xxx` exits 1 (CLI/out-of-program IO). The full exit-code table is in `CLI.md`.
6. **Colour and machine formats:** only when stderr is a terminal (TTY) are the error name/code bolded; when piped/redirected, or when `NO_COLOR` is set, plain text is printed. The text content is identical in both modes, only display attributes differ (**design decision**).
7. **No wrapper layer:** one failure prints exactly one block - no "an error occurred" banner, no final summary, no stack trace in v1; a child process diagnostic the system invoked (for example a failing `git` inside the installer) is folded into the explanation/`hint` lines of the matching CLI block instead of being dumped raw to stderr.

## Error Code Catalog

Codes follow range groups: `E0xxx` compile time (exit 2), `E1xxx` runtime (exit 3, `E1013` exits 4 when uncaught), `E2xxx` CLI/out-of-program IO (exit 1). The "Caught?" column says whether the error name is catchable with `<catch>(`...`)` per `CATCH.md`. Detail-defined names that current `src/` does not map fully are flagged in the sync notes of `CATCH.md`.

| Code | Error name | Stage | Caught? | Sample explanation line |
|------|------------|-------|---------|-------------------------|
| E0001 | `SyntaxError` | Compile time: lex/parse and static checks (misplaced statement, malformed `<catch>`...) | No | `expected ')' before '~hp'` |
| E0002 | `UnknownSystemTag` | Target compile time: nonexistent system tag (currently detected at run time) | No | `unknown system tag <foo>` |
| E1001 | `TypeError` | Runtime: wrong type, type mixing, unassigned `null`, wrong-typed cell writes... | Yes | `cannot write string into int cell 'age'` |
| E1002 | `NameError` | Runtime: undeclared/deted name, reading `error` outside a catch body... | Yes | `variable 'payload' does not exist` |
| E1003 | `IndexError` | Runtime: index/slice bounds out of range | Yes | `index 5 is outside the sequence of length 4 (valid: 0..3)` |
| E1004 | `KeyError` | Runtime: missing dict key | Yes | `key 'name' not found in dict` |
| E1005 | `MemberError` | Runtime: nonexistent field/method on an instance | Yes | `member 'mana' not found on Monster` |
| E1006 | `CallError` | Runtime: calling a non-function/non-method value | Yes | `cannot call int value as function` |
| E1007 | `ArgumentError` | Runtime: wrong argument count at a call | Yes | `function 'f' expects 2 arguments, got 3` |
| E1008 | `DivideByZeroError` | Runtime: division or remainder by zero | Yes | `division by zero` |
| E1009 | `OverflowError` | Runtime: 64-bit int overflow in `+`/`-`/`*` | Yes | `int overflow: 9223372036854775807 + 1` |
| E1010 | `RangeError` | Runtime: value outside the allowed domain of a conversion / slice `step` / negative `bytes(n)` | Yes | `slice step must be >= 1, got 0` |
| E1011 | `MemoryError` | Runtime: `dete` on a still-existing `null` cell and other memory-domain errors (defined in `MEMORY-ko.md`) | Yes | `cell 'x' is null, nothing to free` |
| E1012 | `LoopError` | Runtime: loop step equal to 0 (defined in `LOOP.md`) | Yes | `loop step must not be 0` |
| E1013 | `InputError` | Runtime: `<input>` hits EOF; uncaught exits 4 | Yes | `end of input while reading` |
| E1014 | `OutOfMemory` | Runtime: allocation failure for new content | Yes | `out of memory while allocating sequence` |
| E1015 | `RuntimeError` | Runtime: fallback name when the lower layer cannot map to a specific name (see `CATCH.md`) | Yes | `runtime error: <lower-layer detail>` |
| E1016 | `NullUnassigned` | Program end: a `null` variable never assigned | No | `variable 'v' is still null at program end` |
| E1017 | `ClassError` | Runtime: nonexistent class at instance creation | Yes | `class 'Hero' not found` |
| E1018 | `ImportError` | Runtime/CLI: native module load failure (with the failing subcommand detail) | Yes (when raised inside a program) | `import failed: <detail>` |
| E1019 | `ParseError` | Runtime: a runtime/module operation returning `KO_PARSE_ERROR` when parsing an input at run time (a syntax error in the `.ko` source itself is compile-time `E0001`) | Yes | `parse error in module 'Widget': expected ':' in setting` |
| E1020 | `IOError` | Runtime: a system IO operation failing at run time (runtime/module file open/read/write) | Yes | `io error: cannot open 'missing.txt' (no such file)` |
| E1021 | `StackOverflow` | Process level: unbounded/over-deep recursion hitting the runtime stack guard - never reaches a landing pad | No | `stack overflow: call depth exceeded the process stack` |
| E2001 | `UsageError` | CLI: missing command/required argument, unknown flag or subcommand | No | `no command specified` |
| E2002 | `FileError` | CLI/IO: reading/writing the program file failed, with its path | No | `cannot read 'main.ko'` |
| E2003 | `ModuleNotFound` | CLI: module absent from the Module Store/local store | No | `module 'foo' not found` |
| E2004 | `InvalidLibraryName` | CLI: library name outside the naming pattern, blocked before any network access | No | `invalid library name 'foo/bar'` |
| E2005 | `ModuleInstallFailed` | CLI: install pipeline failed at the clone/`.zip`-check/zip-slip-guard/sample-build step... (the failing step is in the explanation line) | No | `installation failed at step 'clone': <detail>` |
| E2006 | `NetworkError` | CLI: Module Store query failed (network/DNS/HTTP) | No | `module store unreachable: <detail>` |
| E2007 | `BuildFailed` | CLI: `ko build` packaging failed at the check/package step | No | `build failed with exit code <n>` |

- **Design decision:** once assigned, an `E####` code never changes meaning and is never reused for a different error name; a new error always takes the next number in its group. The second column is the `.ko` name used inside `<catch>` (the `E1xxx` group) or the compile/CLI diagnostic name (the `E0xxx`/`E2xxx` groups) - one error has exactly one code.
- **Design decision:** explanation-line messages are produced at the raise point together with the concrete values involved (index, length, types, missing name) and travel verbatim to the final diagnostic block if nobody catches the error - the stderr emission layer adds nothing beyond the template above.

### Per-Code Details

This section spells out each code one by one: the situations that raise it, the exact stderr block printed when the error escapes every `<catch>` (or immediately at compile time for the `E0xxx` group), and how to recognise and fix it. The sample blocks use the same template as the Syntax section.

### E0001 `SyntaxError` — compile time, exit 2, not catchable

- When it arises: the lexer/parser cannot read the program - a missing `)`, `]` or `}`; a `<catch>(...)` missing its error name; a catch body missing its `[ ]` block; or a static check finding a statement where it does not belong (for example creating an ordinary variable outside the main block, where only function/class/import declarations may sit in SECTIONs A-C).
- Block printed (immediately at compile time, the program never runs):

```text
SyntaxError [E0001] at main.ko:3:14
    int(100 ~hp
             ^
    = expected ')' before '~hp'
    = hint: close the parenthesis: int(100)~hp
```

- Fix: the caret points at the exact offending token; add the missing closing character, or move the statement into the main block/function body where it belongs.

### E0002 `UnknownSystemTag` — target compile time, exit 2, not catchable

- When it arises: a system tag that does not exist in the `.ko` tag system is used (for example `<foo>`) - the current code detects this at run time via `evaluateSystemTag`; in the target it is a compile error because tags resolve statically.
- Block printed:

```text
UnknownSystemTag [E0002] at main.ko:7:5
    <foo>("x")
    ^^^^
    = unknown system tag <foo>
    = hint: use a known system tag such as <printf>, <input>, <len>, <now>
```

- Fix: check the tag spelling; the valid tag list lives in the matching detail files (`PRINT.md`, `INPUT.md`, `NOW.md`, `MEMORY-ko.md`...).

### E1001 `TypeError` — runtime, exit 3, catchable

- When it arises: a wrong type anywhere - arithmetic mixing two different types, ordering comparison across types, using an unassigned `null` in an operation/print/call, writing a wrong-typed value into a typed cell (variable/element/field), a non-`int` index, a dict key of the wrong declared key type, reassigning a `none` variable, `<now>(none)>var`.
- Block printed when nobody catches it:

```text
TypeError [E1001] at main.ko:9:5
    <now>("full")>age
    = cannot write string into int cell 'age'
    = hint: age holds int; convert the value first, e.g. int(<len>^("full"))~n
```

- Fix: read the explanation line naming the expected and actual types; convert explicitly with `int(...)`/`string(...)`... or fix the expression to match the target cell type. The failing statement leaves the target cell unchanged.

### E1002 `NameError` — runtime, exit 3, catchable

- When it arises: reading/writing/finding a never-declared name, a name destroyed entirely by `<memory>dete`, reading the intrinsic `error` outside a `<catch>` body, or resolving a path whose root no longer exists - this check runs before evaluating any accompanying expression (for example a `<now>` right-hand side).
- Block printed when nobody catches it:

```text
NameError [E1002] at main.ko:6:10
    int(payload + 1)~v
        ^^^^^^^
    = variable 'payload' does not exist
    = hint: declare it first, e.g. int(0)~payload, or check it was not dete'd
```

- Fix: declare the name before use in a visible scope, or re-check the earlier `dete`; a dete'd variable must be freshly redeclared to exist again.

### E1003 `IndexError` — runtime, exit 3, catchable

- When it arises: an access index outside `[0, len)`, including negative, at any level of a nested path; slice bounds outside `[0, len]` or `end < start`; a string/bytes byte index out of range.
- Block printed when nobody catches it:

```text
IndexError [E1003] at main.ko:12:5
    int(ages<5>)~x
        ^^^
    = index 5 is outside the sequence of length 4 (valid: 0..3)
    = hint: check <len>^(ages) before accessing, or slice with ages<0:4>
```

- Fix: print/try `<len>^(<sequence>)` to learn the real length and check a computed index before accessing; slicing is the safe way to take a range.

### E1004 `KeyError` — runtime, exit 3, catchable

- When it arises: reading a dict key that does not exist (including a key just dete'd out of the dict), or a missing intermediate key in a nested path such as `table{'users'}{'name'}` when `table` has no `'users'` key.
- Block printed when nobody catches it:

```text
KeyError [E1004] at main.ko:8:5
    string(dic{'name'})~n
           ^^^^^^
    = key 'name' not found in dict
    = hint: keys are created by writing <now>(v)>dic{'name'}; check spelling and case
```

- Fix: check the key spelling and that the key was created/written earlier; create a new key by writing with `<now>` at the final step (see `DIC.md`).

### E1005 `MemberError` — runtime, exit 3, catchable

- When it arises: accessing a field or calling a method that does not exist on an instance (`$obj~mana` when the class has no such field), or accessing a member on a non-instance value.
- Block printed when nobody catches it:

```text
MemberError [E1005] at main.ko:15:9
    int($m1~mana)~v
         ^^^^^^
    = member 'mana' not found on Monster
    = hint: fields and methods are declared inside the class; check the spelling
```

- Fix: cross-check the field/method name against the class declaration; note `@private` fields are still reachable through the `$instance~field` path as usual.

### E1006 `CallError` — runtime, exit 3, catchable

- When it arises: calling a value that is not a function/method (calling an `int`, a variable holding no function...), or calling a method on a non-instance value.
- Block printed when nobody catches it:

```text
CallError [E1006] at main.ko:11:5
    int(~hp(3))~v
        ^^^^^
    = cannot call int value as function
    = hint: hp is a variable, not a function; call a declared function with ~name(...)
```

- Fix: only call declared functions by `~<name>(...)`, methods by `$<instance>~<name>(...)`, or builtins/modules by `<$alias>(...)`.

### E1007 `ArgumentError` — runtime, exit 3, catchable

- When it arises: calling a function/method/builtin with an argument count different from the declared parameters - checked before the body runs, so the body never starts half-way.
- Block printed when nobody catches it:

```text
ArgumentError [E1007] at main.ko:4:5
    int(~add(1))~v
        ^^^^^^^^
    = function 'add' expects 2 arguments, got 1
    = hint: pass one value per parameter: add(int~a, int~b) is called as ~add(x, y)
```

- Fix: recount the parameters in the declaration and add/remove call arguments to match.

### E1008 `DivideByZeroError` — runtime, exit 3, catchable

- When it arises: division (`/`) or remainder (`%`) by zero on `int` (and `byte`) - including a divisor expression that computes to 0 at run time. Dividing `freal` by 0.0 does not raise this (it yields infinity/NaN per IEEE, see `TYPE.md`).
- Block printed when nobody catches it:

```text
DivideByZeroError [E1008] at main.ko:5:9
    int(100 / 0)~q
        ^^^^^^^
    = division by zero
    = hint: guard the divisor, or catch it: <catch>(`DivideByZeroError`) [ <return>(0) ]
```

- Fix: check the divisor before dividing, or place `<catch>(`DivideByZeroError`)` in the enclosing function around the division as in the `safe_divide` pattern in `FUNC.md`.

### E1009 `OverflowError` — runtime, exit 3, catchable

- When it arises: `+`, `-` or `*` on `int` overflowing the 64-bit range (result above `9223372036854775807` or below `-9223372036854775808`) - arithmetic is overflow-checked, never silently wrapping; converting an `int` to `byte` outside `0..255` belongs to this same overflow family.
- Block printed when nobody catches it:

```text
OverflowError [E1009] at main.ko:6:5
    int(hp + 1)~next
    = int overflow: 9223372036854775807 + 1
    = hint: check the range before arithmetic, or split the computation into smaller steps
```

- Fix: narrow the value range (check bounds before adding/multiplying), or compute in smaller steps with `freal` if the true value range really exceeds 64-bit `int`.

### E1010 `RangeError` — runtime, exit 3, catchable

- When it arises: a value outside the allowed domain of a conversion/slice while still being a valid `int` - a slice `step` smaller than 1, and `bytes(n)` with negative `n`; distinct from `E1003`: wrong slice *bounds* are `IndexError`, a wrong *step* is `RangeError` (defined in `TYPE.md`/`LIST.md`).
- Block printed when nobody catches it:

```text
RangeError [E1010] at main.ko:10:5
    n<0:6:0>~sub
    = slice step must be >= 1, got 0
    = hint: use a positive step, e.g. n<0:6:2>
```

- Fix: use a step of at least 1 and check `n >= 0` before calling `bytes(n)`.

### E1011 `MemoryError` — runtime, exit 3, catchable

- When it arises: a memory operation touches a cell that still exists but has no content to free - typically `<memory>dete(x)` while `x` is still an unassigned `null` variable; distinct from `E1002`: a fully destroyed variable is `NameError`, a still-existing-but-empty one is `MemoryError` (defined in `MEMORY-ko.md`).
- Block printed when nobody catches it:

```text
MemoryError [E1011] at main.ko:7:5
    <memory>dete(x)
    = cell 'x' is null, nothing to free
    = hint: assign a value first, or this dete is a no-op you can remove
```

- Fix: only `dete` variables that hold content; if the variable is still `null`, remove that `dete` or assign a value / convert to `none` first.

### E1012 `LoopError` — runtime, exit 3, catchable

- When it arises: a `for` loop step equal to 0 - detected on loop entry, the body never runs; distinct from a wrong stop condition (a zero-iteration loop is valid) and from step-addition overflow (that is `E1009`) (defined in `LOOP.md`).
- Block printed when nobody catches it:

```text
LoopError [E1012] at main.ko:9:1
    <for.f>(~i=0(0)&=10) [
    = loop step must not be 0
    = hint: give the loop a non-zero step, e.g. (~i=0(1)&=10)
```

- Fix: give the loop a non-zero step in the needed direction; to skip the loop entirely, make the stop condition false from the start instead of using step 0.

### E1013 `InputError` — runtime, exit 4 when uncaught, catchable

- When it arises: `<input>` reads at end of input (EOF) with no `<catch>(`InputError`)` catching it - the user closed stdin early, or a script feeds fewer lines than the program reads. This is the only `E1xxx` code with exit code 4.
- Block printed when nobody catches it:

```text
InputError [E1013] at main.ko:4:5
    <input>("Name: ")&=name
    = end of input while reading
    = hint: provide more input, or catch it with <catch>(`InputError`) [...]
```

- Fix: ensure the input holds enough lines for the program reads, or catch `InputError` to leave a read loop in a controlled way (see `INPUT.md`).

### E1014 `OutOfMemory` — runtime, exit 3, catchable

- When it arises: allocating new content fails for lack of memory (a very large sequence/string/bytes, deep-cloning a large container...) - the target cell keeps its old content under the safe-overwriting rule in `NOW.md`, leaving nothing half-built behind.
- Block printed when nobody catches it:

```text
OutOfMemory [E1014] at main.ko:13:5
    bytes(<len>^(big) * 4)~buf
    = out of memory while allocating 16777216 bytes
    = hint: reduce the requested size or free unused values with <memory>dete first
```

- Fix: shrink the allocation size, free values no longer used early, or process in pieces instead of duplicating everything at once. Distinct case: if the failing allocation sits inside core runtime memory (the cell store cannot grow any further) no landing pad can run - the runtime prints the `E1014` block and ends the process with code 5 as a process-level failure (see `ABI.md`, Error Handling).

### E1015 `RuntimeError` — runtime, exit 3, catchable

- When it arises: an error from the lower layer (especially a native module via KO-ABI) cannot be mapped to a more specific error name - the final fallback name of the mapping chain in `CATCH.md`, with the lower-layer detail attached in the explanation line.
- Block printed when nobody catches it:

```text
RuntimeError [E1015] at main.ko:18:5
    <$net>("https://example.invalid")~r
    = runtime error: connection refused (native module 'net')
    = hint: check the module state/code in the detail above; catch `RuntimeError` only as a last resort
```

- Fix: read the attached detail to find the real cause (usually on the native-module side); use `<catch>(`RuntimeError`)` only as a last-resort safety net when the specific error kind cannot be foreseen.

### E1016 `NullUnassigned` — program end, exit 3, not catchable

- When it arises: the program ends while a variable still holds a never-assigned `null` - detected by the end-of-program sweep, after every `<catch>` has lost its chance, so it cannot be caught (see `TYPE.md`, null/none).
- Block printed at end:

```text
NullUnassigned [E1016]
    = variable 'v' is still null at program end
    = hint: assign it with <now>(...)>v or convert it with <enone>^(v) before the program ends
```

- Fix: assign a real value with `<now>`, or convert to `none` outright with `<enone>^(<name>)`, before the program ends.

### E1017 `ClassError` — runtime, exit 3, catchable

- When it arises: instantiating an instance from an undeclared class (misspelled class name, or the class declaration sits after the instantiation point in execution order).
- Block printed when nobody catches it:

```text
ClassError [E1017] at main.ko:8:5
    ~Hero~p1
    ^^^^^^
    = class 'Hero' not found
    = hint: declare the class with Hero !class [ ... ] before instantiating it
```

- Fix: check the class name spelling and ensure the class declaration has executed before the instantiation point.

### E1018 `ImportError` — runtime/CLI, exit 3 inside a program, catchable when raised in-program

- When it arises: loading a native module fails - the shared library cannot be opened, the compile/link step or the open-check while processing `@import($Module)~alias` fails, or a module call returns an allocation/system error; the failing step detail is in the explanation line.
- Block printed when nobody catches it (raised in-program at run time):

```text
ImportError [E1018] at main.ko:2:1
    @import($Widget)~w
    = import failed: cannot open shared library 'libwidget.ko.so'
    = hint: install the module with 'ko module install Widget' and check the library path
```

- Fix: install/recheck the module with `ko module install <name>` and confirm the library sits in the local store the program scans (see `IMPORT.md`/`INSTALL.md`).

### E1019 `ParseError` — runtime, exit 3, catchable

- When it arises: a runtime/module operation must parse an input at run time (a configuration/format string handed to a module...) and the parse fails, returning the `KO_PARSE_ERROR` status to the landing pad - matched by `<catch>(`ParseError`)` like every other runtime error name. Keep it strictly distinct from `E0001`: a syntax error in the `.ko` file itself is a compile error, the program never runs, and no catch can catch it.
- Block printed when nobody catches it:

```text
ParseError [E1019] at main.ko:14:5
    <$widget>("hp==fast")~r
    = parse error in module 'Widget': expected ':' in setting
    = hint: check the input format passed to the module call
```

- Fix: compare the input format the module expects against the actual value passed at the call site (the explanation line names the exact failing parse position inside the module).

### E1020 `IOError` — runtime, exit 3, catchable

- When it arises: a system IO operation performed by the runtime/a module fails while the program runs - opening/reading/writing a file, listing a directory, accessing a nonexistent path...; distinct from `E1013` `InputError`, which is only `<input>` end-of-input on stdin. `IOError` always carries the concrete path or operation in its explanation line.
- Block printed when nobody catches it:

```text
IOError [E1020] at main.ko:11:5
    <$os>("missing.txt")~f
    = io error: cannot open 'missing.txt' (no such file)
    = hint: check the path exists, or catch `IOError` to fall back to a default
```

- Fix: check that the path exists and is accessible; if the failure is an expected possibility by program design, catch `IOError` to take a controlled fallback path.
### E1021 `StackOverflow` — process level, exit 5, not catchable

- When it arises: unbounded or over-deep recursion drives the process stack into the runtime guard - from that point no landing pad or handler can run any more, so this is never a `.ko` error catchable with `<catch>` under any name (not even this `StackOverflow`). The runtime writes the diagnostic block directly with one allocation-free write to fd 2, then ends the process with exit code 5, running no user `deinit`/cleanup and raising no `abort()` signal (design in `ABI.md`, Error Handling).
- Block printed when the guard is hit:

```text
StackOverflow [E1021]
    = stack overflow: call depth exceeded the process stack
    = hint: reduce recursion depth or convert the recursion into a loop
```

- Fix: put an explicit recursion-depth limit in code (count nested calls), or rewrite the recursion as a state-carrying loop; in the REPL, code 5 ends the whole session (the sole exception to errors not killing the session, see `CLI.md`).
### E2001 `UsageError` — CLI, exit 1, not catchable

- When it arises: invoking `ko` with no command, a command missing its required operand (no library name / no query / no file), an unknown subcommand under `module`, or a `-`-prefixed argument matching no command/flag.
- Block printed (replacing today's free-form one-line `Error: ...`):

```text
UsageError [E2001]
    = no command specified
    = hint: run 'ko --help' or 'ko run <file.ko>'
```

- Fix: follow the `hint:` line (it always names the exact command plus required operands to type) and re-run.

### E2002 `FileError` — CLI/IO, exit 1, not catchable

- When it arises: reading the program file fails (nonexistent file, no read permission, a directory...), or writing the build output file fails; the offending path is always in the explanation line.
- Block printed:

```text
FileError [E2002]
    = cannot read 'maim.ko'
    = hint: check the path spelling and read permission, then retry 'ko run <file.ko>'
```

- Fix: re-check the path and read permission, run from the file directory or pass an absolute path.

### E2003 `ModuleNotFound` — CLI, exit 1, not catchable

- When it arises: the module name does not exist on the Module Store at install time (the store returns an empty/`null` detail for that name), or a check references a module absent from the local store.
- Block printed:

```text
ModuleNotFound [E2003]
    = module 'wudget' not found
    = hint: check the spelling, or list what exists with 'ko module search <query>'
```

- Fix: cross-check the name spelling (case-sensitive) and search again with `ko module search`.

### E2004 `InvalidLibraryName` — CLI, exit 1, not catchable

- When it arises: the library name passed to `ko module install` contains characters outside the allowed naming pattern (`/`, spaces, odd characters...) - blocked before any network access, so no query is ever sent.
- Block printed:

```text
InvalidLibraryName [E2004]
    = invalid library name 'foo/bar'
    = hint: use a plain module name of letters, digits, '-' and '_' only
```

- Fix: pass the plain module name exactly as published on the Module Store, not a URL or a path.

### E2005 `ModuleInstallFailed` — CLI, exit 1, not catchable

- When it arises: the install pipeline stops midway at a specific step - the store query succeeds but yields a broken `githubLink`, clone fails/times out, the repo does not contain exactly one `.zip`, a zip entry escapes the target directory (zip-slip), `module.json` is missing/wrong, or the sample compile/open-check fails; the explanation line always names the failing step with the lower-layer detail, and the failed install is auto-cleaned while any previous install stays intact.
- Block printed for a clone-step failure:

```text
ModuleInstallFailed [E2005]
    = installation failed at step 'clone': repository not reachable
    = hint: check the network connection and the module name, then retry 'ko module install <name>'
```

- Fix: read the step name in the explanation line and fix exactly that step (network for `clone`, contact the module author for `.zip`/`module.json` steps, then re-run the command).

### E2006 `NetworkError` — CLI, exit 1, not catchable

- When it arises: a Module Store query fails at the network layer (unresolvable host, timeout, HTTP error) during `ko module search` or the first step of `module install`, before ever reaching the clone step.
- Block printed:

```text
NetworkError [E2006]
    = module store unreachable: dns lookup failed for ko-lang.ai.studio
    = hint: check the network connection, or override the store address with KO_MODULE_STORE_URL
```

- Fix: check the network/DNS connection; for an internal store, point `KO_MODULE_STORE_URL` at the right address.

### E2007 `BuildFailed` — CLI, exit 1, not catchable

- When it arises: packaging with `ko build` fails at the compile-check step or at writing the output executable (unwritable output path, full disk...) - distinct from `E0001`/`E0002`, which are errors of the source program itself; this is an error of the packaging operation.
- Block printed:

```text
BuildFailed [E2007]
    = build failed with exit code 2
    = hint: fix the compile diagnostic above first, then rebuild with 'ko build <file.ko>'
```

- Fix: if the exit code in the explanation line is 2, fix the compile diagnostic printed just above first; for a file-write failure, check the output directory permission and free disk space.

## Channel Ownership

- Stdout belongs to the user program and to legitimate CLI results (help, `--version`, `module search` JSON, program output); stderr belongs to system diagnostics. The channels never mix: a program printing data to stdout is never interrupted mid-print by a diagnostic block, because the block appears only once the program has stopped on an error, or before it ever ran.
- In the REPL, prompts and block output go to stdout as in file runs, while the diagnostic block and the `exit code: <n>` line go to stderr and the session continues with the next block - one block error never writes its diagnostic block to stdout and pollutes earlier block results.
- Child processes the system invokes on the user behalf (the installer calling `git`/a sample compiler...) have their stdout/stderr captured: discarded on success, folded into the explanation line of the matching `E2005`/`E1018` block on failure - user stderr never contains raw child-process output.

## Responsible Functions in src

- `src/parser.zig`: `printDiagnosticSlice` (1436, prints `error: <message> at <line>:<col>..<line>:<col>`) and `printDiagnosticSliceWithSource` (around 1445, prints `<line>:<col>: error: <message>` with the source line and the `^^^^` underline from the span, 1461-1479) are closest to the target template -> target: `src/frontend/diagnostics.zig` (adding `E####` codes, explanation and `hint` lines).
- `src/vm.zig`: `raiseError` (804) currently sets the error flag and prints `<ErrorName>: <detail>` through `stdoutWriter()` (121) - even when a `<catch>` can still handle the error; `setOutputWriter` (96) redirects output for tests -> target: `src/runtime/dispatch.zig` (emits the diagnostic block to real stderr, only once the error escapes every handler, with its `E1xxx` code).
- `src/main.zig`: CLI print sites through `std.Io.File.stderr()` with per-command free-form templates (`Error: ...` around 184-188 and 208-211, the shell guard 78-82, install/search 244-316, build 366-369) and the `executeCode` exit mapping (parse failure to 2 around 583-606, end of input to 4 and runtime error to 3 at 624-626) -> target: `src/cli.zig`, sharing one diagnostic-block emitter across compile/runtime/CLI.
- `src/installer.zig`: the Zig errors `InvalidLibraryName` (29), `LibraryNotFound` (43), `CommandFailed` (72), `NoZipFile` (230), `ZipSlip` (346), `CommandTimeout` (360) that `main.zig` currently prints raw as `{any}` -> target: mapped to the `E2003`-`E2006` group with an explanation line naming the failing pipeline step.
- **Known sync notes:** current `src/` has no `E####` codes at all, and the three subsystems print diagnostics in three different templates (parser: location + source line; VM: `Name: detail` to stdout; CLI: one-line `Error:` to stderr); this file unifies all three into one coded template - that is target implementation work, not a description of today's VM behavior.

## Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| The diagnostic block of the failure itself | Every catalog error (compile errors print before running, uncaught runtime errors print at stop, CLI/IO errors replace today's free-form one-liners) | Stderr, with the exit code of its `E####` group |
| Failure to write stderr (closed/broken channel) | Stderr closed, piped into a closed pipe, disk full when stdout/stderr share a full file | **Design decision:** the write failure is ignored - the program has already failed, the exit code does not change, and there is no fallback channel to report through (**never** fall back to stdout) |
| Caught errors printed anyway | Current `raiseError` prints the error line at raise time through `stdoutWriter()`, even when `<catch>` handles it | Known current-state deviation, to be fixed per Emission Rule 1 |
| Channel mixing in the REPL | One block diagnostic leaking onto stdout and polluting earlier block output | Deviation to avoid: diagnostics and `exit code: <n>` always stay on stderr |

## Worked Example

```text
--- running a file with a compile error (exit 2, no stdout output at all) ---
SyntaxError [E0001] at main.ko:3:14
    int(100 ~hp
             ^
    = expected ')' before '~hp'
    = hint: close the parenthesis: int(100)~hp

--- running a program with an uncaught runtime error (stdout already has 'start', exit 3) ---
start
IndexError [E1003] at main.ko:12:5
    int(ages<5>)~x
        ^^^
    = index 5 is outside the sequence of length 4 (valid: 0..3)
    = hint: check <len>^(ages) before accessing, or slice with ages<0:4>

--- a CLI module-install failure (exit 1) ---
ModuleInstallFailed [E2005]
    = installation failed at step 'clone': repository not reachable
    = hint: check the network connection and the module name, then retry 'ko module install <name>'
```

Expected result: the compile block appears before any output and the program never runs; the runtime block appears after the already-printed valid output `start` (no rollback) with exit code 3; the CLI block carries the error name and code `E2005` with the failing pipeline step in the explanation line, replacing today's one-line `Installation failed: ...` form.

## Known Limitations

- No stack trace and no call-chain listing in v1: the diagnostic block gives only the direct raise location - call-path context is written by hand in the calling functions when needed.
- No non-blocking warning system (every diagnostic pairs with stopping compilation or stopping the program) and no message-catalog localisation: explanation/`hint` lines are always the template technical English.
- `E####` codes are stable only inside the system: outside scripts are encouraged to branch on the error name and the exit code; matching the explanation wording verbatim is not guaranteed across versions.

## Test Checklist

1. Block shape: every diagnostic has line 1 with error name + `E####` code + location (or command/path context when there is no location), the source line with a `^^^^` underline matching the span and staying aligned across tabs, and both the `=` and `= hint:` lines present.
2. Output channels: diagnostics exist only on stderr; program stdout stays intact up to the error and is never interleaved by a diagnostic block; errors caught by `<catch>` print nothing at the system layer.
3. Codes and exit codes: each catalog error name yields its exact `E####` code and group exit code (2 for `E0xxx`, 3 for `E1xxx`, 4 for uncaught `E1013`, 1 for `E2xxx`); the same input always yields the same code.
4. REPL and CLI: one bad block in the REPL prints the diagnostic block plus `exit code: <n>` to stderr and the session continues; a missing argument/unknown command prints the `E2001` block exiting 1; a failed module install prints the `E2003`-`E2006` block for the exact failing step.
5. Edge cases: stderr redirected to a closed pipe/file, or `NO_COLOR` set, leaves the exit code unchanged, leaks no diagnostic to stdout, and plain-text output without a TTY is identical in content to TTY output.