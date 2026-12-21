# Scope - Detail

Detailed companion to `SPECIFICATION.md` Section II.5 (global execution scope axiom), XVII.1 (SECTION A-D layout) and IV.7 (scope resolution). This is the **target design** consolidating every `.ko` scope rule in one place with sharp boundaries: where an earlier file described one part on its own (cross-referenced throughout), this file is the canonical synthesis, including points those files left open, decided explicitly here (**design decisions**). Related files: call frames and field snapshots in `FUNC.md`; cells, auxiliary variables and cell lifetime in `MEMORY-ko.md`; method bodies and bare field names in `CLASS.md`; per-iteration loop bodies in `LOOP.md`; branch blocks in `IFELSE.md`; `<catch>` bodies and the REPL in `CATCH.md`/`CLI.md`.

## Overview

A scope is a region carrying three things: which names are **visible** (along the parent scope chain), **how long things live** (cells declared there are freed when the scope ends), and **whom it shadows** (names declared there hide same-named outer bindings). `.ko` has no scope-declaration syntax of its own: scope boundaries follow from block structure (`[ ]`) and declaration kinds. Every name resolves along the parent chain from the current scope outward to the global scope; visibility only ever points *downward* - an outer scope never sees a dead inner scope variables, and sibling blocks never see each other.

| Scope kind | Created when | Parent scope | Dies when | Boundary notes |
|------------|--------------|--------------|-----------|----------------|
| Global | Start of file/process | None | Program end (REPL: session end) | Holds only SECTION A-C declarations and SECTION D handlers; import bindings live here |
| Main block | The run enters the main `[ ]` block | Global | End of the main block | Variables declared here die with main; there is no second main |
| Function body | Every function call | Closure scope - where the function was declared (usually global) | `<return>`/body end on every path (including via `<catch>`) | Ordinary parameters and locals live in the call scope; each recursive call gets its own |
| Method body | Every `$instance~method(...)` call | As function body, plus the field snapshot | As function body | Bare field names are snapshot bindings in this scope, not the real field cells (see below) |
| Branch block (`if`/`elif`/`else`) | When that branch is chosen to run | The enclosing scope (main/function/loop...) | End of that branch (normal completion, `<return>`, or error) | Each branch has its own scope; sibling branches cannot see each other variables |
| Loop body | At the start of every iteration | The scope enclosing the loop | End of that iteration | Body variables are created/destroyed **every iteration**; the `<for>` loop variable belongs to a loop scope wrapping all iterations |
| `<catch>` body | When a matching handler is selected | The scope the handler was scanned from (see `CATCH.md`) | End of the catch body (including `<return>` from inside the handler) | The `error` binding lives only in this scope |
| Ordinary nested `[ ]` block | On entry to a block nested in main/a function body | The containing scope | End of the nested block | Same block rules as every other `[ ]` block |

## Syntax

Scope has no syntax of its own to write: it follows from where a declaration is placed. Two placement forms decide a new name scope:

- A value declaration (`<type>(...)~<name>`, a `(...)~<name>` literal, the `<input>` form declaring a new variable) placed **inside** an executing block creates its cell in that block scope.
- A declaration **outside** every executing block may only be an import declaration (`@import($Module)~alias`, SECTION A), a function declaration (SECTION B) or a class declaration (SECTION C) - all three register into the global scope; SECTION D `<catch>` clauses are global handlers and declare no variable names.

### Examples

```ko
int(10)~g
[
    int(20)~x
    <printf>^("x={x} g={g}\n")        | x=20 g=10 (main sees the global)
    [
        int(30)~x
        <printf>^("x={x}\n")            | x=30 (the inner x shadows the outer)
    ]
    <printf>^("x={x}\n")                | x=20 again after the nested block
]
```
Reading `x` after the main block is `NameError`; reading `x` inside the nested block reads the inner cell, not the outer one.

## Name Resolution Logic

1. **Inside out:** every bare-name read/write first looks in the current scope, then walks the parent chain up to the global scope. The first binding met on the chain is the target - same-named bindings in outer scopes are **shadowed** for as long as the inner scope lives.
2. **Declaration execution order:** a declaration registers its name when the declaration statement *executes*; nothing is hoisted to the top of its block (except statement order explicitly rearranged by SPEC `{n}` priority within one block). Reading/writing a name before its declaration has executed is `NameError`, exactly like a never-existing name - including calling a function declared further down (see `FUNC.md`).
3. **Writes follow resolution:** `<now>` on a bare name edits exactly the binding resolved in step 1 (including an outer-scope variable when nothing shadows it); reaching a shadowed binding from inside requires restructuring (rename the inner binding) or the `$instance~field`/`$` parameter paths to the origin cell - bare names have no "the outer one" syntax.
4. **`$` paths bypass bare-name shadowing:** `$instance~field` and `$...` parameters bind straight to the origin cell fixed where the path is written, with no re-lookup along the bare-name chain - they are the only routes to a cell shadowed by a same-named binding in the current scope.
5. **Class names and variable names are separate spaces:** a class name only declares/owns the member set and never reads as a value; an instance is reachable only through its holding variable (`$` path or the variable bare name) - see `CLASS.md`.

