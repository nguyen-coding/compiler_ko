# Functions - Detail

Detailed companion to `SPECIFICATION.md` Sections V (function structure), VIII (OOP), XV (generics) and XVI (execution model). Every function-related topic is described in the same pattern: **Syntax - Example - Execution logic - Responsible functions in src - Errors that can occur**; points SPEC does not state are marked with explicit **design decisions** as in TYPE.md, because this is a design document for the not-yet-complete target implementation. Function names follow the current `src/`; target paths follow the project tree in `file-organization.md` (in parentheses).

## Overview: Four Different Call Mechanisms in `.ko`

| Mechanism | Call syntax | Defined where | Returns |
|-----------|-------------|---------------|---------|
| User function | `~<name>(<arguments>)` | Function declaration in SECTION B, registered into scope | The `<return>` value, or `null` if the body runs off its end |
| Class method | `$<instance>~<name>(<arguments>)` | Inside the class's `@private [ ... ]` | As a user function |
| Imported module function | `<$<alias>>(<arguments>)` after `@import($Module)~<alias>` | The loaded native module | The module's return value |
| System tag / builtin | `<printf>^(...)`, `<len>^(...)`, `type(...)` | System-provided, never declared by function syntax | Per tag (see SPEC Section IV) |

System tags (`<printf>`, `<input>`, `<len>`, `<encode>`, `<memory>`, `<now>`, `<enone>`) are **not functions**: they cannot be declared, cannot be passed as function-type arguments, and their call syntax differs (the `^` and per-tag specifics). Only the first three mechanisms are "function calls" in this file's sense.

## Function Definition

### Syntax

- Declaration: `<name>(<parameter list>) [ <body> ]` placed in SECTION B (function declarations) of the `.ko` file; the body is a `[ ]` block of statements.
- Registration at declaration: when the declaration statement executes, the function is registered into the current scope under its name together with its body (not yet run), its `<catch>` clauses and its defining scope (closure scope). The body runs only when called.
- A `<catch>(...)` placed in the body (even after a `<return>`) is collected into the function's catch list for scanning when an error occurs (see Return Values/Errors).

### Examples

```ko
calculate_power(int~base) [
    <return>(base * 2)
]

init_system_logs() [
    <printf>^("=== .KO SYSTEM INITIALIZATION ===\n")
    <return>(\True\)
]
```

### Execution Logic

- A function declaration is a registration statement: it has no value and does not run the body; calling before the declaration has executed means the name is not yet in scope (see NameError under Calling Functions).
- Because the name is registered into the shared (global) scope right at declaration, two functions can call each other as long as both declarations have executed before the call point.

### Responsible Functions in src

- `src/parser.zig`: `parseFuncDecl` (501, parses the `name(parameters)` signature and the `[ ]` body), `parseBlock` (395) -> target: `src/frontend/parser.zig`, the `FuncDecl` node in `src/frontend/ast.zig`.
- The current execution layer registers a `Function` (parameters, body, catches, closure scope) into a scope variable when the declaration runs; target: `src/semantic/resolver.zig` registers at compile time, `src/backend/codegen.zig` emits call code.

### Errors That Can Occur

- Calling a function before its declaration has registered: the name is not in the scope chain (see Calling Functions).
- Syntax errors in signatures/bodies: parse errors at `parseFuncDecl`.

## Parameters

### Syntax

- Each parameter is written `<type>~<name>` (e.g. `int~dividend`), separated by commas; a parameterless function is written `()`.
- A reference parameter is written `$<name>` **without an accompanying data type**, e.g. `test($a, $b) [ ... ]`, and mixes freely with ordinary `<type>~<name>` parameters. The `$` in the signature is mandatory to mark pass-by-reference; see the bullet below and MEMORY-ko.md, Reference `$` section.

### Examples

```ko
safe_divide(int~dividend, int~divisor) [
    int(dividend / divisor)~result
    <return>(result)
]
int(~safe_divide(100, 2))~half   | half = 50
```

### Execution Logic

