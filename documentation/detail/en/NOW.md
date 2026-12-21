# Instant Assignment (`<now>`) - Detail

Detailed companion to `SPECIFICATION.md` Section IV.6 (instant state change `<now>`) and III.3 (null/none). This is the **target design** for `<now>` (not yet fully implemented): every rule below is the design standard for implementing and testing against, including points SPEC leaves open, which are decided explicitly in this file (**design decisions**). Related files: the type system in `TYPE.md`; memory cells/addresses and auxiliary variables in `MEMORY-ko.md`; scopes/parameters in `FUNC.md`.

## Overview

`<now>` is **in-place assignment**: it writes the new value straight into the memory cell (address) of an **already existing** variable, replacing the old content inside that very cell. It declares no new variable, creates no auxiliary variable for the target, and does not change the target variable's address.

| Aspect | Rule |
|--------|------|
| Syntax | `<now>(<expression>)><target>` - a standalone statement with no return value |
| Target | An existing lvalue path (variable, element, field via `$`, `$...` parameter) - see Valid Assignment Targets |
| Target cell | Keeps the same cell and handle; only the content inside is replaced (the old content is freed exactly once) |
| Target precondition | Undeclared or already destroyed by `<memory>dete` -> `NameError`; `<now>` never creates a replacement variable |
| Converting to `none` | **Not** through `<now>` - use `<enone>^(<name>)` (see `<now>` with `null` and `none`) |

### Minimal Example

```ko
int(100)~hp
<now>(hp - 10)>hp        | hp = 90, same cell as the old hp
int(<memory>^hp)~addr    | addr is the handle of hp's cell (unchanged across <now> assignments)
```

## Syntax

- Canonical form: `<now>(` then any expression, close `)`, then the character `>` then the **assignment target** written directly, without parentheses: `<now>(hp - damage)>hp`.
- The target is an lvalue path: a bare variable name, an index path (`matrix<1<0>>`, `dic{'k'}`, `records<0>{'id'}`), a member path (`$obj~hp`), or a parameter name. Exactly one target per `<now>` - there is no chained target `<now>(v)>x>y`.
- A `$` before a plain variable name at the target is **optional** (`<now>(v)>$x` is equivalent to `<now>(v)>x`); before an instance (`$m1~hp`) and in module calls `$` is mandatory under the rules in MEMORY-ko.md, Reference `$` section.
- `<now>` is a **statement only**: it cannot be used as an expression (not inside a declaration, an operation or an interpolation), and there is no `~now(...)` call form. A missing `>`, a missing target, or a non-lvalue target is a syntax/target-check error (error table in Part 2).

### Examples

```ko
int(100)~hp
<now>(90)>hp
string("Dragon")~name
<now>(name + " Jr.")>name
((1, 2), (3, 4))~matrix
<now>(99)>matrix<1<0>>        | matrix=((1, 2), (99, 4))
(1{'a'})~dic
<now>('b')>dic{2}             | adds key 2 (see Assignment Targets)
<now>('z')>dic{1}             | overwrites an existing key
```

## Execution Logic

One `<now>` statement runs in exactly this order - the order decides which error fires first and the variable's state when an error occurs:

1. **Resolve the target:** determine the target cell through the scope chain and path. A root name that is undeclared or already `dete`'d -> `NameError` immediately, and the right-hand expression **does not run**. An intermediate link currently `null` -> `TypeError`; an out-of-range index -> `IndexError`; a missing intermediate key -> `KeyError`. A target currently holding `none` -> `TypeError` immediately (immutable, see null/none section).
2. **Evaluate the new value:** run the parenthesized expression in the current scope. The target keeps its old content throughout this step - reading the target itself in the expression sees the old value (`<now>(hp - 10)>hp` subtracts from the old hp). Errors at this step (e.g. `DivideByZero`, `TypeError` inside an operation) propagate as ordinary errors and **the target is not touched**.
3. **Check type compatibility:** the new value must be compatible with the target cell's established type (**design decision** - see Target Cell Types below). Incompatible -> `TypeError`, old content kept intact.
4. **Replace the content in the cell:** free the cell's old content exactly once (recursively for containers/instances), then install the new content into **that same cell**. The target's handle/address does not change. Failure to allocate the new content (`OutOfMemory`) happens while preparing it, before the old content is freed, so the target keeps its old content on that error too.
5. The statement ends with no return value. Temporary cells created while evaluating the expression (clones, operation/call results) are freed after the content has been installed into the target cell.