## Declaration Placement

This is the global-scope axiom (SPEC II.5) applied to every statement position:

| Placement | Allowed | Not allowed |
|-----------|---------|-------------|
| Outside every block (global) | `@import` (SECTION A), function declarations (SECTION B), class declarations (SECTION C), global `<catch>` (SECTION D) | Every other executing statement: ordinary variable declarations, instance creation `~Class~name`, free expressions/statements |
| Function/method body or main | All statements, variable declarations, instance creation - nested function declarations are not allowed (see FUNC.md) | New function/class declarations (SECTIONs B/C only) |
| Loop/branch/catch body | As in a function body, inside that block own scope | Function/class declarations |

- Violating the global row is the compile-time `SyntaxError [E0001]` at parse/static-check time in the target (the current code detects it at run time in the top-level loop - see the sync note under Responsible Functions).
- The sole exception to "creating names at global level" is the SECTION A import binding - a registration declaration, not an executing object creation.

## Shadowing and Redeclaration

- **Cross-scope shadowing is legal and routine:** a parameter shadows a same-named global inside the body, a branch-body variable shadows the enclosing main variable, bare field snapshots inside a method shadow same-named visible outer variables. When the inner scope ends, the outer binding reappears intact (even if the inner scope `<now>`-wrote its own binding - writes to the inner binding never touch the outer one).
- **Design decision:** redeclaring the **same name in the same scope** while it still lives (not yet `<memory>dete`-destroyed) is the compile error `SyntaxError [E0001]` (duplicate declaration) - use `<now>` to replace the value, or `dete` the old name first and declare afresh (a new cell/handle then, as settled in `MEMORY-ko.md`). The current VM silently replaces content on a same-scope duplicate declaration - a point to fix per this decision when implementing the target.
- A `dete`-destroyed variable is removed from its scope immediately: redeclaring the same name in the same scope afterwards is legal (a fresh cell), while reading/writing before that redeclaration is `NameError` (see `MEMORY-ko.md`, Freeing).

## Lifetime and Scope Boundaries

- **Leaving a scope frees recursively:** when a block ends - by running to completion, by `<return>`, or by an error leaving the block - every cell declared in that scope frees its content recursively and is then destroyed; its handles cease to be valid forever. This is one of exactly the four freeing points of `MEMORY-ko.md`, applied uniformly to every scope kind in the Overview table.
- **Crossing a scope boundary by value creates auxiliary variables:** ordinary parameters, return values, index reads, bare field snapshots - every value route from one scope into another clones into a fresh cell in the destination scope (a different address from the origin cell), except list slicing, which is a backing-sharing view per `LIST.md`. The only routes keeping the origin cell are in-place `<now>` in the owning scope, `$...` parameters and `$instance~field` paths (full table in `MEMORY-ko.md`, Auxiliary Variables Across Scope Boundaries).
- **A `$` parameter binding lives only for the call** and does not own the origin cell: when the call ends the binding dies, and the origin cell follows its owning scope lifetime. If the origin cell is destroyed mid-call (destroyed in its owning scope), further access through the `$` parameter is `NameError` (variable path) or the corresponding path error.
- **Handlers and scope:** an error leaving a scope still frees that scope cells along the propagation path before the enclosing handler runs - a handler never observes locals of a dead frame, only its own enclosing scope (details in `CATCH.md`).

## REPL and Session Scope

- **Design decision (settled in `CLI.md`):** the whole REPL session uses **one shared declaration environment** - variables/functions/classes declared in one block are visible in later blocks. Unlike a one-shot file run, top-level declarations of a REPL block enter this session environment instead of dying at block end like variables in a file main block.
- A nested `[ ]` block inside a REPL block is an ordinary block scope: its variables die at nested-block end, exactly as in files.
- Handlers do **not** share the environment: one block internal catch scans only while that block runs, and a SECTION D catch declared in block 1 does not protect later blocks - only catches inside function/method bodies live on, as part of the function definition held in the shared environment (see `CATCH.md`/`CLI.md`).

## Responsible Functions in src

