# Error Handling (`<catch>`) - Detail

Detailed companion to `SPECIFICATION.md` Section IX (Error and Exception Handling Mechanism). This is the **target design** for the `.ko` error-catching mechanism: every rule below is the design standard for implementing and testing against, including points `SPECIFICATION.md` Section IX leaves open, which are decided explicitly here (**design decisions**); whatever current `src/` does not yet fully implement is stated openly in Responsible Functions. Related files: calls and `<return>` inside handlers in `FUNC.md`; failing-statement atomicity in `NOW.md` and `PRINT.md`; catch-body scope in `MEMORY-ko.md`; the per-type error tables in `TYPE.md`.

## Overview

A `.ko` runtime error is a **named value** (for example `TypeError`, `IndexError`, `DivideByZeroError`) raised at the running statement and propagated outward by scope until a `<catch>` with a matching name is found, in the landing-pad style of the target native code. `<catch>` is not a wrapping `try` block: it is a handler-declaring statement placed inside a function/main body or in the global SECTION D, scanned only once an error exists. The failing statement stops at the raise point (its remaining part never runs), but statements already completed before it are not rolled back.

## Syntax

- Canonical form: `<catch>(`<ErrorName>`) [ <handling statements> ]` - the error name sits in backticks after `<catch>(...)`, and the body is a `[ ]` statement block like a function/main body.
- Four valid placements: inside a function body (even after a `<return>` - still collected into the function catch list at registration), **inside a class method body** (a method is a function per `FUNC.md`/`CLASS.md`: a catch placed there is collected into the method-call catch list at registration and scanned first when an error leaves the method body, exactly like a catch in a function body), inside the main block (internal catch), and in global SECTION D after SECTIONs A-C (global catch protecting every block written before it). It is a statement, not an expression, and it has no return value.
- A block may hold several `<catch>` clauses for different error kinds; each clause handles exactly one error name.
- **Design decision:** the name inside `<catch>(`...`)` need not be a previously known name - a clause carrying a never-raised name simply never matches and is not a compile error in v1 (room for native-module errors later). A malformed catch (missing name, missing parentheses, missing `[ ]` body) is a compile-time syntax error (see the error table).

### Examples

```ko
safe_divide(int~a, int~b) [
    int(a / b)~r
    <return>(r)

    <catch>(`DivideByZeroError`) [
        <printf>^("division by zero\n")
        <return>(0)
    ]
]
int(~safe_divide(10, 0))~v              | v = 0 (the handler runs, the program does not exit)
```

## Execution Logic

1. **Error raised:** a runtime operation/statement fails (division by zero, out-of-range index, missing key, wrong-typed write...) and that statement stops right at the failure point with one determined `.ko` error name; earlier statements in the same block keep the effects already applied. The error name is the `.ko` name (for example `DivideByZeroError`), not the internal Zig error name - the runtime maps between the two when catching (see Responsible Functions).
2. **The current function catch list is scanned first:** if the error leaves the function/method body, that function/method own `<catch>` list is scanned in **written top-to-bottom order**; the first clause whose name matches the error wins, later clauses are not considered. No clause in the function matches, and the error propagates to the call point.
3. **Propagation to enclosing scopes:** the error continues to the main block containing the call site, then to the global SECTION D catches - also in written order, first match wins (SPEC IX.2.A/B/C). Scanning only ever moves outward; it never returns to blocks already left.
4. **Handler runs:** the error flag is cleared, the intrinsic `error` variable is bound into the catch body scope (below), and the catch body runs as an ordinary statement block. A new error raised inside the catch body is **not** caught again by that same catch list - it propagates to the next enclosing scope (**design decision**, preventing a handler from catching itself in a loop).
5. **Resuming after the handler:** in main, execution continues at the statement right after the matched `<catch>` (statements between the raise point and the catch are skipped, never re-run). In a function, the handler ends the call: the return value is the `<return>` placed in the catch body if any, otherwise the call `null`.
6. **Nobody catches:** an error reaching the end of the program stops it with an uncaught runtime error and CLI exit code 3 (see `CLI.md`); the diagnostic line prints as `<ErrorName>: <detail>`.