From this order follow the usual consequences: self-assignment `<now>(x)>x` is a no-op in content; overwriting with an expression that reads the target itself always computes from the old value; and an erroneous `<now>` never leaves the target half-updated.

## Writing Straight Through the Address: Declaration vs `<now>` vs `&=`

The three ways to put a value into a variable name relate differently to the memory cell - this is the easiest point to confuse about `<now>`:

| Method | Must the target name already exist? | The variable's cell afterwards | Address (handle) |
|--------|--------------------------------------|--------------------------------|------------------|
| Declaration `int(<expr>)~x` | No - creates a new variable | A new cell | New |
| `<now>(<expr>)>x` (`$` optional) | Yes - missing/destroyed is `NameError` | `x`'s old cell, content replaced | **Unchanged** |
| `<expr>&=x` (rebinding assignment) | Not mandatory - binds the name to the result cell | The result cell of `<expr>` replaces the old cell | **Changes** to the result cell |
| `<now>(...)>$obj~field` / via a `$` parameter | The original field/origin cell must exist | The origin-scope cell | Unchanged |

- `<now>` **does not create an additional new variable** and creates no auxiliary variable for the target: auxiliary variables appear only when a value crosses a scope boundary by value (ordinary parameters, call results as temporaries...) - details in MEMORY-ko.md, Auxiliary Variables Across Scope Boundaries. When such a temporary value is installed into the target by `<now>`, the target keeps its own cell and the temporary cell is freed.
- To **replace the variable itself** (address changes), use `&=` or redeclare after `dete`, not `<now>`: `<now>` only replaces content inside an existing cell. See the `set99`/`set99_ref` comparison in MEMORY-ko.md.

## Target Cell Types

**Design decision:** every cell has an established type under the following rules, and `<now>` accepts only values of **exactly that type** (no implicit coercion `int`<->`freal`, `byte`<->`int`, ...):

