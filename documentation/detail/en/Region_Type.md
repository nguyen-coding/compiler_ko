# Region_Type — Map of `@` Region Annotations in .ko

Detailed companion to `SPECIFICATION.en.md` Section II.2.1 (the `@` region-type annotation) and `SPEC_INDEX.md` (the ownership map between files). This file indexes every `@` occurring in the SPEC: each token has exactly one owner file that defines its semantics, and this file only assigns ownership, cross-checks, and points out where a token can be misused — it defines no new semantics. When a rule below and a token's owner file disagree, the owner file wins (the precedence rule in `SPEC_INDEX.md` Section 2).

## 1. Overview

### 1.1 Quick-Reference Table

| Token | Syntax form | Placed where | Owner file | SPEC |
|---|---|---|---|---|
| `@loop` | `@loop(<condition>) { ... }` | At the head of a while-loop region; the region contains exactly one `<for.f.while>` | `LOOP.md` | II.2.1, VI.2 |
| `@also` | `<for.f.while>@also [ <body> ]` | Suffix immediately after the `<for.f.while>` tag, before the body block `[ ]` | `LOOP.md` | II.2.1, VI.2 |
| `@private` | `@private [ <members> ]` | Inside the class body (`<Name> !class [ ... ]`) | `CLASS.md` | II.2.1, VIII |
| `@import` | `@import($<Module>)~<alias>` | SECTION A declaration position, outside every execution block | `IMPORT.md` | VII.1–VII.2 |
| `@girc` | `@girc(<T>[, <U>...])`, optional bound `@girc(<T>: <bound>)` | Immediately before a function/method declaration | `GENERICS.md` | XV |

### 1.2 General Nature of the `@` Sign

Per Section II.2.1, `@` is a **sigil denoting region/type role**:

- `@` is not a variable name: `@<name>` cannot be read, assigned, or passed as a value.
- `@` declares which kind of region or member a block belongs to — it is a **role annotation, not storage**; adding a new `@` role for other regions does not change the meaning already established.
- `@` does not by itself create a new access scope: the class `@private` region is a declaration-organization region, not an additional visibility boundary (`SCOPE.md`), and `@also` does not change execution semantics (`LOOP.md`).
- When execution order must be explicit, use ordinal numbers `{0}`, `{1}`, … per Section XIV of the SPECIFICATION; do not infer order from `@`.

## 2. `@loop` — the While-Loop Condition Region

**Syntax** (the while-region grammar in `LOOP.md`):

```text
while_stmt ::= "@loop(" expr ")" "{" "<for.f.while>" [ "@also" ] block "}"
block      ::= "[" stmt* "]"
```

**Example:**

```ko
@loop(hp > 0) {
<for.f.while>@also [
    <printf>^("Fighting...\n")
    <now>(hp - 10)>hp
]
}
```

**Execution logic:**

- The condition sits in `@loop`'s parentheses and is re-evaluated before every iteration, including the first — a condition false from the start means the body never runs; this is the truthiness of the condition expression per `TYPE.md`.
- The `@loop { ... }` region contains **exactly one** `<for.f.while>` (**design decision** in `LOOP.md`); the while form declares no loop variable of its own — variables used in the condition are existing variables of the enclosing scope, modified by `<now>` in the body.
- Read the tag name part by part: `for` is the base loop form carrying the initialization/step/bounds header `<for>(~x=<start>(<step>)&=<end>)`; `.f` selects the loop variant; `.while` is the sub-variant inside `f` that uses **only** the condition placed in `@loop` to decide whether to keep running or stop, carrying no initialization/step/bounds header of its own. The tag name must contain all three parts.
- The while-loop body is always a mandatory `[ ]` block, under the same body-block rule as the bounded `<for>` form.

**Related errors** (error table in `LOOP.md`):

- `<for.f.while>` standing outside an `@loop` region, a truncated `<for.f>` tag missing `.while`, one `@loop` region containing more than one while loop — all compile-time syntax errors (no code runs).
- A while condition that is a value without truthiness (e.g. a function, an error object) — runtime `TypeError`.

## 3. `@also` — Suffix Marking the Sequential Region

**Syntax and placement:** an optional suffix placed immediately after the `<for.f.while>` tag, before the body block `[ ]`. The two forms below are semantically identical:

```ko
@loop(hp > 0) {
<for.f.while>@also [
    <now>(hp - 10)>hp
]
}

@loop(hp > 0) {
<for.f.while> [
    <now>(hp - 10)>hp
]
}
```

