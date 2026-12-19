# Conditional Branching (`<if>`/`<elif>`/`<else>`) - Detail

Detailed companion to `SPECIFICATION.md` Section VI.1 (conditional branching) and II.4 (logical operators). This is the **target design** for `.ko` branching (not yet fully implemented): every rule below is the design standard for implementing and testing against, including points SPEC leaves open, which are decided explicitly in this file (**design decisions**). Related files: the type system and truthiness in `TYPE.md`; variable scope/parameters in `FUNC.md`; memory cells in `MEMORY-ko.md`. The filename is written solid `IFELSE` after the main tag pair.

## Overview: One Branch Chain

A **branch chain** consists of one opening `<if>`, zero or more `<elif>`, and zero or one closing `<else>` - written consecutively in the same block, each branch being a `[ ]` block:

```ko
<if>(hp > 0 && is_active == \True\) [
    <printf>^("Character is alive!\n")
]
<elif>(hp <= 0 %% is_active == \False\) [
    <printf>^("Character is exhausted!\n")
]
<else> [
    <printf>^("Status unknown!\n")
]
```

A chain executes by the principle **run only the first branch that matches** (or `<else>` when none matches), then skip the rest of the chain entirely - see Execution Logic. A branch chain is a **statement**, not an expression: it produces no value and cannot sit inside a declaration, operation or interpolation. To use a branch outcome as a value, branch inside a function body and `<return>`, or preset a variable before the chain and `<now>` it in each branch.

## Syntax

```text
chain      ::= if_stmt elif_part* else_part?
if_stmt    ::= "<if>(" expr ")[" stmt* "]"
elif_part  ::= "<elif>(" expr ")[" stmt* "]"
else_part  ::= "<else>" "[" stmt* "]"
```

- The condition sits in the parentheses immediately after the tag; the branch body is **mandatorily** a `[ ]` block - there is no bare single-statement form without brackets (**design decision**).
- `<elif>` is valid only immediately after a preceding `<if>` or `<elif>` in the same block; `<else>` is valid only at the end of a chain, after which no further `<elif>`/`<else>` belonging to that chain may appear. A standalone `<elif>`/`<else>`, an `<else>` in the middle of a chain, or two consecutive `<else>` tags are syntax errors.
- An empty branch `[ ]` is valid and a no-op (**design decision**) - useful as an anchor for following `<elif>`/`<else>` parts or to make "do nothing" explicit.
- There is no `<then>`, no `else if` written as words, and no ternary conditional operator in SPEC - all branching goes through this chain.

## Conditions and Truthiness

An `<if>`/`<elif>` condition is any expression; its value is reduced to true/false solely through **truthiness**, via the shared `toBool` function in `core/value.zig` (fully defined in TYPE.md). The condition is not required to be `booling`:

| Condition value | True when |
|-----------------|-----------|
| `booling` | It is `\True\` |
| `int` | Non-zero |
| `freal` | Non-zero `0.0` |
| `string` / `bytes` | Length > 0 (empty is false) |
| `byte` | Non-zero |
| Tuple / List | Length > 0 (empty sequence is false) |
| Dict | Entry count > 0 |
| `none` | Always false |
| A `null` value returned by an expression (null element, function without `<return>`) | False |
| Class instance | **Design decision:** always true while the instance exists (the current `toBool` has no such branch and raises `TypeError` - see Current-State Note) |
| Function value, error object | `TypeError` - no truthiness |

Two `null` cases need distinguishing: reading an **unassigned `null` variable** in a condition raises `TypeError` at read time (like every read of a `null` variable, see TYPE.md), while an expression **returning a `null` value** (reading a `null` element, calling a function that falls off its body) reaching `toBool` is false without error.

Conditions using comparisons/operators obey TYPE.md strict typing: comparing different types (except the equality pairs allowed for list/dict/none) raises `TypeError` during condition evaluation; no implicit conversions happen.

## The `&&`, `%%` Operators and Short-Circuit

In conditions, `&&` is logical AND and `%%` is logical OR. Precedence (SPEC XII): `%%` lowest, then `&&`, then equality comparisons, ordering comparisons, addition/subtraction, multiplication/division/remainder; parentheses override this order.

**Design decision - short-circuit is mandatory:** `&&` stops as soon as the left operand is false, `%%` stops as soon as the left operand is true; the remaining operand is **not evaluated** - no side effects (function calls, `<now>` in sub-expressions does not exist, reading input) and no errors from it. Evaluation proceeds left to right, and a chain `a && b && c` stops at the first false operand.

Short-circuit is `.ko`'s standard guard mechanism:

```ko
<if>(x != 0 && 10 / x > 1) [
    <printf>^("x is non-zero and the quotient is greater than 1\n")
]
<if>(i < <len>^(items) %% skip_check) [
    <printf>^("valid or check skipped\n")
]
```

In the first statement with `x = 0`, the right operand `10 / x` never runs, so there is no `DivideByZero`. Note `<len>^` in the second example is the length measurement belonging to the condition expression - it obeys left-to-right order like every other operand.

## Chain Execution Logic

1. Evaluate the `<if>` condition, then truthiness. True -> run the `<if>` body, **skip all** remaining `<elif>`/`<else>` parts (their conditions are not evaluated).
2. False -> evaluate each `<elif>` condition in written order; the first true `<elif>` runs, conditions after it are not evaluated.
3. No branch matched -> run `<else>` if present; without `<else>` the whole chain is a no-op.
4. After a branch has run, execution continues at the statement right after the chain in the same block. Exactly **one** branch runs per chain execution.

Side effects in conditions (state-changing function calls, reading input through tags in sub-expressions) happen exactly once per reached condition, in written order - and never for conditions skipped at steps 1-2.

## Nesting and Which Branch an `<else>` Belongs To

Branch chains nest by placing a complete chain inside a `[ ]` branch body:

```ko
<if>(a) [
    <if>(b) [
        <printf>^("a and b\n")
    ]
    <else> [
        <printf>^("a but not b\n")
    ]
]
<else> [
    <printf>^("not a\n")
]
```

The first `<else>` belongs to `<if>(b)` because it sits immediately after `b`'s block while still inside the outer block; the second `<else>` belongs to `<if>(a)` because it sits immediately after the outer block's closing `]`. **Design decision:** there is no dangling-else ambiguity - an `<elif>`/`<else>` always belongs to the nearest chain at **the same block level** where it appears; changing the binding requires explicit `[ ]` blocks.

## Variable Scope in Branches

Each branch `[ ]` body is a **block with its own scope**:

- A variable declared inside a branch body exists only in that branch and only when the branch runs; leaving the branch (finished, or never run) frees all of the branch's variables (per the scope lifetime rules in MEMORY-ko.md). Reading that name in a remaining `<elif>`/`<else>` branch or after the chain is `NameError`, as for an undeclared variable.
- `<now>` into an outer-scope variable (global, an enclosing main variable, a loop variable) from inside a branch edits that variable's cell directly and is durable after the chain - the standard way for a branch to deliver its result outward.
- Declaring the same name as an outer variable inside a branch creates a shadowing binding only inside the branch; the remaining `<elif>`/`<else>` branches do not see that binding or each other's.

```ko
[
    int(0)~x
    <if>(x == 0) [
        int(1)~bonus
        <now>(bonus + 1)>x
        <printf>^("inside the branch: bonus={bonus}\n")
    ] <else> [
        <printf>^("the other branch cannot see bonus\n")
    ]
    <printf>^("x={x}\n")   | x=2 - bonus no longer exists here
]
```

## Combining with `<return>`, `<catch>` and Loops

- **`<return>` in a branch** (when the chain sits in a function/method body): stops the function at that point like every other `<return>`, the rest of the chain never runs - the multi-branch classifier in the worked example below uses exactly this pattern.
- **`<catch>` in a branch:** an error raised in a branch body is matched by the catch of its containing scope first (SPEC Section IX): a `<catch>` inside the same block/branch wins, then the function's catch, then the global one. `<else>` itself **catches nothing** - an error in a condition or in a running branch aborts the chain and propagates outward; it does not fall through to `<else>` or the next `<elif>`.
- **Inside loops:** on every iteration the chain is reconsidered from the start against current state. `<now>` on a while-style loop's control variable (`<for.f.while>`) inside a branch directly affects the next condition check (e.g. dropping `hp` to <= 0 to exit). A `<for>` loop variable lives across the whole loop, so `<now>` on it inside a branch is likewise durable into later iterations; variables declared in the loop body are created/destroyed **every iteration** like every other block.
- **No `break`/`continue`:** SPEC defines no other loop/branch exit tag. Exiting a loop happens by making the condition false, by `<return>` (inside a function), or by an error propagating to an enclosing `<catch>`.

## Worked Example

```ko
classify(int~hp, booling~active) [
    <if>(hp > 0 && active == \True\) [
        <return>("alive")
    ]
    <elif>(hp <= 0 %% active == \False\) [
        <return>("exhausted")
    ]
    <else> [
        <return>("unknown")
    ]
]