- **Catchable error names in the target design:** `TypeError`, `NameError`, `IndexError`, `KeyError`, `MemberError`, `CallError`, `ArgumentError`, `DivideByZeroError`, `OverflowError`, `RangeError`, `MemoryError`, `LoopError`, `InputError` (end of input while reading with `<input>`), `OutOfMemory`, `ImportError` (native module load failure), `IOError` (a run-time system IO operation failing, for example a runtime/module file open/read/write failure - distinct from `InputError`, which is only stdin end-of-input), `ParseError` (a runtime/module operation returning `KO_PARSE_ERROR` when parsing an input at run time; a syntax error in the `.ko` source itself remains a compile-time `SyntaxError` per `STDERR.md` and never raises this name), and `RuntimeError` as the fallback name when the lower layer cannot map to anything more specific. All 18 catchable names, matching the `KoStatus` enum in `ABI.md` one-to-one (`KO_TYPE_ERROR`=1, `KO_INDEX_ERROR`=2, `KO_KEY_ERROR`=3, `KO_NAME_ERROR`=4, `KO_MEMBER_ERROR`=5, `KO_CALL_ERROR`=6, `KO_ARGUMENT_ERROR`=7, `KO_OVERFLOW_ERROR`=8, `KO_DIVIDE_BY_ZERO`=9, `KO_END_OF_INPUT`=10 carrying the `.ko` name `InputError`, `KO_PARSE_ERROR`=11, `KO_MEMORY_ERROR`=12, `KO_LOOP_ERROR`=13, `KO_RANGE_ERROR`=14, `KO_IO_ERROR`=15, `KO_OUT_OF_MEMORY`=16, `KO_IMPORT_ERROR`=17, `KO_RUNTIME_ERROR`=18), plus `KO_STACK_OVERFLOW`=19 as a process-level name that is **not catchable** (below), so landing pads match by name with no remapping. `RangeError`/`MemoryError`/`LoopError` are names defined by detail files (see `TYPE.md`, `MEMORY-ko.md`, `LOOP.md`).
- **Design decision:** matching is by **exact name**, with no parent/child hierarchy and no catch-all: `TypeError` does not match `<catch>(`SystemException`)` or vice versa; catching everything requires listing one clause per kind. Not catchable with `<catch>` in v1: compile-time syntax errors (lex/parse before running), stack overflow from unbounded recursion and core-runtime out-of-memory (process-level failures: the runtime writes the `StackOverflow`/`OutOfMemory` diagnostic block straight to stderr and the process exits with code 5 - see `ABI.md`, Error Handling, and the exit-code table in `CLI.md`), and `NullUnassigned` raised at program end for a variable that was never assigned out of `null` (see `TYPE.md`, null/none).
- **Design decision:** user code has no `throw`/custom-raise syntax and no wrapping `try` block in v1 - errors arise only from the defined runtime operations; recovery is written by hand in the handler (default values, fallback `<return>`, logging then continuing).
- **REPL (design decision):** each REPL block is its own compilation unit even though all blocks share one declaration environment for the session (see `CLI.md`, REPL) - block 1 internal and SECTION D catches scan only while block 1 runs and do not protect block 2 onwards; only catches **inside a function/method body** live on, because they are part of the function definition kept in the shared environment.

## The Intrinsic `error` Variable