**Logic:** `@also` marks the sequential region of the while loop; with or without `@also`, execution is sequential either way (**design decision** in `LOOP.md`) — `@also` is only a region annotation per II.2.1 and changes no semantics. `@also` is also not a mechanism for forcing execution order: for explicit order, number the statements `{0}`, `{1}`, … per Section XIV.

## 4. `@private` — the Class Member Region

**Syntax:** inside the class body `<Name> !class [ ... ]`, members are declared inside one or more `@private [ ... ]` blocks; the blocks merge into a single member set (**design decision** in `CLASS.md`). An empty class body `<Name> !class [ ]` is valid — its instances carry only the class identity.

```ko
Monster !class [
    @private [
        string("Dragon")~name
        int(100)~hp

        take_damage() [
            int(15)~damage
            <now>(hp - damage)>hp
            <return>(hp)
        ]
    ]
]
```

**Logic:**

- The `@private` region marks the class's **encapsulated members**: fields declared like ordinary variables `<type>(<initial value>)~<name>`, methods declared with ordinary function syntax in the same block.
- **Design decision:** `@private` does **not** block access via `$instance~<member>` from outside the class — the sample programs call `$p1~setup_player()` and read fields from `main` with members inside `@private`. It is a declaration-organization region marker, not an access barrier; actual access follows the `$`-path rule and the scope at the use point (`MEMORY-ko.md`, `SCOPE.md`).
- `@private` creates no new access scope (`SCOPE.md`): it adds no visibility boundary beyond the bare-field/snapshot rules settled in `CLASS.md`.

**Related errors:**

- A member declared directly under the class body, outside every `@private` block — compile-time syntax error (**design decision** in `CLASS.md`).
- Duplicate member names in the same class (field-field, method-method, or field-method) — compile-time syntax error.

## 5. `@import` — the Module-Loading Directive

**Syntax:**

```ko
@import($Random)~random
@import($Os)~os
@import($Website)~web
```

**Placement and binding:**

- `@import` may only appear in SECTION A (import declarations) of a file (**design decision** in `IMPORT.md`) — it is one of the three declaration kinds allowed outside every execution block (`SCOPE.md`, SPEC Section II.5).
- The `$` before the module name is **mandatory**: the bare form `@import(Random)~random` is a syntax error per SPEC VII.1. One file may import many modules, and the same module may be imported under several aliases (each alias is a separate binding pointing at a single load).
- The alias binding has **global scope**: visible from `main`, every function, and every class in the same file after the declaration; there is no accompanying scope suffix.
- The alias is a **special module binding**, not an ordinary variable: it cannot be reassigned by `<now>` or `&=`, cannot be released by `<memory>dete`, and cannot be passed as an ordinary argument — those are `TypeError` (`IMPORT.md`). Module calls go only through the `<$<alias>>(<args>)` tag head; the bare `<name>(...)` form is not a module call.

**Loading logic (summary; details in `IMPORT.md`):** `@import` is processed while compiling the program and downloads nothing from the network: (1) resolve the module name in the built-in standard library or the local module store via `module.json` — not found means `ImportError` with a hint to run the install command; (2) open the pre-compiled shared library and check `KO_ABI_VERSION` matches — a version mismatch is `ImportError`; (3) initialize the module via `ko_module_init` with the runtime table; (4) register the alias as a global binding.

**Related errors:**

- Missing `$` before the module name — compile-time syntax error (SPEC VII.1).
- Redeclaring an already-existing alias — `TypeError` at the semantic level (`IMPORT.md`).
- Module not found or ABI version mismatch — `ImportError` (code `E1018` in `STDERR.md`), with a hint to run the install command.

## 6. `@girc` — the Generic Type-Parameter Directive

**Syntax** (per `GENERICS.md`):

- Basic form: `@girc(<T>)` placed **immediately before** a function declaration; several type parameters in one clause: `@girc(<T>, <U>)` — each type parameter is inferred independently.
- Optional bound per type parameter after `:`: the closed type-set form `@girc(<T>: int|freal)`, the closed kind-group forms `@girc(<T>: scalar)` / `@girc(<T>: container)`, combinable in one clause. An unknown bound name or an empty set is an error at the `@girc` clause itself.
- In the signature and body, a type parameter may appear wherever a type name can (parameter `T~x`, local declaration `T(<expr>)~y`).
- Placing `@girc(...)` before a variable/class declaration, leaving it alone at end of file, or repeating a type-parameter name within one clause — all are compile errors.
- There is no explicit instantiation syntax at the call site (no `identity<int>(...)` form) in v1 — the concrete type comes only from inference.
- `@girc` applies only to ordinary functions and methods in classes; **a class has no type parameters of its own** — a generic method declares its own, inheriting none from the class.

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