- `src/value.zig`: the `Scope` type with its parent chain (`Scope.init` around 478 links the parent scope, `getVariable` walks the chain, `Scope.deinit` around 488) and `Function.closure_scope` recording the defining scope -> target: `src/core/value.zig`, `src/semantic/symbol_table.zig`.
- `src/vm.zig`: the two process scopes (`global_scope`/`current_scope`), the top-level loop rejecting non-declaration statements outside main with `SyntaxError` (around 206-216), and in-block statement ordering by priority at block execution; the REPL loop currently runs each block through a separate `executeCode` - the shared session environment is target work -> target: `src/semantic/resolver.zig` (registration/resolution and placement checks), `src/cli.zig` (REPL session environment).
- `src/vm_value_ops.zig`: `evaluateIdentifier` (100, name lookup along the scope chain), `callUserFunction` (543) and `callUserFunctionValues` (617) creating the call child scope with the closure scope as parent, loading field snapshots for methods, saving/restoring caller state and destroying the call scope on exit -> target: `src/backend/codegen.zig` (emitting cell creation/destruction at declaration and scope exit).
- **Known sync notes:** placement and same-scope-duplicate checks of the target belong to the semantic layer (`resolver.zig`/`type_checker.zig`) which does not exist in current `src/` yet - the VM instead replaces content silently on same-scope duplicate declarations and blocks top-level executing statements only at run time, as noted in the sections above.

## Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| `SyntaxError [E0001]` | An executing statement/variable declaration/instance creation placed outside main at global level; a function/class declaration inside main/a function body; redeclaring a still-living name in the same scope | Target compile time (partly detected at run time today), no code runs |
| `NameError` | Reading/writing an undeclared name, one whose declaration has not executed yet, one destroyed by `dete`, one dead with its scope (branch/body/nested-block variable), or a bare field name outside that instance method body | Runtime, catchable with `<catch>` |
| `MemberError` | Accessing through a `$` parameter/path an instance destroyed in its owning scope mid-call | Runtime |
| Corresponding path errors | A `$` parameter bound to an origin cell destroyed mid-call at an index/key link (`IndexError`/`KeyError`) | Runtime |

## Worked Example

```ko
int(10)~g
counter(int~g) [
    <printf>^("param g={g}\n")
    [
        int(30)~x
        <printf>^("in={x}\n")
    ]
    <return>(g)
]

[
    int(~counter(99))~r
    int(20)~x
    <printf>^("r={r} x={x} g={g}\n")
]
```

Expected output: `param g=99` prints first (the parameter shadows the global `g` inside the body; there is no `x` in the function body to print), then `in=30`, then `r=99 x=20 g=10` - the returned value is the shadowing parameter, main `x` is independent of the dead nested-block `x`, and no `<now>` inside the function body touched the global `g` because every bare `g` in the body resolves to the parameter. Reading `x` in main after the nested block still yields main 20 rather than `NameError`, because main `x` is declared right there in the same main scope.

## Known Limitations

- No explicit bare-name syntax for "the shadowed outer variable" (there is no `super::x`): reach a shadowed binding by renaming the inner binding, or through a `$` parameter / `$instance~field` path to the origin cell.
- No capture of caller *call* locals closure-style - a function sees only its defining scope (static closure scope) plus its own call bindings; caller data enters a function only through explicit parameters.
- A class `@private` region is a declaration grouping, not an access scope: it creates no visibility boundary beyond the bare-field/snapshot rules settled in `CLASS.md`.

## Test Checklist

1. Resolution and shadowing: a bare name resolves to the nearest binding on the parent chain; after the inner scope ends the outer binding reappears intact even when the inner scope `<now>`-wrote its own binding; `$instance~field` and `$` parameters reach the origin cell despite same-name shadowing.
2. Placement: a variable declaration/instance creation outside main, a function/class declaration inside main/a function body, and a same-scope redeclaration of a living name are all `E0001`; imports/functions/classes in SECTIONs A-C and SECTION D catches in their proper places stay legal.
3. Lifetime: a branch variable is invisible in sibling branches and after the chain; loop-body variables are created/destroyed per iteration without leaks; nested-block variables die at block end; a call scope frees on `<return>` from the deepest branch/loop and on errors escaping through `<catch>`.
4. Scope boundaries: ordinary parameters and return values are auxiliary variables at different addresses; `$` parameters and in-place `<now>` keep addresses; an origin cell destroyed mid-call makes later `$` parameter access raise exactly the table error above.
5. REPL: declarations from earlier blocks are visible in later blocks within the session environment; an earlier block handler does not protect later blocks, while catches inside an earlier-declared function body still work when called from later blocks.