- Inside a catch body, the name `error` is pre-bound to the error object of the raise just handled, with dict-style fields: `error<"type">` is the `.ko` error name (string), `error<"code">` is the error detail code (string), and `error<"line">` is the source line at the raise point (`int`) - SPEC IX.3.
- Printing the error object directly yields `<Error <type>: <code>>` (see `PRINT.md`).
- **ABI-level representation (design decision):** the `error` binding holds exactly one `KO_ERROR` value (the runtime-owned `{type, code, line}` header, `ABI.md`); the three reads `error<"type">`/`error<"code">`/`error<"line">` compile to `ko_rt_index_load` with the matching string key directly on that `KO_ERROR` value (cloned out as `KO_STRING` for `type`/`code`, `KO_INT` for `line`) - the runtime does **not** build an extra view `KO_DICT` for the binding. Another string key is `KeyError`, a non-string index is `TypeError`, exactly as with ordinary dict access; the landing pad builds this value with one `ko_rt_error_info` call right after the handler matches (`ABI.md`, Error Handling).
- **Design decision:** `error` is an ordinary binding in the catch body scope (readable, clonable, passable; `<now>`/`dete` on it affect only that binding, never the dispatch state). Outside a catch body, `error` is just an undeclared name like any other, so reading it raises `NameError`; the binding dies with the scope when the catch body ends, including when the handler `<return>`s out of the function.

## Ownership and Catch Body Scope

- A catch body is its own scope like a function/main body: every variable declared inside it is freed when the body ends (see `MEMORY-ko.md`, Leaving scope), and the handler sees enclosing-scope variables through the scope chain exactly like an ordinary function body.
- A handler does not re-own cells touched by the failing statement: the failing statement stopped at the raise point under per-statement atomicity (a `<now>` target stays unchanged on a wrong-typed write - `NOW.md`; a whole `<printf>` prints nothing partial - `PRINT.md`), and temporaries born inside the failing statement are freed exactly once as the error propagates.
- Writing through `<now>` from inside a catch body to an enclosing-scope variable still writes straight into the origin cell as usual - catch creates no auxiliary destination variable; a `$...` parameter bound to a caller cell stays bound throughout that call handler.

## Responsible Functions in src

- `src/lexer.zig`: the `catch` keyword (`catch_kw`, line 61 and keyword table 122). `src/parser.zig`: `parseCatchStmt` (710, reads `(` error-name `)` then the body block), `parseErrorType` (the backtick error name), `makeCatchStmt` (1324); while parsing a function body, its `<catch>` clauses are collected separately into the function `catch_stmts` (533-553), including clauses written after a `<return>` -> target: `src/frontend/parser.zig`, `src/frontend/ast.zig`.
- `src/ast.zig`: `CatchStmt` (201, with `error_type` and `body`), `Function.catch_stmts` (95). `src/value.zig`: the `.error_obj` variant (18) and the `ErrorObj` type (fields `type`/`code`/`line`), printed as `<Error {type}: {code}>` (109), deep-cloned on copy (407) -> target: `src/core/value.zig`.
- `src/vm.zig`: `dispatchCatchBlocks` (251, scans the main/global catches written after the raise point, in order), the `.catch_stmt` branch of `executeStatement` (622, name-match then clear the error flag and run the body), `raiseError` (804, sets `has_error`/`error_type` and prints the `<ErrorName>: <detail>` line). `src/vm_value_ops.zig`: the function catch scan in `callUserFunction` (543, scan loop around 591) and `callUserFunctionValues` (617, around 665), written order, first match wins (method frames run through `callUserFunctionValues` with the analogous scan, so a catch in a method body is scanned exactly like a catch in a function body); `zigErrorToKoType` (1246) maps Zig errors to `.ko` names (`DivideByZero`->`DivideByZeroError`, `OverflowError`->`OverflowError`, `TypeError`->`TypeError`, `UndefinedVariable`->`NameError`, `EndOfInput`->`InputError`, everything else->`RuntimeError`) -> target: `src/backend/codegen.zig` (handler tables/landing blocks), `src/runtime/dispatch.zig` (native catch helper).
- **Known sync notes:** current `src/` still runs a VM/walker, so catch scanning goes through the functions above instead of native handler tables; the name-mapping table in `zigErrorToKoType` covers only 5 names so far (the rest fall back to `RuntimeError`), and the current catch branches do not yet bind the `error` variable into the catch body scope - both are implementation work for the target per this file, not differences in target semantics.

## Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| A caught named error | A runtime operation raises an error with a scope-matching catch (for example `int(a / 0)` with a surrounding `<catch>(`DivideByZeroError`)`) | Runtime, handled by the handler |
| Uncaught `RuntimeError` | A runtime error no catch matches; the program stops with CLI exit code 3 | Runtime, no longer catchable at this layer |
| Error propagated from a handler | The catch body itself raises a new error while recovering | Runtime, propagates to the next enclosing scope |
| `NameError` | Reading `error` outside a catch body, or reading an invalid path on the error object | Runtime |
| Syntax error (compile-time `SyntaxError`) | A `<catch>` missing its error name, its `[ ]` body, or its parentheses | Compile time, not catchable with `<catch>` |
| Process-level `StackOverflow` / `OutOfMemory` | Unbounded/over-deep recursion hitting the runtime stack guard; core-runtime out-of-memory leaving no landing pad runnable | Process level: the runtime writes the diagnostic block (`E1021`/`E1014`) to stderr and the process exits with code 5, not catchable with `<catch>` |

## Worked Example

```ko
[
    safe_divide(int~a, int~b) [
        int(a / b)~r
        <return>(r)
        <catch>(`DivideByZeroError`) [
            <printf>^("safe: {error<"type">} at line {error<"line">}\n")
            <return>(0)
        ]
    ]

    int(~safe_divide(10, 2))~ok
    int(~safe_divide(10, 0))~fallback
    <printf>^("ok={ok} fallback={fallback}\n")

    (1, 2, 3)~a
    int(a<9>)~x
    <catch>(`IndexError`) [
        <printf>^("out of range: {error<"type">} len={error<"code">}\n")
    ]
    <printf>^("continuing after catch\n")

    <catch>(`TypeError`) [
        <printf>^("the TypeError handler never runs, there is no error\n")
    ]
]
```

Expected output: the line `ok=5 fallback=0` (10/2 takes the normal path, 10/0 is caught by the function own catch and the handler `<return>(0)` wins); the `safe: DivideByZeroError at line ...` line prints before the summary line because the handler prints while recovering; reading `a<9>` raises `IndexError`, caught by the main internal catch, printing the `out of range: IndexError ...` line and then `continuing after catch`; the trailing `TypeError` catch never runs because no error remains.

## Known Limitations

- No user-raised custom errors, no catch-all or error-name hierarchy, and no `finally` block running on every path (normal path, caught path, propagated path): cleanup on all three paths means repeating the cleanup in the handler and on the main path by hand.
- A handler never re-runs the failing statement and there is no retry mechanism: recovery writes its own fallback value inside the catch body.
- Catch names are not validated at compile time in v1, so a mistyped name only shows up as an error that is never caught, at run time.

## Test Checklist

1. Matching and order: with two same-name catches in one block the earlier-written wins; a function catch beats a global main catch for the same error; an error matching no function catch propagates exactly to the call point.
2. Resumption: after an internal main catch, the statement right after the catch runs and statements between the raise point and the catch are skipped; `<return>` inside a function catch decides the return value, and a missing `<return>` yields the call `null`.
3. The `error` variable: the `type`/`code`/`line` fields match the raised error; reading `error` outside a catch body is `NameError`; printing it directly gives the `<Error ...>` form.
4. Errors inside handlers: a catch body raising a new error propagates that error to the enclosing scope and is not re-caught by the same catch; the failing statement keeps `NOW.md`/`PRINT.md` atomicity.
5. Not catchable: a malformed `<catch>` stops at compile time; a name matching nothing exits the program with code 3; unbounded recursion is not stopped by `<catch>`.