- A variable declared with a typed placeholder value (`int(0)~age`, `string("")~name`): that type is fixed for every later `<now>`.
- A value-less `null` variable (`()~var`): the first `<now>` that escapes `null` **establishes the cell's type** from the assigned value; later assignments must match it.
- An existing element/dict value from a literal: the type comes from that cell's current value; a new dict entry created by `<now>` (see below) establishes its type from the first write.
- A `$` parameter: no declared type of its own - the type of the bound origin cell from the call site governs (the bound variable/element/field's established type).
- A cell currently holding `none`: accepts no `<now>` value at all (`TypeError`).

## Valid Assignment Targets

### Plain Variables and Outer-Scope Variables

- A bare name resolves through the scope chain to the nearest visible binding - including a global variable from inside a function body, unless shadowed by a same-named local/parameter. Having `$` or not before the name does not change this resolution.
- Writing an outer-scope variable from inside a function still writes straight into that variable's cell (durable after the function returns), unless the name is shadowed by a parameter/local - then the target is the shadowing binding's cell and the outer variable is unchanged. To write a shadowed variable from the inner scope, name the inner binding differently or use the `$instance~field` path for instances (below).

### Function Parameters

- **Ordinary parameter** `<type>~<name>`: `<now>` on it edits only this call's auxiliary parameter cell; the call-site variable is unchanged (see FUNC.md).
- **Reference parameter** `$<name>`: `<now>` on it (written `$a` or `a` both work) writes straight into the origin cell at the call site; see MEMORY-ko.md, Reference Parameters.

### List/Tuple Elements and Dict Entries

- An index path must point at an existing element: `<now>(99)>matrix<1<0>>` writes into that element cell, other elements unchanged; an out-of-range index is `IndexError` (assignment does not extend the sequence by index).
- Through a slice: the target `sub<i>` (sub is a view) writes into the origin element cell at the mapped backing position `start + i*step` - editing a slice edits the origin sequence, with the type check taken from that origin element cell (see `LIST.md`).
- Dict: writing an **existing** key replaces the content of that key's value cell. **Design decision:** writing a **not-yet-existing** key (`<now>('b')>dic{2}` when `dic` has no `2` yet) creates the new entry with a fresh value cell - a missing intermediate key in a longer path (`records<0>{'id'}` when element 0 is not a dict containing `id`) is still `KeyError`; only the final dict step may create an entry.
- The key's type must match the dict's declared key type (SPEC III.4): writing with a wrong-typed key is `TypeError`, it does not silently add a differently-typed key.

### Instance Fields via `$`

- `<now>(<value>)>$obj~field`: `$` is mandatory at the head of the path; the write goes straight into the instance's real field cell from any scope with `@private` access rights (MEMORY-ko.md, Reference `$` section), and the field cell's handle does not change.
- A nonexistent field (or a destroyed instance) is `MemberError` - `<now>` does not create new fields on an instance.
- Distinguish the bare field name inside its own method body: that is the call-scope snapshot binding (FUNC.md), and `<now>` on the bare name edits that snapshot; writing the real field from inside the method uses the explicit `$instance~field` path.

## `<now>` with `null` and `none`

`<now>` is one of the two routes out of the `null` state - but **not** the route to `none`:

| Before | Operation | After | Notes |
|--------|-----------|-------|-------|
| Existing `null` variable | `<now>(<value>)>var` | The typed value of `<value>` | The first assignment establishes the cell's type |
| Existing `null` variable | `<now>(none)>var` | **`TypeError`, variable stays `null`** | The wrong route - even when the variable is currently `null`, `<now>` cannot convert it to `none` |
| Variable already holding a value | `<now>(none)>var` | **`TypeError`, variable keeps its old value** | No exception by prior state |
| `null` variable or variable with a value | `<enone>^(var)` | `none` | The only conversion route to `none` |
| Variable currently `none` | `<now>(<anything>)>var` | **`TypeError`** | `none` is immutable; even `<now>(none)>var` errors like every other value |

**Note:** `<now>(none)>var` is not a syntax error - it parses as an ordinary assignment - but it is wrong logic for every target: the target never becomes `none` through `<now>`, and the raised error does not touch the old content (per the error-leaves-target-unchanged principle in Execution Logic). To convert a variable (currently `null` or holding a value) to `none`, use `<enone>^(var)` alone.

### Example

```ko
[
    ()~opt
    <now>(none)>opt

    <catch>(`TypeError`) [
        <printf>^("now->none is the wrong route, opt still null\n")
        <now>(7)>opt
    ]
    <printf>^("opt={opt}\n")     | opt=7
    <enone>^(opt)
    <printf>^("opt={opt}\n")     | opt=none
]
```

## `<now>` with Call Results

- Writing a call's result into an existing variable with `<now>` is **correct usage when the goal is updating that same variable in place**: `<now>(~calculate_power(20))>total` in the sample program recomputes `total` inside `total`'s own cell. The call result is a temporary value (auxiliary variable) during evaluation; after installation into the target cell, the temporary cell is freed.
- If the goal is to **replace the variable** (the address changes to the result cell), use `&=` instead of `<now>`; if the goal is editing the call-site variable from inside the callee, use `$` parameters - both contrasts are worked through with examples in MEMORY-ko.md, Auxiliary Variables Across Scope Boundaries. Choosing the wrong one is not a syntax error but wrong logic for the goal; the only observable difference is the address and visibility of the change at the call scope.

## Worked Example

```ko
train($target) [
    <now>($target~hp - 15)>$target~hp
]

Monster !class [
    @private [
        int(100)~hp
    ]
]

[
    ~Monster~m1       | instance creation inside main - outside main only import/function/class declarations, no ordinary variable/object creation
    int(100)~hp
    int(<memory>^hp)~addr_before
    <now>(hp - 10)>hp
    int(<memory>^hp)~addr_after
    <if>(addr_before == addr_after) [
        <printf>^("<now> keeps the cell address\n")
    ]

    ~train($m1)
    int($m1~hp)~m_hp
    <printf>^("hp={hp} m1_hp={m_hp}\n")       | hp=90 m1_hp=85

    (1{'a'})~dic
    <now>('b')>dic{2}                            | adds key 2
    <now>('z')>dic{1}                            | overwrites key 1 in place
    <printf>^("dic={dic}\n")                  | dic={1: "z", 2: "b"}

    int(0)~age
    <now>("abc")>age
    <catch>(`TypeError`) [
        <printf>^("age stays {age} after the wrong-typed write\n")
    ]
]
```

Expected output in order: `<now> keeps the cell address`, then `hp=90 m1_hp=85`, then `dic={1: "z", 2: "b"}`, then `age stays 0 after the wrong-typed write` (the `<now>` writing a string into an `int` cell raises `TypeError` and does not touch `age`, caught by the `<catch>` right in main).

## Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| Syntax error | Missing `>` or target; non-lvalue target (literal, expression, call result); `<now>` used inside an expression; multiple targets | Compile time (no code runs) |
| `NameError` | Target (or path root) undeclared, or already destroyed by `<memory>dete` | Runtime, before the new value is evaluated |
| `MemberError` | Target field does not exist on the instance, or the instance is destroyed | Runtime |
| `IndexError` | Target element index out of range | Runtime |
| `KeyError` | Missing intermediate key of the path (a missing final dict key creates a new entry instead of erroring) | Runtime |
| `TypeError` | Target currently holds `none`; new value incompatible with the cell's established type; `<now>(none)>target` in every target state; an intermediate link currently `null`; type errors propagated from the value expression | Runtime |
| `OutOfMemory` | Failure to allocate the new content while preparing installation | Runtime (target keeps its old content) |

## Responsible Functions/Files (Target Design)

| Target file | Responsibility | Designed entry points |
|-------------|----------------|-----------------------|
| `src/frontend/parser.zig` | Parses `<now>(<expr>)><target>`: the value expression and the target expression | `parseNowStmt`, `makeNowStmt` |
| `src/semantic/resolver.zig` | Validates that the target is a valid, existing lvalue (undeclared/destroyed -> target error) | `validateNowTarget` |
| `src/semantic/type_checker.zig` | Checks assignment compatibility with the target cell's established type; blocks writes to `none` and blocks `<now>(none)>...` | `checkNowAssignment` |
| `src/backend/codegen.zig` | Emits write-through code: resolves the target cell, evaluates the new value, replaces the content in the cell (freeing the old content only after the new one is ready) | `emitNow` |
| `src/core/value.zig` | Frees the old content and installs the new content in one cell; clones the temporary value when needed | `Value.replaceContent`-style helper on the `deinit`/`clone` base |
| `src/runtime/builtins.zig` | `<enone>^(<name>)` - the sole conversion route to `none`, `<now>`'s counterpart in the null/none section | `builtinEnone` |

Current-state note (not the target standard): the current route has the frame - `parseNowStmt` (`src/parser.zig:807`) parses `<now>(expr)>target` with the target read as an expression via `makeNowStmt` (`src/parser.zig:1334`), and `evaluateNow` (`src/vm_value_ops.zig:1140`) evaluates the expression then `assignValue`s it into the target. Gaps to the target design: the current parser does not yet restrict targets to lvalue form, and `evaluateNow` has no dedicated branch blocking `<now>(none)>...` nor checking target types per Target Cell Types - both must be added at the semantic/codegen layer per the table above.

## `<now>` Test Checklist

1. In-place writing: the address (`<memory>^`) before/after `<now>` is equal for plain variables, elements, fields via `$` and `$` parameters; the old content is freed exactly once (checked with debug-build allocation counters).
2. Order and error safety: a nonexistent/destroyed target raises `NameError` without running the value expression (checked via the expression's print side effect); expression errors (`DivideByZero`...) leave the target untouched; self-assignment `<now>(x)>x` is a no-op.
3. Types: writing a wrong type into an established-type cell is `TypeError` and keeps the old content; the first `<now>` escaping `null` establishes the type and later writes are bound by it; writing to `none` is always `TypeError`.
4. `null`/`none`: `<now>(none)>var` raises `TypeError` without changing the target's state whether it was `null` or held a value; `<enone>^(var)` converts to `none` from both prior states.
5. Target variety: nested elements, dict overwriting an existing key and creating a new key at the final step (a missing intermediate key is still `KeyError`), fields via `$instance~field` from another function, an unshadowed global from a function body, ordinary parameters editing only the auxiliary copy while `$` parameters edit the origin cell.
6. Distinguishing replacement: `<expr>&=x` changes `x`'s address, `<now>(...)>x` keeps the address; `<now>` cannot be used inside an expression and has no return value.