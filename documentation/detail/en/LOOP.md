# Loops - Detail

Detailed companion to `SPECIFICATION.md` Section VI.2 (loop system), II.2.1 (`@loop`/`@also` regions) and XVI (dispatch to the loop engine). This is the **target design** for `.ko` loops (not yet fully implemented): every rule below is the design standard for implementing and testing against, including points SPEC leaves open, which are decided explicitly in this file (**design decisions**). Related files: branch conditions and truthiness in `IFELSE.md`; writing through addresses in `NOW.md`; memory cells/auxiliary variables in `MEMORY-ko.md`. Note the current syntax writes `<for>...` directly, with no `**Loop**` wrapper anymore.

## Overview: Two Loop Forms

| Form | Syntax | Loop condition | Loop variable |
|------|--------|----------------|---------------|
| Bounded loop (`for`) | `<for>(~<var>=<start>(<step>)?&=<end>) [ <body> ]` | Compares the variable against the end bound in the step's direction, checked before every iteration | Declared in the header, lives for the whole loop |
| While loop | `@loop(<condition>) { <for.f.while>@also [ <body> ] }` | Truthiness of the condition, re-evaluated before every iteration including the first | No separate loop variable declared |

Both forms are **statements** placed in main, a function/method body, or a branch/loop body; the body is always a mandatory `[ ]` block. There is no do-while form (the condition always checks before the first iteration) and no `break`/`continue` (see Exiting Loops).

## Syntax

```text
for_stmt   ::= "<for>(" "~" ident "=" expr [ "(" expr ")" ] "&=" expr ")" block
while_stmt ::= "@loop(" expr ")" "{" "<for.f.while>" [ "@also" ] block "}"
block      ::= "[" stmt* "]"
```

- The step part `(<step>)` is optional; without it the step defaults to `1`. Start, step and end are all **expressions** (not restricted to literals), evaluated once at loop entry (see Execution Logic).
- While form: the `@loop(<condition>) { ... }` region contains exactly one `<for.f.while>` (**design decision**); `<for.f.while>` standing outside an `@loop` region is a syntax error. Read the tag name part by part: `for` is the base loop form - this form itself carries the header conditions such as initialization/step/bounds in `<for>(~x=<start>(<step>)&=<end>)`; `.f` is the loop-variant selector part; `.while` is the variant inside `f` that uses **only** the condition (placed in `@loop`) to decide whether the loop keeps running or stops, with no initialization/step/bounds of its own. The tag name must contain all three parts `for.f.while` - a truncated `<for.f>` missing the final `.while` is a syntax error. The `@also` suffix marks the while loop's sequential region - with or without `@also` execution is sequential either way (**design decision**); `@also` is only a region annotation per II.2.1 and does not change semantics.
- A missing `[ ]` body, a missing `&=` in the for header, or a loop variable not written `~<name>` is a syntax error.

### Examples

```ko
<for>(~x=1&=5) [
    <printf>^("x = {x}\n")
]

<for>(~x=1(2)&=5) [
    <printf>^("Odd: {x}\n")        | 1, 3, 5
]

@loop(hp > 0) {
<for.f.while>@also [
    <printf>^("Fighting...\n")
    <now>(hp - 10)>hp
]
}
```

## Execution Logic: Bounded `<for>` Loop

1. **Entry:** evaluate start, step (default 1) and end **once only**, in written order, in the scope enclosing the loop. All three values must be `int` - a wrong type is `TypeError` before the first iteration. A step of zero is a **`LoopError`** (**error newly defined in this document**, catchable with `<catch>(`LoopError`)`) raised at loop entry; the body never runs.
2. Create the loop variable's cell in the loop's scope with the start value. The three start/step/end values are kept in hidden loop cells - modifying a variable used in the end/step expressions inside the body does **not** change the locked-in bounds.
3. **Check before every iteration:** with a positive step the loop runs while the variable is `<=` end; with a negative step (**design decision:** negative steps are valid for counting down) while it is `>=` end. A start already past the end in the step's direction runs **zero iterations** (not an error).
4. Run the `[ ]` body. A `<return>` in the body, or an uncaught error, stops the loop and propagates control/errors outward as in IFELSE.md.
5. Add the step to the loop variable with checked `int` addition (TYPE.md): overflow is `OverflowError`, the variable keeps its pre-addition value and the loop stops with that error. Return to step 3 with the new value.

Because step 5 reads the variable **after the body has run**, every `<now>` on the loop variable inside the body takes effect: it influences both the next check in step 3 and the result of adding the step. The variable's value when leaving the loop (condition false at step 3) is still readable **inside** the body of the last iteration - outside the loop the variable no longer exists (see Scope).

