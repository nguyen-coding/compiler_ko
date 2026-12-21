# Generics (`@girc`) - Detail

Detailed companion to `SPECIFICATION.md` Section XV (Generics - overview, not yet implemented). This is the **target design** for `.ko` generic functions/methods: every rule below is the implementation and testing standard, including the points SPEC Section XV leaves open (marked **design decisions**). Related files: calls and `$` parameters in `FUNC.md`; methods inside classes in `CLASS.md`; cells and cloning on argument passing in `MEMORY-ko.md`; the compile-error name for inference failures in `STDERR.md` (code `E0001`); the overall type system in `TYPE.md`.

## Overview

A generic function is a function declared with one or more **type parameters** through an `@girc(...)` clause placed right before the function declaration. A type parameter is not a runtime value: it is substituted with a concrete type at each call site (**compile-time monomorphization** - every distinct concrete type tuple produces its own separately type-checked function body), which is the settled target mechanism for this file even though SPEC XV also allows a single shared runtime-erased body. Generics apply to plain functions (SECTION B) and to methods inside classes; classes themselves take no type parameters (see `CLASS.md`). Current `src/` does not handle `@girc` as generics yet - the parser only has the `girc` role scaffolding (see Responsible Functions).

## Syntax

- Basic form: `@girc(<T>)` placed immediately before a function declaration; `T` is a type-parameter identifier (case-sensitive like ordinary identifiers), used in the signature in place of a concrete type name: `T~value`.
- Several type parameters in one clause: `@girc(T, U)` - each type parameter is inferred independently (**design decision**).
- An optional bound follows each type parameter after a `:` (see Type Bounds below): `@girc(T: int|freal)`, `@girc(T: scalar)`, `@girc(U: container)`, combinable in one clause as `@girc(T: int|freal, U: scalar)`.
- Inside the body, `T` may appear wherever a type name appears (a `T~x` parameter, a local `T(<expression>)~y` declaration) and is replaced by the concrete type per instantiation; `<return>` declares no return type syntactically - each instantiation return type is inferred from its `<return>` expressions as for ordinary functions.
- `@girc(...)` is a declaration prefix: placed before a variable/class declaration, or standing alone at end of file, it is a compile error; duplicate type-parameter names within one clause are a compile error too.
- **Design decision:** there is no explicit-instantiation syntax at call sites (no `identity<int>(...)` form) in v1 - concrete types arrive only through the inference in Execution Logic.

### Examples

```ko
@girc(T)
identity(T~value) [
    <return>(value)
]

@girc(T: scalar, U)
pick(T~first, U~second) [
    <return>(first)
]

int(~identity(100))~number          | T=int from the argument, number = 100
string(~identity("Phong"))~name     | T=string, a different instantiation
int(~pick(7, "x"))~chosen           | T=int (satisfies the scalar bound), U=string
```

## Execution Logic

Compiling one call to a generic function proceeds in these steps:

1. **Collect inference constraints:** the compiler considers every available inference source per type parameter - (1) the static type of the argument passed to a parameter annotated with that type parameter (`T~value` receiving an `int` gives `T=int`), and (2) an explicit expected type at the call site (the declaration `int(~identity(100))~number` expects `int`). The sources must agree: two arguments sharing one `T` with different concrete types, or an expected type disagreeing with the argument-inferred type, is a compile error.
2. **No inference, no guess:** a type parameter that appears in no parameter while the call site carries no expected type (for example a bare statement call `~identity(100)` assigning nowhere, where `T` appears only in `<return>`) has no inference source - compilation fails with a type error (see the error table), never a guess. A `null`/`none` argument likewise carries no concrete type to infer `T` from on its own.
3. **Check the bound:** once `T` is fixed, its bound (if any) applies as a filter - a statically known violation at the call site is a compile error, a violation surfacing only when the value materializes at run time is a run-time `TypeError` (see Type Bounds).
4. **Monomorphize:** look up the instantiation cache by the fixed concrete type tuple `(T, U, ...)`; on a miss, clone the body, substitute every `T`/`U` with its concrete type, and type-check the whole body for that instantiation (including all `<return>` expressions having mutually compatible types and matching the call-site expectation). On a hit, reuse the existing instantiation - two call sites with the same type tuple share one instantiation.
5. **Recursive generic calls:** the body calling itself with the already-fixed concrete types hits the instantiation currently being built (reuse, no unbounded cloning); calling itself with a different concrete type creates one more instantiation for that type. Because `.ko` v1 has no parameterized container type syntax (there is no `list(T)`), one instantiation can never spawn infinitely many new types, so this process always terminates.
6. **Run and observe types:** each instantiation runs as an ordinary precompiled function (by-value parameters create auxiliary cells/clones as in `FUNC.md`); `type(...)`/`<type>` read inside the body yields the concrete type name of the current instantiation, never the type-parameter name `T`.