[
    int(100)~hp
    booling(\True\)~active
    string(~classify(hp, active))~status
    <printf>^("status={status}\n")              | status=alive

    int(0)~x
    <if>(x != 0 && 10 / x > 1) [
        <printf>^("quotient greater than 1\n")
    ] <else> [
        <printf>^("safe thanks to short-circuit\n")
    ]

    <if>(hp >= 80) [
        int(5)~bonus
        <printf>^("bonus={bonus}\n")
    ]
    <printf>^("hp={hp}\n")                      | hp=100
]
```

Expected output in order: `status=alive` (the first `<if>` branch matched, `<elif>` was not evaluated), `safe thanks to short-circuit` (`x=0` falsified the left side of `&&`, so `10 / x` never ran), `bonus=5`, then `hp=100`.

## Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| Syntax error | Missing condition parentheses, a branch body that is not a `[ ]` block, an `<elif>`/`<else>` belonging to no chain, an `<else>` in the middle of a chain or appearing twice, an `<elif>` after `<else>` | Compile time (no code runs) |
| `TypeError` | Condition is a function value/error object; cross-type comparisons in the condition; reading an unassigned `null` variable in an intermediate link of the condition | Runtime when a reached condition is evaluated |
| Errors propagated from a condition (e.g. `DivideByZeroError`, `IndexError`, `KeyError`) | The condition expression itself raises - the whole chain is aborted, `<elif>`/`<else>` do not run instead | Runtime, catchable by the enclosing scope's `<catch>` |
| Errors propagated from a running branch body | An error in the selected branch with no matching `<catch>` in the branch/function | Runtime as above |
| `NameError` | Condition/branch body reading an undeclared name, or a variable from another branch that has ended | Runtime |

Errors in skipped conditions (short-circuited away, or after an already-taken branch) never arise - that condition simply is not evaluated.

## Responsible Functions/Files (Target Design)

| Target file | Responsibility | Designed entry points |
|-------------|----------------|-----------------------|
| `src/frontend/parser.zig` | Parses `<if>`/`<elif>`/`<else>` and `[ ]` bodies; locks chain structure (elif/else ordering) | `parseIfStmt`, `parseElifStmt`, `parseElseStmt` |
| `src/frontend/ast.zig` | Branch-control node: condition, each branch body, elif list, else body | `ControlFlow` |
| `src/semantic/type_checker.zig` | Checks chain structure and condition expressions (no `booling` type is required) | `checkIfChain` |
| `src/backend/codegen.zig` | Emits branch code: jumps on matched conditions, short-circuit jumps for `&&`/`%%`, structured skipping of the rest of the chain | `emitIfChain`, `emitLogicalAnd`/`emitLogicalOr` |
| `src/core/value.zig` | The single truthiness source for every condition and logical operator | `Value.toBool` |

Current-state note (not the target standard): the parser already parses the three tags at `parseIfStmt` (`src/parser.zig:671`), `parseElifStmt` (683), `parseElseStmt` (695); the execution layer at `src/vm.zig:474` evaluates conditions via `cond.toBool()` and coordinates separate branch statements through a global `skip_elif_else` flag, while `evaluateBinary` (`src/vm_value_ops.zig:128`) always evaluates **both** operands before `operator.applyBinary` computes `&&`/`%%` via `toBool` (`src/operator.zig:15`). Three points remain for the target: (1) short-circuiting `&&`/`%%` (today `x != 0 && 10/x > 1` with `x=0` still raises `DivideByZero`), (2) replacing the global flag with structured block jumps (a single flag is fragile under nesting), (3) adding the class-instance branch to `toBool` per the truthiness table above.

## Test Checklist

1. Branch selection: only the first matching branch runs; conditions of `<elif>` parts after a taken branch are not evaluated (checked via print/state side effects inside conditions); with no match `<else>` runs, and without `<else>` the chain is a no-op.
2. Short-circuit: `&&` stops at the first false operand and `%%` stops at the first true one - a dangerous right operand (`10 / x` with `x=0`, an out-of-range index access) raises nothing when skipped, and still raises when actually evaluated.
3. Truthiness per type per the table: `0`, `0.0`, empty string/sequence/dict, `none` and expression-returned `null` values are false; reading an unassigned `null` variable in a condition is `TypeError`; a function value in a condition is `TypeError`.
4. Nesting and binding: `<else>` belongs to the nearest chain at the same block level in both positions of the dangling-else example; a chain nested inside another chain's branch selects independently.
5. Scope: a variable declared in a branch does not exist in sibling branches or after the chain; `<now>` from inside a branch durably edits outer variables; `<return>` in a branch stops the function; an error in a condition aborts the chain and does not fall through to `<else>`.
6. Structure: misplaced `<elif>`/`<else>`, a second `<else>`, an `<elif>` after `<else>`, and branch bodies without `[ ]` are all compile-time syntax errors.