### Examples

```ko
<for>(~i=5(-1)&=1) [
    <printf>^("{i} \n")       | 5 4 3 2 1
]
<for>(~i=10&=5) [
    <printf>^("not printed\n")    | 0 iterations: start already past the end with the default positive step
]
<for>(~i=1&=3) [
    <now>(i + 1)>i               | the body increments i itself: the default step after the body applies to the new value
    <printf>^("i={i}\n")      | prints 2 only, then stops
]
```

## Execution Logic: While Loop `<for.f.while>`

1. Evaluate the condition in `@loop(...)` (truthiness per IFELSE.md) before the first iteration; false means the body never runs.
2. Run the `[ ]` body; `<return>`/uncaught errors stop the loop as in the for loop.
3. Re-evaluate the condition - it reads current state, so `<now>` inside the body on the condition's variables is the standard way to progress toward the stop point (e.g. `hp` decreasing in the syntax example). Repeat while the condition holds.

The while form has no loop variable and no automatic step - progress is entirely the body's own responsibility. **Design decision:** the language sets no default iteration cap for either form; a loop whose stop condition never becomes false does not terminate, and the runtime imposes no default timeout.

## Variable Scope

- The `<for>` **loop variable** belongs to the loop's scope: it exists from before the first iteration until after the last one **inside** the body, but outside the loop that name no longer exists (reading it after the loop is `NameError`, unless an unshadowed outer variable of the same name exists - then that outer variable is what is seen).
- **Variables declared in the body** are created fresh on every iteration and destroyed at the end of that iteration (including when the body stops mid-iteration via `<return>`/error - the block's cleanup still runs):

```ko
<for>(~i=1&=3) [
    int(i * 10)~scaled       | a new cell each iteration, does not live into the next one
    <printf>^("scaled={scaled}\n")
]
```

- **Nesting:** an inner loop declaring a variable of the same name shadows the outer loop's variable only inside the inner body; the outer variable is intact again after the inner loop ends. A nested while loop places its whole `@loop(...) { ... }` region inside the outer loop's body.
- A `<now>` target on the loop variable from inside the body writes straight into the loop cell (NOW.md) - durable across later iterations as described in Execution Logic.

## Exiting Loops and Combinations

- **No `break`/`continue`** exists in SPEC: early exit is only by making the condition false (while), by `<return>` (inside a function), or by an error propagating to an enclosing `<catch>`. Skipping one iteration conditionally is done by wrapping the body content in an `<if>` branch instead.
- **`<if>` inside the body** is reconsidered on every iteration against current state; a `<return>` in a branch stops the whole function (even from the innermost loop).
- **`<catch>` in the body:** an error in an iteration body is caught by the body's own catch first (IFELSE.md scope rules); errors at entry-time evaluation of start/step/end, a zero step, or overflow when adding the step propagate to the `<catch>` enclosing the loop - after such an error the body never runs again.
- **`<now>` and loops:** writing an outer variable from inside the body edits its original cell directly (including through `$instance~field` and `$...` parameters - MEMORY-ko.md), durable across later iterations and after the loop.
- **Priority `{n}`** inside the body applies within the body block of each iteration (statements are reordered the same way on every iteration).

## Loop Optimization (`loop.zig`)

Per SPEC XVI, the loop body is packaged as IR and handed to the loop engine at compile-time optimization. **Design decision:** optimization (unrolling, merging computations, register/cache hints) must **preserve observable semantics** - the order of side effects per iteration, the loop variable's value at each iteration when the body reads it, and errors arising at exactly their own iteration. A loop whose body reads/modifies the loop variable or outer variables in iteration-dependent ways must not be optimized in any way that breaks those observations.

## Worked Example

```ko
[
    <for>(~i=1&=5) [
        <printf>^("i={i} ")
    ]
    <printf>^("\n")

    <for>(~i=5(-1)&=1) [
        <printf>^("i={i} ")
    ]
    <printf>^("\n")

    int(25)~hp
    @loop(hp > 0) {
    <for.f.while>@also [
        <now>(hp - 10)>hp
        <if>(hp <= 10) [
            <printf>^("Low HP: {hp}\n")
        ]
    ]
    }

    <for>(~r=1&=2) [
        <for>(~c=1&=3) [
            <printf>^("({r},{c}) ")
        ]
    ]
    <printf>^("\n")
]
```

Expected output: `i=1 i=2 i=3 i=4 i=5` then `i=5 i=4 i=3 i=2 i=1` on two lines (each `<printf>` in the body does not add a newline), the while loop prints `Low HP: 5` exactly once (the second iteration brings `hp` from 15 down to 5) then stops at `hp=-5` after the third iteration, and finally `(1,1) (1,2) (1,3) (2,1) (2,2) (2,3)`.

## Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| Syntax error | Missing `[ ]` body; header missing `~name`/`&=`; `<for.f.while>` outside an `@loop` region; an `@loop` region containing more than one while loop | Compile time (no code runs) |
| `LoopError` (**error newly defined in this document**) | A for loop's step equals zero | Runtime at loop entry, catchable with `<catch>(`LoopError`)` |
| `TypeError` | Start/step/end is not `int`; the while condition is a value without truthiness (function, error object) | Runtime |
| `OverflowError` | Adding the step overflows the `int` range | Runtime (variable keeps its pre-addition value) |
| `NameError` | Reading the loop variable after the loop ends; reading a body variable from a past iteration | Runtime when the name is touched |
| Propagated errors | Errors in start/step/end at entry, in the while condition, or in a body not caught by a matching `<catch>` | Runtime under the enclosing scope |

## Responsible Functions/Files (Target Design)

| Target file | Responsibility | Designed entry points |
|-------------|----------------|-----------------------|
| `src/frontend/parser.zig` | Parses the for header, `@loop`/`<for.f.while>`/`@also` regions, and block bodies | `parseLoopStmt` |
| `src/frontend/ast.zig` | Loop nodes: kind, condition, init/step/loop variable, body | `ControlFlow` (`for_loop`/`while_loop`) |
| `src/semantic/type_checker.zig` | Checks `@loop` region structure and start/step/end expressions (a literal zero step is caught at compile time when statically known) | `checkLoopHeader` |
| `src/backend/codegen.zig` | Emits loop code: locks bounds at entry, checks the condition each iteration, adds the step to the loop variable | `emitForLoop`, `emitWhileLoop` |
| `src/loop_engine/loop.zig` + `loop_codegen.zig` | Optimizes loop IR and emits the optimized native loop body, preserving observable semantics | pass interface over `ir/ir.zig` |
| `src/core/value.zig` | Checked step addition shared by all integer operations | `Value.add` |

Current-state note (not the target standard): the parser already parses loops at `parseLoopStmt` (`src/parser.zig:559`), producing `ControlFlow` via `makeLoopStmt` (1342) with kind `for_loop`/`while_loop` plus init/step/loop_var; the fallback path in `src/vm.zig` (the `.for_loop`/`.while_loop` blocks) already runs the core model - assigns init, re-evaluates the condition via `toBool` before each iteration, reads the loop variable after the body and adds the step (default 1). Differences from the target: the current native loop-library path passes a `1_000_000_000` iteration cap into the engine (`src/vm.zig` `.for_loop`/`.while_loop` blocks), whereas the target design places the loop engine at compile time in `loop_engine/` with no semantic iteration cap, and negative steps/the `@loop` region restrictions above are target rules not yet locked into the current parser. The full dotted tag name `for.f.while` is also not yet accepted by the current parser (tag names currently read as a single `for`/`while` token, and encountering `.f` is a syntax error) - dotted tag-name recognition must be added when implementing the target.

## Test Checklist

1. For loops: both bounds inclusive; default step 1 and custom steps; negative steps count down; start past the end in the step direction runs zero iterations without error; start/step/end are evaluated only once (modifying a bound's source variable inside the body does not change the iteration count).
2. Loop variable: one cell across iterations (`<memory>^` address unchanged), `<now>` on it inside the body affects later iterations even after the step is added; reading it after the loop is `NameError`; overflow when adding the step is `OverflowError` and keeps the pre-addition value.
3. While loops: a false condition from the start means the body never runs; the condition is re-evaluated before every iteration including the first; decreasing the condition variable via `<now>` is the standard stopping route; a zero for-step is `LoopError` before the first iteration.
4. Scope: body variables are created/destroyed per iteration (no leaks after many iterations in debug builds); an inner loop variable shadows the outer one of the same name then disappears exactly on time; nested loops run outside-in.
5. Exits and errors: `<return>` inside a loop stops the whole function; body/bound errors propagate to the enclosing `<catch>` scope and no later iterations run; there is no `break`/`continue` - every exit route goes through a checked condition.
6. Structure: `<for.f.while>` outside `@loop`, a truncated `<for.f>` missing `.while`, an `@loop` region containing two while loops, a header missing `&=` and a missing `[ ]` body are all compile-time syntax errors.