**Logic:**

- `T` is a **type-level parameter**, not a runtime value: it is replaced by the concrete type at each call site under the settled target mechanism, **compile-time monomorphization** — each distinct concrete type set produces a separate, type-checked copy of the body.
- Infer `T` from two sources, which must agree: (1) the static type of the argument passed to the `T`-annotated parameter, and (2) the explicit expected type at the call site (e.g. the declaration `int(~identity(100))~number` expects `int`). Two arguments sharing one `T` with different concrete types, or an expected type disagreeing with the argument-inferred type, is a compile error.
- A type parameter with no inference source (it appears in no parameter and the call site has no expected type — including a `null`/`none` argument with no concrete type yet) fails compilation: no guessing.
- A bound is a **post-inference filter**: it does not help infer `T`, it only rejects an invalid inference result. A violation known statically at the call site is `SyntaxError [E0001]`; a violation surfacing only when the value materializes at runtime is runtime `TypeError [E1001]` inside the instantiation.
- With no bound, `T` accepts every runtime type the call site can infer — including user-defined class types, `list`, `dict`, `bytes`.

**Status:** `@girc` is a reserved future extension in SPEC Section XV and is **not implemented** — current `src/` only has a `girc` role frame in the parser and does not process it as generics (`GENERICS.md`, `FUNC.md`). The rules above are the target-design standard for implementation and conformance testing.

## 7. Distinguishing Easily Confused Pairs

- **`@also` ≠ ordinal `{n}`:** `@also` is only a region annotation and changes no semantics; to force explicit execution order, number the statements `{0}`, `{1}`, … (SPEC Section XIV).
- **`@private` ≠ access rights:** `@private` does not block reading/writing fields or calling methods via `$instance~member` from outside the class (`CLASS.md`, `SCOPE.md`); actual access follows the `$`-path rule and the scope at the use point (`MEMORY-ko.md`).
- **`@loop` ≠ the `<for>…` tag:** the plain `<for>` form usually carries a `~var=start(step)&=end` header and needs no `@loop`; only the while form must sit inside an `@loop(<condition>) { ... }` region with the full `<for.f.while>` tag.
- **`@import`/`@girc` are declaration-attached directives**, not regions wrapping a `[ ]` block: `@import` stands before the alias binding, `@girc` before a function declaration — unlike `@loop`/`@private`, which wrap a block.

## 8. `@` Tokens That Are Not .ko Syntax

The documentation also contains **Zig** builtins (only in current-state `src/` notes, e.g. `TYPE.md`): `@addWithOverflow`, `@subWithOverflow`, `@mulWithOverflow`, `@divTrunc`, `@rem`. These are operators of the Zig compiler implementing the program, **not `.ko` syntax** — they never appear in `.ko` code or SPEC examples. Likewise, any `@<name>` token absent from the quick-reference table must not be used in .ko examples.

## 9. Owner Files and Current Status

Detailed semantics and the responsible target files live in the corresponding section of each owner file; this file only cross-indexes:

| Token | Owner file (semantics defined there) | Main current-state note |
|---|---|---|
| `@loop`, `@also` | `LOOP.md` | The current parser reads only the single `for`/`while` tags; the full dotted tag `for.f.while` and locking the `@loop` region structure are target rules not yet locked in the current parser (`LOOP.md` current-state note) |
| `@private` | `CLASS.md` | Class-body syntax follows SECTION C of `SCOPE.md`; the decision that `@private` does not block access is the target standard in `CLASS.md` |
| `@import` | `IMPORT.md` | Global binding and SECTION A placement per `SCOPE.md`; native module loading is the contract in `ABI.md` |
| `@girc` | `GENERICS.md` | Not implemented in current `src/` (only a parser role frame exists) |

## 10. Rules for Adding a New `@` Token

1. Register the token in the quick-reference table with its owner file — detailed semantics are defined only in the owner file; this file adds one cross-reference row.
2. Update `SPECIFICATION.md` Section II.2.1 (the list of `@` roles) in the same edit, in both VI and EN.
3. State which of the three existing categories the new token belongs to: block-wrapping region (`@loop`, `@private`), declaration-attached directive (`@import`, `@girc`), or annotation suffix (`@also`); and settle whether it creates a new scope or access boundary.
4. Add a dedicated section for the token following Sections 2–6 (syntax, example, logic, related errors), plus a cross-reference row in Section 9.

---