## Type Bounds

- **No bound by default (settled decision):** a bare `@girc(T)` accepts every `.ko` runtime type the call site can infer - including user-defined class types, `list`, `dict`, `bytes`. An operation unsuitable for the concrete type (adding `T + T` still works when `T` infers to `string` because string concatenation exists, but an ordering comparison when `T` is a `dict` does not) fails by that concrete type ordinary rules within the instantiation.
- **Closed type-set bound:** `@girc(T: int|freal)` - after inference, `T` must belong to exactly the listed set; a name that is not a real type (unknown name, a misspelled `scalar`/`container`) is a compile error right at the `@girc` clause. An empty set (nothing after the `:`) is a syntax error too.
- **Closed kind-group bound:** `@girc(T: scalar)` / `@girc(T: container)` - only these two groups exist in v1. `scalar` covers the types holding no child cells (`int`, `freal`, `booling`, `byte`, `string`, `bytes`); `container` covers the types holding child cells or members (`list`/tuple, `dict`, every class/instance type). **Design decision:** no structural/interface bounds (no `T: has field hp`, no inheritance ranking) in v1.
- **A bound filters after inference; it is never an inference source (settled decision):** a bound cannot help infer `T` - the call site still needs at least one inference source from step 1; the bound only rejects invalid inference results. A violation known statically at the call site (concrete type known at compile time) is the compile error `SyntaxError [E0001]`; a violation surfacing only when the value materializes at run time (for example a dynamic value from a native module arriving through an untyped `KoValue` boundary) is a run-time `TypeError` with code `E1001` on entry to the instantiation.

## Ownership, `$` Parameters and Methods

- **By-value `T~x` parameters:** each instantiation receives arguments by value like ordinary parameters (auxiliary variable, own cell, content cloned - `MEMORY-ko.md`); `<now>` on a `T~x` inside the body edits only that call auxiliary variable.
- **`$x` reference parameters:** generics are allowed (**design decision**) - `@girc(T) swap($a, $b)` infers `T` from the established type of the origin cell at the call site for each `$` parameter; two `$` parameters sharing one type parameter must bind to origin cells of the same concrete type, a mismatch is a compile error. Writing through a `$` parameter inside the body still writes straight into the origin cell as with ordinary `$` parameters, under the instantiation fixed type.
- **Generic methods:** `@girc(...)` before a method declaration inside `@private` is valid (**design decision**); type parameters infer at the `$instance~method(...)` call site exactly as for plain functions, with the instance bound through the call context as for ordinary methods (see `CLASS.md`). The class itself still takes no type parameters of its own - a generic method declares its own type parameters and inherits none from the class.
- Field cloning/snapshotting on generic method entry is unchanged from ordinary methods; generics alter no ownership/address rule of `FUNC.md`/`MEMORY-ko.md` beyond fixing the parameter cells types per instantiation.

## Responsible Functions in src

- `src/parser.zig`: the `girc` role scaffolding already exists - the role list around line 1422 (`"also", "private", "public", "loop", "girc"`) and the `in_generic` flag (line 15, check around 1431); current function-body parsing in `parseFuncDecl` is where the `@girc` clause attaches -> target: `src/frontend/parser.zig` (reading the type-parameter list with bounds into the AST).
- `src/ast.zig`: target addition of a generic-clause field on the function/method node (`FuncDecl` carrying its type parameters + bounds) -> target: `src/frontend/ast.zig`.
- `src/semantic/resolver.zig` (target): registers the generic signature (template) separately from concrete instantiations; `src/semantic/type_checker.zig` (target, already named in SPEC XVI as the generics home): infers `T` from arguments/expected type, filters bounds, type-checks the body per instantiation.
- `src/backend/codegen.zig` (target): the instantiation cache keyed by concrete type tuple, emitting native code per copy; each instantiation IR is its own function in `IR.md` (a generic call lowers to a direct call to the fixed-type copy). None of these target files handles generics yet - current `src/` does not implement the feature (SPEC XV).

## Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| `SyntaxError [E0001]` cannot infer `T` | A type parameter appearing in no parameter while the call site has no expected type; every inference source absent | Compile time, no code runs |
| `SyntaxError [E0001]` conflicting inference | Two arguments for one `T` with different concrete types; expected type disagreeing with the argument-inferred type; two `$` parameters sharing `T` bound to differently-typed origin cells | Compile time, no code runs |
| `SyntaxError [E0001]` static bound violation / malformed bound | Inferred `T` outside the closed set or the `scalar`/`container` group; a bound naming an unknown type/kind; `@girc` misplaced (before a variable/class), duplicate type-parameter names | Compile time, no code runs |
| `SyntaxError [E0001]` incompatible return type | Within one instantiation, `<return>` expressions of differing types, or a return type mismatching the expectation that fixed `T` at the call site | Compile time, no code runs |
| `TypeError [E1001]` run-time bound violation | The concrete type surfaces only when the value materializes at run time (native-module boundary) and lies outside the bound | Runtime, catchable with `<catch>` |
| In-body errors per instantiation | Runtime errors of the body code (division by zero, out-of-range index...) after types are fixed - handled by the call-site scope rules like ordinary functions | Runtime, by enclosing scope of the call |

## Worked Example

```ko
@girc(T)
identity(T~value) [
    <return>(value)
]

@girc(T: scalar, U)
first_of(T~first, U~second) [
    <return>(first)
]

@girc(T)
either(T~a, T~b) [
    <return>(a)
]

Monster !class [
    @private [
        string("Dragon")~name

        @girc(T)
        store(T~value) [
            <return>(value)
        ]
    ]
]

int(~identity(100))~number
string(~identity("Phong"))~name
int(~first_of(7, "x"))~chosen
int(~either(1, 2))~pair_ok

[
    ~Monster~m1
    int($m1~store(42))~stored
    string(~first_of("a", "b"))~word
    int(~either(1, "x"))~pair_bad
]
```

Expected result: the first assignments succeed (`number=100`, `name="Phong"`, `chosen=7` with `T=int` satisfying the `scalar` bound and `U=string`, `pair_ok=1`); the generic method `store` inside the class runs through the same inference at the `$m1~store(42)` call site in the main block (`stored=42` in the no-error scenario); `word="a"` succeeds; the `pair_bad` line is a **compile error** (`SyntaxError [E0001]`, conflicting inference for `T`: the first argument fixes `int`, the second passes `string`) so the whole file fails to compile/run - deliberately shown as the one failing line of the example above.

## Known Limitations

- No explicit instantiation at call sites, no structural/interface bounds, and no parameterized container types (`list(T)`, `dict(K, V)`): per-element container work is written by hand with index loops inside the generic body.
- Classes take no type parameters and there is no generic supertype relationship between instantiations; the observable type of an instantiation is its fixed concrete type - no generic type exists at run time.
- Bounds filter only by the closed known type/kind names: no bound is ever inferred from how the body uses `T` in v1.

## Test Checklist

1. Inference: `T` from arguments alone, from the expected type alone (type parameter only in `<return>`), and from both agreeing; missing both sources and conflicting sources are all `E0001` compile errors.
2. Multiple type parameters and bounds: `@girc(T, U)` infers each independently; closed-set and `scalar`/`container` bounds accept exactly the settled domain and reject outside it statically; unknown/empty bound names and duplicate `T` names are compile errors.
3. Monomorphization: two call sites with different concrete types produce distinct instantiations (`type()` inside the body reads two different type names), two call sites with the same type tuple share one copy; same-type recursion reuses the current instantiation.
4. `$` and methods: a generic `$` parameter infers from the origin cell and rejects two differently-typed origins for one `T`; `@girc` on a method infers at `$obj~method(...)` call sites while the class itself keeps taking no type parameters.
5. Ownership unchanged: by-value parameters stay auxiliary clones, `$` parameters still write straight into origin cells; run-time errors inside one instantiation body follow the call-site scope rules like ordinary functions, and a run-time bound violation is a catchable `TypeError`.