- Arguments are evaluated **at the call point, in the caller's scope**, left to right, before switching scope to the body.
- Argument-count checking happens **before** arguments are evaluated: a wrong count is `ArgumentError` even when an argument expression would itself raise a different error.
- An ordinary parameter is a fresh binding in the call's own scope holding a clone of the evaluated value (an **auxiliary variable** with its own cell - its address differs from the argument cell's at the call site, checkable with `<memory>^`, see MEMORY-ko.md); reassigning a parameter in the body does not change the caller's variable. A same-named outer variable is shadowed by the parameter inside the body. **Exception - reference parameter `$<name>`:** no evaluate-and-copy and no binding holding a copy is created; the parameter name binds directly to the argument lvalue's cell (the caller's cell), so `<now>`/`<memory>dete` on it edits the origin variable and stays durable after the function returns. A `$` parameter carries no written type: its type is the bound cell's current type at each call.
- The type written at a declared parameter is an explicit constraint: the target checks it statically in `semantic/type_checker.zig`; currently `callUserFunction` attaches the evaluated value to the binding without coercion, so type mismatches surface when the value is used in an operation (strict typing -> `TypeError`).

### Responsible Functions in src

- `src/vm_value_ops.zig`: `callUserFunction` (543) - checks `args.len != func.params.len` first, then evaluates each argument with `evaluateExpression` (22) and `put`s it into the new scope; the evaluated-values variant `callUserFunctionValues` (617) does the same -> target: `src/backend/codegen.zig` (emits calls and stack frames), `src/semantic/type_checker.zig` (static count/type checks).
- `src/parser.zig`: `parseFuncDecl` (501) parses the `<type>~<name>` and `$<name>` parameter lists -> target: `src/frontend/parser.zig`.

### Errors That Can Occur

- `ArgumentError`: the number of arguments passed differs from the number of declared parameters ("Argument count mismatch").
- `TypeError`: passing a non-lvalue argument (literal, expression, call result) to a reference parameter `$<name>` - a `$` parameter can only bind to an existing cell.
- `TypeError`: an argument whose type mismatches the parameter when the value is used in an incompatible operation (strict typing, no implicit conversion).

## Return Values and `<return>`

### Syntax

- `<return>(<expression>)` is a statement placed in the function body (usually the last statement of a branch, and may sit right before a `<catch>` as in `safe_divide`).
- There is no declared return type in the signature; the return type is the type of the expression in the executing `<return>`.

### Examples

```ko
calculate_crit_damage(int~base_dmg) [
    int((base_dmg + 5) * 2)~crit_dmg
    <return>(crit_dmg)
]
int(~calculate_crit_damage(50))~final_strike   | 110
```

### Execution Logic

- `<return>` stops the body immediately at that point: remaining statements in the block do not run; the expression's value becomes the call's result.
- Multiple `<return>` statements in different branches are valid; whichever branch executes first wins.
- Falling off the end of the body without meeting `<return>`: the function returns `null`. Using that `null` result as a value errors like an unassigned `null` variable (see TYPE.md, `null`); calling the function purely for side effects (printing, writing files) may discard this result.

### Responsible Functions in src

- `src/vm_value_ops.zig`: `callUserFunction` (543) - the body loop stops when `has_returned`, the result is taken as `self.return_value orelse Value{ .null = {} }` when falling off the body, then the caller's state is restored (`has_returned`/`return_value`/`has_error`/`current_scope`/`current_function` saved before the call); `callUserFunctionValues` (617) likewise -> target: `src/backend/codegen.zig` (emits return instructions and frame restoration).
- `src/parser.zig`: `parseReturnStmt` (701) -> target: `src/frontend/parser.zig`.

### Errors That Can Occur

- `<return>` itself has no dedicated error; a returned value of the wrong type is caught at the use point (e.g. `int(~f())~x` when `f` returns a `string` -> `TypeError`) or by the target's type checker.

## Calling User Functions

### Syntax

- Called as an expression: `~<name>(<arguments>)` - the `~` before the name is mandatory in user-function call syntax.
- A call is an expression: it sits inside a declaration (`int(~f(x))~y`), in `<now>(~f(x))>y`, in a condition, as an argument to another call, or stands alone as a statement (result discarded).

### Examples

```ko
int(~calculate_power(10))~total
<now>(~calculate_power(20))>total
booling(~init_system_logs())~is_ready
```

### Execution Logic

1. Look the name up in the scope chain: find the variable holding the function; absent means a name error (see Errors). The found value must be a `Function` to be callable.
2. Check the argument count against the declared parameter count (before evaluating arguments).
3. Evaluate the arguments in the caller's scope, left to right.
4. Create the call's new scope, whose parent is the **closure scope** - the scope where the function was declared (lexical scoping: the body sees variables of the defining scope, not the caller's locals unless they lie on that scope chain).
5. Bind the parameters into the new scope (ordinary parameters bind evaluated values; `$...` parameters bind straight to the argument's cell, no clone); run the body; `<return>` or end of body finishes (see Return Values).
6. Dispose of the call's scope and restore all caller state (current scope, returned flag, return value, error flag, current function for process display), then deliver the result to the call expression.

### Responsible Functions in src

- `src/vm_value_ops.zig`: `evaluateCall` (691, branches user-function/method/builtin/module calls), `callUserFunction` (543), `callUserFunctionValues` (617), `evaluateExpression` (22, argument evaluation), `evaluateIdentifier` (100, name lookup) -> target: `src/backend/codegen.zig` + `src/runtime/dispatch.zig`.
- `src/value.zig`: the `Function` type and `Function.deinit` (429); `Scope.init` (478) / `Scope.deinit` (488) for the call scope -> target: `src/core/value.zig`, `src/semantic/symbol_table.zig`.
- `src/parser.zig`: `parsePrimaryExpr` (1258) parses the `~name(...)` call expression -> target: `src/frontend/parser.zig`.

### Errors That Can Occur

- Name error when undeclared/unresolvable: `evaluateCall` returns `error.UndefinedFunction`, mapped to the `.ko` error name via `zigErrorToKoType` (`src/vm_value_ops.zig:1246`); reading a nonexistent variable likewise goes through `error.UndefinedVariable` -> `NameError` by the same mechanism.
- `CallError`: calling a value that is not a function ("Cannot call non-function").
- `ArgumentError`: wrong argument count (checked before arguments are evaluated).
- Errors inside the body propagate to the call point unless matched and handled by a `<catch>` (see Errors and the `safe_divide` walkthrough in Part 2).

## Scope, Recursion and Call Lifetime

### Related Syntax

- Function declarations live only in SECTION B (global scope) under the normalized file layout in SPEC XVII.1; the function name is installed into the global scope, so every block (main, other functions, classes) can call it after its declaration has executed.

### Examples

```ko
fact(int~n) [
    <if>(n <= 1) [ <return>(1) ]
    <return>(n * ~fact(n - 1))
]
int(~fact(5))~r                | r = 120
```

### Execution Logic

- Direct recursion works: the function name is registered in the closure scope (global), so the body looks up the function itself through the parent scope chain.
- Every call has its own scope and independently saved/restored state, so nested recursive calls do not clobber each other; an inner call's locals do not change an outer call's variables.
- **Design decision:** no tail-call optimization is guaranteed: tail recursion still costs one fresh frame per call. There is no language-level recursion depth limit; unbounded recursion overflows the compiled process's stack and cannot be caught with `<catch>`.
- When a call ends (including via `<catch>`), its scope is freed (`deinit` + destroy) - locals do not survive the call.

### Responsible Functions in src

- `src/vm_value_ops.zig`: `callUserFunction` (543) creates a child scope whose parent is `func.closure_scope`, saves/restores `prev_scope`, `prev_has_returned`, `prev_return_value`, `prev_has_error`, `prev_error_type`, `prev_function` around the body, and calls `exposeProcess()` to update the `file:main-func` process display (SPEC Section XIII) -> target: `src/backend/codegen.zig` (emits call frames), `src/semantic/symbol_table.zig`.
- `src/value.zig`: `Scope.init` (478, attaches the parent scope), `Scope.getVariable` (parent-chain lookup), `Scope.deinit` (488) -> target: `src/semantic/symbol_table.zig`.

### Errors That Can Occur

- Stack overflow from unbounded/too-deep recursion (the design decision above - a process-level error, not catchable with `<catch>`).
- `NameError`/`ArgumentError`/`TypeError` as in the sections above, arising inside each recursion frame.

## Functions as Values, Lambdas and Nested Functions

### Execution Logic

- **Design decision:** `.ko` has no lambda/anonymous-function syntax and no nested-function syntax. The `Value.function` variant exists at the representation layer (a registered definition prints as `<function <name>>`), but the language calls only by name with `~<name>(...)` - functions are not passed as arguments by bare name, and no syntax stores a function into a variable to call it later in current SPEC syntax. To pass behavior, model it as a top-level function taking explicit data, or as a class method (Part 2).

### Responsible Functions in src

- `src/value.zig`: the `.function` variant of `Value`, `Function.deinit` (429), printing via `Value.print` (63) -> target: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateCall` (691) is the sole execution point for user-function/method calls - there is no route in current syntax to call an arbitrary function value retrieved from a variable -> target: `src/backend/codegen.zig`.

## Class Methods

### Syntax

- A method is declared inside the class's `@private [ ... ]`, with syntax identical to an ordinary function declaration (parameters `<type>~<name>`, body `[ ]`, optional `<return>`) - SPEC Section VIII.
- Instance creation has no dedicated constructor syntax in SPEC: initialize fields by the field declarations in the class or by a setup method called by hand after creation (the `setup_player()` pattern).
- Calling a method: `$<instance>~<name>(<arguments>)`; reading a field: `$<instance>~<name>`; accessing a member without `()` yields that member's value (the field, or the method bound to the instance).
- Inside a method body, fields are accessed by bare name like ordinary variables (`hp`, `name`) - those names are copies of the instance's fields loaded into the call scope (see Execution Logic).

### Examples

```ko
Monster !class [
    @private [
        string("Dragon")~name
        int(100)~hp

        take_damage() [
            int(15)~damage
            <now>(hp - damage)>hp
            <printf>^("Monster {name} was hit! HP remaining: {hp}\n")
            <return>(hp)
        ]
    ]
]

~Monster~m1
int($m1~take_damage())~remaining_hp   | 85
int($m1~hp)~current_hp
```

### Execution Logic

_This section is superseded by the detailed field-snapshot vs `$`-path rules in CLASS.md; the snapshot model below is the current execution layer's behavior._

- Calling `$instance~method(args)`: look up the instance, take the method definition from its class, check the argument count, evaluate arguments in the caller scope - then enter the same call route as a user function.
- Before the body runs, **all of the instance's fields are cloned into the call scope** together with the parameters: the body reads/writes fields through those bindings; the `<return>` value is how the caller receives the new result (as `remaining_hp` in the example).
- A method has no explicit instance parameter in declaration syntax; the instance is passed through the call context (`instance` in `callUserFunction`).

### Responsible Functions in src

- `src/vm_value_ops.zig`: `evaluateCall` (691, class-instance branch: resolves `$instance~method`, `MemberError`/`CallError`), `callUserFunction` (543, additionally receives `instance` to clone fields into scope), `callUserFunctionValues` (617), `evaluateMemberAccess` (935, `$instance~member` without a call), `instantiateClassByName` (519, creates instances) -> target: `src/backend/codegen.zig`, `src/runtime/dispatch.zig`.
- `src/value.zig`: `ClassInstance.deinit` (449), `ClassDef.deinit` (522), the `.class_instance` branch in `Value.clone` (350) and `Value.print` (63) -> target: `src/core/value.zig`.
- `src/parser.zig`: `parseClassDecl` (729), `parseClassInstantiation` (375) -> target: `src/frontend/parser.zig`, `src/semantic/resolver.zig` (registers classes/methods).

### Errors That Can Occur

- `MemberError`: field/method does not exist ("Method not found" / "Member not found").
- `CallError`: calling a method on a value that is not an instance ("Cannot call method on non-object").
- `ArgumentError`: wrong method argument count. `TypeError`: accessing a member on an unsupported type; reading a field currently `null`.

## Distinguishing Function / Builtin / Module / System-Tag Calls at Execution

### Execution Logic by Call Mechanism

- **User function `~f(...)`**: look the name up in the scope chain, it must be a `Function`, check `ArgumentError`, evaluate arguments, create a child scope per the closure scope (Calling User Functions).
- **Method `$o~f(...)`**: as above, plus loading the instance's fields into the call scope.
- **Module function `<$alias>(...)`**: after `@import($Module)~alias`, the alias holds a reference to the loaded module; a `<$alias>(...)` call executes that module's function (e.g. `int(<$random>(1, 100))~rand_val`). Currently this route goes through `callBuiltin` and loading/running an external module can raise `ImportError` ("Import failed" inside `callBuiltin`); the target loads native Zig modules via `import_subsystem/loader.zig` and calls them directly from generated code.
- **Builtin `type(...)`**: not declared by the user; dispatched by name in `callBuiltin` and the `<type>` system tag; the type-name mapping goes through `valueTypeName` (`src/vm_value_ops.zig:1031`).
- **System tag `<printf>^...`**: not a function call - enters `evaluateSystemTag`; an unknown tag name raises `UnknownSystemTag`. `<now>`, `<enone>`, `<memory>`, `<encode>`, `<len>`, `<input>` are tags with their own handling per SPEC Section IV, not registrable by function syntax.

### Responsible Functions in src

- `src/vm_value_ops.zig`: `evaluateCall` (691, branches by called value kind), `callBuiltin` (1155, builtins including imported modules), `evaluateSystemTag` (1050, the `<tag>`s; unknown name -> `UnknownSystemTag` at line 1118), `zigErrorToKoType` (1246, normalizes Zig error names to `.ko` error names for `<catch>` matching) -> target: `src/backend/codegen.zig` (emits calls), `src/runtime/builtins.zig`, `src/runtime/dispatch.zig`, `src/import_subsystem/loader.zig`.
- `src/parser.zig`: `parseSystemTagExpr` (1262), `parseSystemTagName` (1190), calls via `parsePrimaryExpr` (1258) -> target: `src/frontend/parser.zig`.

### Errors That Can Occur

- `UnknownSystemTag`: using an unsupported `<tag>`.
- `ImportError`: an imported module fails to load/run on the current builtin route.
- `UndefinedFunction`/`NameError`: calling an unregistered name (mapped via `zigErrorToKoType`).

## Generics: `@girc(T)`

### Syntax

- Place `@girc(T)` immediately before a function declaration; `T` is a type parameter, not a runtime value.

### Examples

```ko
@girc(T)
identity(T~value) [
    <return>(value)
]
int(~identity(100))~number
string(~identity("Phong"))~name
```

### Execution Logic

- The concrete type of `T` is inferred from one of two sources: (1) an explicit expected type at the call site (e.g. the declaration `int(~identity(100))`), or (2) the static type of the argument passed to the generic parameter.
- Each distinct concrete type gets its own monomorphized copy of the body; the type substituted for `T` must be compatible under `.ko`'s ordinary assignment rules, with no implicit conversions beyond the defined ones.
- The return value must have a type compatible with the inferred `T`; failing to infer `T` unambiguously is a compile-time type error.
- Status: SPEC Section XV records generics as **not implemented** in the current compiler - the rules above are the target design for `semantic/type_checker.zig`, not behavior runnable today.

### Responsible Functions in src (Target)

- `src/semantic/type_checker.zig` (target): infers `T` from call context/arguments, monomorphizes the body per concrete type, checks the return type. This file does not exist yet in the implemented target tree.

### Errors That Can Occur

- Compile-time type errors: `T` cannot be inferred, or the return type is incompatible with `T` (target; `@girc` syntax is not currently handled as generics by the compiler).

## Walkthrough: `safe_divide(100, 0)` Catching Inside the Body

```ko
safe_divide(int~dividend, int~divisor) [
    int(dividend / divisor)~result
    <return>(result)

    <catch>(`DivideByZeroError`) [
        <printf>^("Division by zero error!\n")
        <return>(0)
    ]
]

int(~safe_divide(100, 0))~calc_test
<printf>^("Safe division check: {calc_test}\n")
```

1. **Register:** executing the `safe_divide` declaration stores `Function{params: [dividend, divisor], body, catch_stmts: [DivideByZeroError -> catch body], closure_scope: global}` into the global scope. The body has not run.
2. **Call:** the call `int(~safe_divide(100, 0))~calc_test` in main - the name lookup finds the `Function`, the argument-count check passes (2 = 2), arguments are evaluated in main's scope to `100`, `0`.
3. **Frame creation:** the new scope's parent is the closure scope (global); `dividend=100`, `divisor=0` are bound; main's state (`current_scope`, returned/error flags, `current_function`) is saved, then the body runs.
4. **Error raised:** `dividend / divisor` goes through `Value.div` (`src/value.zig:248`), meets a zero denominator -> `error.DivideByZero`; the `result` declaration statement stops, and the body loop in `callUserFunction` stops because `has_error` is set.
5. **Scan the function's catches:** the error is normalized to the `DivideByZeroError` type (via `zigErrorToKoType`) and matched in order against the function's own `catch_stmts` - it matches the first catch: error state is cleared, the catch body runs: it prints "Division by zero error!" and `<return>(0)` sets `return_value=0`.
6. **Return:** the call's scope is `deinit`ed/destroyed, main's state is restored, result `0` reaches the `int(...)~calc_test` declaration; the final printed line is `Safe division check: 0`.

On the normal path `safe_divide(100, 2)`: step 4 computes `50`, `<return>(result)` wins, and no catch is scanned because there is no error. The written order "<return> placed before <catch>" does not disable the catch - catches are stored separately in the `Function` at registration and scanned only when the body ends in an error state.

## Function-Error Summary Table

| Error | Triggered by | Main origin |
|-------|--------------|-------------|
| `ArgumentError` | Wrong argument count for a function/method call (checked before arguments are evaluated) | `callUserFunction`/`callUserFunctionValues` (`src/vm_value_ops.zig:543/617`) |
| `CallError` | Calling a non-function value, or calling a method on a non-instance | `evaluateCall` (`src/vm_value_ops.zig:691`) |
| `MemberError` | Field/method does not exist on the instance | `evaluateCall`, `evaluateMemberAccess` (935) |
| `TypeError` | Argument/parameter type mismatch at use; using a no-`<return>` function's `null` result; reading an unassigned variable in the body | `else` branches in `src/value.zig`; `evaluateIdentifier` (100) |
| `NameError` / `UndefinedFunction` | Calling an unregistered name, reading a nonexistent variable | `evaluateCall`/`evaluateIdentifier` -> `zigErrorToKoType` (1246) |
| `UnknownSystemTag` | Using an unsupported `<tag>` (not a function error, listed to distinguish it) | `evaluateSystemTag` (1050) |
| `ImportError` | An imported module fails to load/run | `callBuiltin` (1155) on the current route |
| Errors raised by the body itself (e.g. `DivideByZeroError`) | An error in the body with no timely `<return>` | Scanning the function's `catch_stmts` in `callUserFunction`; unmatched errors propagate to the call point under the scope rules in SPEC Section IX |

## Responsible src Functions by Task (Summary)

| Task | Current function in `src/` | Target in the project tree |
|------|----------------------------|----------------------------|
| Parsing function declarations, parameters, bodies | `parseFuncDecl` (`src/parser.zig:501`) | `src/frontend/parser.zig` |
| Parsing class/method declarations, instance creation | `parseClassDecl` (729), `parseClassInstantiation` (375) | `src/frontend/parser.zig`, `src/semantic/resolver.zig` |
| Parsing call expressions `~f(...)`, `$o~f(...)` | `parsePrimaryExpr` (1258) | `src/frontend/parser.zig` |
| Registering functions/classes into scope (current execution layer) | `.func_decl`/`.class_decl` handling in `src/vm.zig` | `src/semantic/resolver.zig`, `src/semantic/symbol_table.zig` |
| Argument-count checks, argument evaluation, call-scope creation | `callUserFunction` (543), `callUserFunctionValues` (617) in `src/vm_value_ops.zig` | `src/backend/codegen.zig`, `src/semantic/type_checker.zig` |
| Body execution, `<return>`, scanning the function's `<catch>`, state restoration | `callUserFunction` (543) | `src/backend/codegen.zig`, `src/runtime/dispatch.zig` |
| Method calls, member access | `evaluateCall` (691), `evaluateMemberAccess` (935), `instantiateClassByName` (519) | `src/backend/codegen.zig`, `src/runtime/dispatch.zig` |
| Builtins and module functions | `callBuiltin` (1155) | `src/runtime/builtins.zig`, `src/import_subsystem/loader.zig` |
| Mapping Zig errors -> `.ko` error names for `<catch>` | `zigErrorToKoType` (1246) | `src/runtime/dispatch.zig` |
| Scope/`Function` variable lifetime | `Scope.init/deinit`, `Function.deinit` (`src/value.zig:429/478`) | `src/core/value.zig`, `src/semantic/symbol_table.zig` |

## Checklist for Adding/Changing a Function

1. Write the declaration in the syntax of the Definition section (in SECTION B); if you change a signature (parameters), sweep every call site - a wrong count is a runtime `ArgumentError` in the current version, and the target must catch it in `semantic/type_checker.zig`.
2. Parser changes go in `parseFuncDecl` (`src/parser.zig:501`); a new parameter/type kind also needs TYPE.md (that type) and SPEC III.2/XII.
3. For a reusable side effect/computation, package it as a function instead of repeating a `[ ]` block; when the caller needs the result, use an explicit `<return>` - falling off the body returns `null` as described.
4. Catchable in-function errors: put `<catch>(...)` in the body (scanned first at `callUserFunction`); errors not caught in the function propagate to the call point under the scope rules in SPEC Section IX.
5. Add tests: the normal case, wrong argument counts, argument type mismatches, falling off the body without `<return>`, minimal recursion, catching errors with an in-function catch (the `safe_divide` pattern) - in `testing/test_spec_new.zig` and the `testing/test_harness.zig` smoke tests.