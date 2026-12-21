# Memory in .ko - Detail

Detailed companion to `SPECIFICATION.md` Sections IV.5 (low-level `<memory>` operations), IV.7.2 (memory management strategy) and XVII.4.3 (ownership rules). This is the **target design** for the `.ko` memory system (not yet fully implemented): every rule below is the design standard for implementing and testing against, including points SPEC leaves open, which are decided explicitly in this file (**design decisions**). Overall file organization in `file-organization.md`; the type system in `TYPE.md`; functions in `FUNC.md`. The filename carries the `-ko` suffix to distinguish it from `MEMORY.md` at the repository root (agent session notes, unrelated to the language).

## Overview: The Two `<memory>` Operations

| Operation | Syntax | Statement/expression kind | Result |
|-----------|--------|---------------------------|--------|
| Take a cell address | `<memory>^<lvalue>` | Expression (usable in declarations, `<printf>` interpolation; standing alone as a statement its result is discarded) | `int` - the handle of the cell holding the lvalue |
| Free | `<memory>dete(<lvalue>)` | Statement, no return value | Frees the lvalue's content and **destroys the lvalue entirely** - the variable/element/field disappears, with no value attached to it anymore, not even `null` or `none` |

- `<memory>` is a **system tag**, not a user function: it cannot be redeclared, cannot be passed as a function-type argument, and has no `~memory(...)` call form.
- Both operations take an **lvalue** (a path to an existing memory cell), never an arbitrary expression - see Valid Lvalues.

### Minimal Example (per SPEC IV.5)

```ko
int(0)~h
<memory>^h              | take the address of h's cell
<memory>dete(h)         | free h's cell; h disappears entirely

int(999)~temp_data
<printf>^("Memory address: {<memory>^temp_data}\n")
<memory>dete(temp_data)
```

## The Memory Cell Model

**Design decision:** runtime memory is modeled as **memory cells** with stable identity:

- Every **living lvalue** owns exactly one cell: a top-level or local variable declaration, each tuple/list element, each dict value (by key), each class-instance field. A cell exists from when the lvalue is created (declaration, element insertion, first key assignment, instance creation) until the lvalue is destroyed (leaving scope, being overwritten by whole-variable assignment, its key being removed from a dict), or is explicitly destroyed by `<memory>dete(...)` (see Freeing).
- A cell holds the **current content** of the lvalue: a `.ko` value (including `null` when unassigned, and `none`). Owned-type content (`string`, `bytes`, list, dict, instance) lives in separate heap blocks owned by the cell - the cell is their sole owner (ownership rules in XVII.4.3).
- **Distinguishing `null` from "destroyed":** a `null` variable still exists (cell present, name present in scope, just no content yet), so it can be assigned again via `<now>`/`<input>`. A variable hit by `dete` **no longer exists**: its name is removed from scope, its cell is destroyed, and no value is attached to it anymore - not `null`, not `none`, not zero, not an empty string. Every later access through that name/path behaves as toward something never declared.
- `<memory>^<lvalue>` returns the cell's **handle**: an `int` (i64) identifying the cell. Handles:
  - are greater than 0 for every living cell; `0` is an invalid handle, never issued;
  - are **stable** while the lvalue exists - overwriting content via `<now>`/`<input>` does **not** change the cell's handle, it only replaces the content inside; this rule applies **within the owning scope**: when content crosses a scope boundary by value (ordinary parameters, index reads, return values, bare-field snapshots) a fresh **auxiliary variable** is created in the destination scope with its own cell - a different address from the origin cell (see Reference `$` below).
  - are unique among living cells at any moment; after a cell is destroyed its number may be reused for a new cell but with a different **generation**, so an old handle never equals a later cell's handle;
  - carry meaning only for equality/inequality. The absolute numeric value is implementation-defined (independent of declaration order), and arithmetic/ordering on handles, though syntactically `int`-typed, has no guaranteed semantics.
- A handle is **not a pointer**: the language has no dereference operator, so memory cannot be read/written through a handle. Handles serve only identity observation, logging, equality checks and lifetime cross-checks.
- Optimization is allowed: the compiler may keep a local variable that is never addressed in native registers/stack slots and create no real heap cell, as long as every observation through `<memory>` (when the variable is addressed or freed) matches this model.

### Valid Lvalues for `<memory>`

- Variable name: `<memory>^x`, `<memory>dete(x)`.
- Index paths: `<memory>^matrix<1<0>>`, `<memory>dete(records<0>{'id'})` - every path component must currently exist (key present/index in range); passing through a `null` link is `TypeError`.
- Instance field: `<memory>^$obj~hp` - `$` at the head of a member path is **mandatory** (unlike plain variable names, where `$` is optional); freeing through this path destroys the field in the instance itself (the field is gone entirely; later access is `MemberError`, getting the field back requires a new instance). The `$obj~hp` path always references the instance's real field cell from any scope (ordinary function, another class's method, main) - see Reference `$` below. Only the bare field name inside a method body is the call scope's snapshot binding (see FUNC.md).
- **Invalid** (compile-time `TypeError`): a non-lvalue operand - a literal (`<memory>^100`), an expression result (`<memory>^(a+b)`, a `~f()` call result), or a path rooted at an undeclared name. For `<memory>dete(...)`, missing parentheses or using it as a value expression is likewise a syntax error.

### Handle Example

```ko
int(10)~x
int(<memory>^x)~ax
int(<memory>^x)~ax2
<if>(ax == ax2) [ <printf>^("same cell\n") ]
<now>(20)>x
int(<memory>^x)~ax3              | ax3 == ax (handle unchanged by content overwrite)
((1, 2), (3, 4))~matrix
int(<memory>^matrix<1<0>>)~cell | cell of element 0 in sub-sequence 1
<printf>^("ax={ax} cell={cell}\n")
```

## Reference `$`: Optional for Ordinary Variables, Mandatory for Modules/Instances

**Design decision (revised version):** `$` is a symbol that **references a variable's memory cell**. It can be used for every variable, but how mandatory it is differs by target kind:

| Reference target | The `$` sign | Example |
|------------------|--------------|---------|
| Ordinary variable (`int`, `string`, list, dict...) | **Optional** - `$x` and `x` point at the same cell; dropping `$` still reads/writes/frees/addresses normally | `<now>(5)>$x` is equivalent to `<now>(5)>x`; `<memory>^$x` is equivalent to `<memory>^x` |
| Module-holding variable (binding from `@import`) | **Mandatory** at module-reference positions | `@import($Random)~random`; `int(<$random>(1, 100))~v` |
| Class object (instance) | **Mandatory** at the head of a member path | `int($m1~hp)~hp`; `<now>(90)>$m1~hp` |
| Function reference parameter | **Mandatory in the parameter declaration** (the pass-by-reference marker) | `test($a, $b) [ ... ]` - no data type attached |

- `$` only selects a path to an existing cell: it allocates no new cell, creates no auxiliary variable, and clones no content when the path is used as a write target (`<now>`), a free target (`<memory>dete`) or an address operand (`^`). Reading a value through `$` in an expression still returns a clone of the content at read time for use in computation (like an index read); "directness" lies in the target cell's identity.
- **`<now>` without `$` still writes straight through:** a bare-name target and a `$name` target alike write straight through the existing target cell's address (mechanism in Allocation Sources below), with no auxiliary variable holding intermediate data, handle unchanged. Having `$` or not before the target name does not change the write destination for ordinary variables; a nonexistent/dete'd target is `NameError` with or without `$`.
- Only members the current scope may access under `@private` can be edited (SPEC Section VIII). `$` is also not a free pointer: no address arithmetic, no paths to arbitrary cells, and a `$` reference cannot be stored into a variable for later use (there is no reference type in TYPE.md) - every edit rewrites the `$obj~field` path in place.

### Reference Parameters `$a`, `$b` in Functions

- **Syntax:** a parameter is written `$<name>` with **no attached `<type>~`**, e.g. `test($a, $b) [ ... ]`; mixing with ordinary parameters works (`f(int~n, $a, $b)`), and `$` in the signature is mandatory to mark pass-by-reference.
- **Cell binding at the call:** the argument for a `$` parameter must be an existing lvalue path (variable, element, field, `$...` path). Writing `$` before an ordinary variable name at the call is optional - `~test($x, $y)` and `~test(x, y)` both bind to the cells of `x`, `y`; an instance/module-headed path follows the table above. A non-lvalue argument (literal, expression, call result) is `TypeError`.
- **Inside the body:** `$a` and `a` name the same bound origin cell. Reading `$a` takes the current content; `<now>(<value>)>$a` (or `>a`) writes the new content straight into the origin cell - old content freed inside the cell, new content installed, handle unchanged, durable after the function returns. `$a` cannot be "reseated": there is no way to rebind the parameter name to a different cell, only to replace the content of the bound cell.
- **No attached type:** `$a`'s type is the bound cell's current type at that call (different calls may bind different types; `$a` and `$b` are type-independent). Two `$` parameters bound to one cell (`~test($x, $x)`) are the same cell during the call - writing through `$a` is immediately visible through `$b`.
- The `$param` binding lives only for the call and does not own the origin cell; if the origin cell is destroyed mid-call (deted/whole-variable-replaced in its owning scope), further access through `$param` is `NameError` (variable) or the corresponding path error. Return values still clone out to the call site as with ordinary parameters.

```ko
test($a, $b) [
    int($a)~tmp
    <now>($b)>$a
    <now>(tmp)>$b
]

int(1)~x
int(2)~y
~test($x, $y)        | x=2, y=1 right at the call scope, no <return> needed
```

### Auxiliary Variables Across Scope Boundaries: Address Changes on Pass-by-Value

**Design decision:** when a variable enters another scope **by value** (or its value is produced/transformed for use in another scope), the system creates an **auxiliary variable** replacing it in the destination scope - the auxiliary variable has its own cell, so its **address (`<memory>^`) differs from the origin variable's address**, even though the cloned content is identical. These routes all create auxiliary variables:

- **Ordinary parameters** `<type>~<name>`: the argument is evaluated at the call site then cloned into the parameter itself in the callee scope; every `<now>`/`dete` on the parameter affects only the auxiliary variable.
- **Expression temporaries:** index/bare-field reads, operation results and call results all produce values in their own temporary cells. Assignment by a fresh declaration makes the new variable its own target cell; assignment by `<now>` into an existing variable installs the content into the target's existing cell (target address unchanged) and the temporary cell is freed. Reassignment by `<expr>&=x` differs: the result cell replaces `x`'s old cell wholesale, so the address follows the result cell (see example).
- **Bare-field snapshots** in method bodies: the bare field name is the call's auxiliary variable, so `<memory>^hp` (bare name) differs from `<memory>^$instance~hp` (the real field cell).

Conversely, these routes **keep the origin cell's address**: `<now>` within the owning scope (with or without `$`), `$...` reference parameters, and `$instance~field` paths.

```ko
show_addr(int~v) [
    int(<memory>^v)~addr_inside
    <return>(addr_inside)
]

show_addr_ref($v) [
    int(<memory>^$v)~addr_inside
    <return>(addr_inside)
]

int(42)~x
int(<memory>^x)~addr_outside
int(~show_addr(x))~addr_in_value
int(~show_addr_ref($x))~addr_in_ref

<if>(addr_in_value == addr_outside) [
    <printf>^("ordinary parameter: same address\n")
] <else> [
    <printf>^("ordinary parameter: different address (auxiliary variable)\n")
]
<if>(addr_in_ref == addr_outside) [
    <printf>^("$ parameter: same address\n")
] <else> [
    <printf>^("$ parameter: different address\n")
]
```

Consequence for values: the by-value version must `<return>` so the caller receives the new value to **replace the variable** with `&=` (not copy it back with `<now>`), while the reference version edits the origin cell directly and needs no `<return>`:

```ko
set99(int~v) [
    <now>(99)>v
    <return>(v)              | by value: must return, the caller gets the new value only this way
]
set99_ref($v) [
    <now>(99)>$v             | by reference: no return needed, the origin cell was edited directly
]

int(42)~x
int(<memory>^x)~addr_before_x
~set99(x)                    | discarding the return value -> x still 42 (only the auxiliary variable was edited, then destroyed)
<printf>^("after set99: x={x}\n")
~set99(x)&=x                  | replace variable x with the result cell: x=99 and x's cell address follows
int(<memory>^x)~addr_after_x
<if>(addr_before_x == addr_after_x) [
    <printf>^("x's address unchanged\n")
] <else> [
    <printf>^("x's address changed (&= replaced the variable)\n")
]
~set99_ref($x)               | no return value needed, writes the origin cell straight through (address unchanged)
<printf>^("after set99_ref: x={x}\n")
```

**Note on `<now>` in this example:** `<now>(~set99(x))>x` is **not a syntax error** - it is valid as any in-place write - but it is **wrong logic** for the purpose here: it only copies the auxiliary result's content into `x`'s old memory cell (address unchanged), defeating the variable replacement this example demonstrates. To have the return value **replace the variable wholesale** (address follows the result cell), use `~set99(x)&=x`: `&=` destroys `x`'s old cell and binds the name `x` to the result cell. `set99_ref($x)` is the third route: needs neither return nor `&=` - it edits the origin cell straight through a reference, address kept.

### Instances and Modules: Where `$` Is Mandatory

- **Instance:** `$<instance>~<member>` - resolve the instance by name through the scope chain (global, parameter, field...), missing is `NameError`, missing member is `MemberError`. `<now>(...)>$obj~field`, `<memory>dete($obj~field)` and `<memory>^$obj~field` all act straight on the instance's real field cell from any scope with access rights, and `<memory>^$obj~field` yields the same handle in every scope naming the same instance+field. Distinguish: the bare field name inside a method body is still the call scope's snapshot binding (see FUNC.md); only a `$...` path goes straight to the origin cell.
- **Module:** `$` is mandatory before the module name in `@import($Module)~<alias>` (missing `$` is an error - SPEC VII.1) and in `<$<alias>>(<arguments>)` calls; the bare form `<random>(...)` is not a module call.
- **Instance destroyed mid-flight:** if the variable owning an instance is deted/overwritten/leaves scope while another call still holds a reference to it, every subsequent `$` access through that reference is `MemberError` (instance destroyed); a stored `int` handle is just a now-invalid number.

```ko
heal($target) [
    <now>($target~hp + 20)>$target~hp
]

~Monster~m1
~heal($m1)           | m1's hp field increases directly, durable after heal returns
<memory>dete($m1~hp)  | destroys the real hp field in m1 right from the calling scope
```

## Three Separate Memory Domains

The system's three kinds of memory do **not** share one default allocator; they meet only at blocks whose ownership has been explicitly transferred:

| Domain | Lives where | Allocated by | Lifetime |
|--------|-------------|--------------|----------|
| Compiler memory | The compile-time process | Arena for the parsing phase (AST, tokens, derived temporaries) and GPA for long-lived compiler structures (IR, pass tables) | The arena is freed in bulk when compilation of each unit finishes; compiler structures end with the compilation process. Never becomes a `.ko` value |
| Running `.ko` program memory | The generated binary's process | The runtime cell store (`runtime/memory.zig`) through the `ko_rt_*` calls generated code emits | Per the cell lifetimes below: leaving scope, overwriting, `dete`, temporaries expiring, process end |
| Native module memory | The same program process, inside the loaded library | The module's own allocator created at init for its internal state | Module internals live to process end; **values returned across the ABI** must be allocated with the runtime allocator (the `KoRuntimeApi` table) and belong to the runtime domain from then on |

Direct answers to the ownership questions:

- **Where is an object allocated?** `.ko` objects/values are always allocated in the runtime domain by deliberate calls from generated code (`ko_rt_alloc_*`, `ko_rt_make_list`, ...) into the cell store. Compiler structures (AST/IR/tables) never become program values - they are destroyed when compilation finishes.
- **Who owns an object?** Exactly one cell is the sole owner of each content block (Allocation Sources below): the runtime-domain variable/element/field cell. For modules, internally-owned objects are visible only through the declared instance header; values already returned belong to the program-side cell and are freed by the runtime.
- **When is it freed?** At exactly four points: leaving the owning scope, content-replacing overwrites (`<now>`/`<input>`/rebinding), explicit `<memory>dete` destruction, and a temporary's statement lifetime ending; at process end the runtime sweeps whatever remains after the main flow ends.
- **How is a reference represented?** In native code, a `$...`/index-path reference is a **pointer to a `KoValue` cell** in the runtime cell store; the user-visible handle through `<memory>^` is a cell-identity + generation pair resolvable to exactly that cell. A cell pointer lives only within the statement resolving the path (see Ownership in ABI.md).
- **Deep or shallow clone?** **Deep** clone at every auxiliary-variable boundary (recursive copying of strings/bytes/containers/instances with fresh child cells). The only shallow copy is the cell pointer itself when passing through `$`/`$...` parameters - it copies no content, only points at the same cell. A list's buffer holds cell identifiers (not values), so shifting elements on removal does not shallow-copy their contents.
- **How are dangling pointers avoided?** Three layers: (1) users never hold a raw pointer - a handle is an integer invalidated by generation when its cell dies; (2) path resolution always starts from a living root cell and the cell store validates aliveness/generation match before handing out a pointer (always checked in debug builds, and release builds never access a destroyed cell because paths start from living roots); (3) single ownership plus `dete` making the variable **disappear** (Freeing below) turns use-after-free into `NameError`/`MemberError` at the naming layer instead of touching freed memory.
- **Errors mid-construction?** Allocation/object-building sequences use `errdefer`-style rollback at the generated-code/runtime layer: an error at any step frees everything partially built, the destination keeps its old content (overwrite) or is not created (declaration/new instance), and the error status travels to the landing pad via `KoStatus` - no half-built object is ever visible to the program.

## Allocation Sources and Ownership

All owned content is allocated through explicit runtime allocators and belongs to exactly one cell. The table below lists where content is born and when it is automatically freed (apart from explicit `dete` freeing):

| Allocation source | Content created | Automatic end |
|-------------------|-----------------|---------------|
| Declaration `string("<literal>")~x` | An owned copy of the literal (source literals are never freed) | `x`'s cell destroyed/overwritten, or `dete(x)` |
| Declaration `bytes(n)~buf` | A buffer **zero-filled** with n bytes (**design decision** - a fresh buffer never contains stale data from used memory) | As above |
| `bytes(<encode(...)>^(...))` | A buffer holding exactly the encoded bytes | As above |
| Tuple/list literal | A containing cell for the sequence itself and a separate cell per element; nested elements own their blocks recursively | The containing variable's cell destroyed/overwritten/`dete` (recursive free) |
| Dict literal `(k{v}, ...)` | A containing cell for the dict, a key cell and a value cell per entry | As above; overwriting a key does not delete the entry |
| `<str1> + <str2>`, `<list1> + <list2>` | **New** content (concatenation); both operands unchanged | The result's target variable |
| Index/field read `v<i>`, `$o~f` | A **clone** of the content at the target cell (TYPE.md) | The expression temporary at statement end |
| Ordinary function arguments, return values | Cloned into the **auxiliary parameter variable's** cell in the callee scope (different address from the argument cell at the call site) / cloned out to the target cell at the call site (FUNC.md); `$...` parameters are the exception - bound straight to the origin cell, no clone | The auxiliary variable ends when the call ends; the target cell follows its own lifetime |
| `<input>` into a target variable | New content parsed from the read line, replacing the old content | The target cell (old content freed as soon as replacement succeeds) |
| Instance creation `~Class~obj` | The instance's containing cell and one cell per field | The instance variable's cell destroyed/overwritten/`dete` |

### Ownership Transfer Rules

- **Single owner:** every content block has exactly one owning cell at all times. Every boundary crossing (assignment into another scope, argument passing, returns, index reads, container insertion) must **clone** the content into a new cell and free any temporary - two lvalues never own the same block. Hence no user-visible dangling pointers exist. Each such boundary clone creates an auxiliary variable with its own cell (even when content is identical to the origin cell's), so `<memory>^` of the destination cell differs from `<memory>^` of the origin cell.
- **Slice (view) exception:** a list/tuple slice is the single deliberate exception to the single-owner/clone-at-boundaries rule above: the view descriptor owns no element cells and merely borrows the origin sequence backing (as in a Zig slice); the backing is kept alive by reference counting until the last view is destroyed. Details in `LIST.md`, Ownership section.
- **Safe overwriting (order):** `<now>(<new>)>x` **creates no new variable** - `x` must already exist, and `<now>` **writes straight through the address (cell) of `x`**: evaluate/parse the new value first, then free the old content right inside that cell and install the new content into the same cell, so `x`'s handle does not change. A `$` before the target name is optional here: `<now>(v)>$x` and `<now>(v)>x` both write straight into that same cell, with no auxiliary variable holding intermediate data (see Reference `$` above). `<input>` reading into `x` (form 2) likewise replaces content in the same cell. Errors during evaluation/parsing (e.g. `ParseError` from `<input>`) leave `x`'s old content intact. Self-assignment `<now>(x)>x` is a no-op, keeping handle and content. Targeting `<now>` at an undeclared name or one destroyed by `<memory>dete` is `NameError` - `<now>` never creates a replacement variable. Auxiliary variables are created only when a value crosses a scope boundary by value or becomes an expression temporary (Reference `$` below); `<now>` itself within the same scope creates no auxiliary variable.
- **Container insertion:** literal elements are evaluated then moved into their element cells; temporaries created during evaluation are freed right after the move completes. Adding a new dict entry (key not yet present) creates a fresh value cell; overwriting an existing key frees that entry's old content.

## Taking Addresses: `^`

### Syntax

- Canonical expression form: `<memory>^<lvalue>`; parentheses around the operand are also accepted: `<memory>^(<lvalue>)`.
- Standing alone as a statement (`<memory>^h` per SPEC IV.5) discards the result, equivalent to computing then destroying the temporary - no side effects beyond errors from path resolution.

### Execution Logic

- Resolve the path to the target cell and return its handle (type `int`). The lvalue's content is not read: addressing a currently-`null` variable is still valid and returns the handle of the content-less cell - like taking the address of an uninitialized variable. Conversely every operation reading the **value** of a `null` cell is `TypeError` (TYPE.md). A variable already destroyed by `dete` no longer exists to be addressed (`NameError`, see Errors below).
- Addressing the same lvalue twice yields equal handles while the cell lives.
- Addressing a container element does not copy the element: the handle is that of the real element cell inside the container, not of a read-out clone.

### Errors That Can Occur

- `NameError`: the path root is undeclared.
- `NameError` (same error): the path root once existed but was just destroyed by `<memory>dete` - the variable no longer exists.
- `TypeError` (compile time): the operand is not an lvalue.
- `TypeError` (runtime): an intermediate path link is currently `null`; an out-of-range index is `IndexError` and a missing key is `KeyError` (per the index-access rules in TYPE.md) right at the addressing statement.

## Explicit Freeing: `<memory>dete(...)`

### Syntax

- `<memory>dete(<lvalue>)` is always a standalone statement, unusable inside an expression, with no return value.
- The operand is understood as an **lvalue path**, not a handle value: storing a handle into an `int` variable then calling `dete` on that variable frees that variable's own cell (usually just an `int` cell), **not** the cell the handle points to. The language has no free-through-handle API.

### Execution Logic

1. Resolve the path to the target cell (path-resolution errors as in `^` above).
2. Free **recursively** all content owned by the cell: `string`/`bytes` buffers; for list/dict/instance, free each child element/field cell first, then the containing block. After this step the content is no longer reachable through that path - this is deterministic destruction, not a mark for later collection.
3. **Destroy the lvalue and its cell entirely:** a variable is removed from the current scope; a list/tuple element is removed from the sequence (later elements shift up one position, length drops by 1 - cells belong to elements, so their handles stay put despite the position change); a dict entry is deleted outright (key and value both gone); a field is removed from the instance. No placeholder remains - not `null`, not `none`. A previously stored handle becomes invalid: it is still an ordinary `int` inside its holding variable, but it never equals a later cell's handle (generation).
4. **No in-place reuse:** every access, `<now>(...)>name`, `<input>(name)`, or a second `^`/`dete` aimed at the just-destroyed path is `NameError` as for a never-declared variable (for destroyed elements/fields the corresponding error is `IndexError`/`KeyError`/`MemberError` after the element has shifted or vanished). To have the variable again, declare it afresh with an ordinary declaration (e.g. `string("new")~s`) - the name was released from scope, so redeclaring the same name is valid and creates a new variable with a new cell and handle. This differs entirely from `<now>` overwriting, which keeps the variable and only replaces content.

### Example

```ko
((1, 2), (3, 4))~matrix
<memory>dete(matrix<1>)
<printf>^("matrix={matrix}\n")       | matrix=((1, 2)) - the second element is entirely gone, the sequence has one element

bytes(8)~buf
<memory>dete(buf)
int(<len>^(buf))~n                     | NameError: buf no longer exists after dete
```

### Special Cases and Errors

- `dete` on a variable currently `null` but **still existing** (never had content): **`MemoryError`** (error newly defined in this document, catchable with `<catch>(`MemoryError`)`) - the cell has nothing to free. Distinguish from a variable **already dete'd**: that variable no longer exists, so a second `dete` (and every other access) is `NameError`, not `MemoryError`.
- `dete` on a variable holding `none`: `TypeError` (immutable content cannot be freed/reused).
- `dete` on cells of `int`/`freal`/`booling`/`byte`: valid - no auxiliary heap block needs reclaiming, and like every other type the only observable effect is the variable disappearing entirely from scope, not becoming `null`.
- Mid-iteration `dete` while traversing a container: the language has no iterator abstraction (loops use integer indices), so no iterator-invalidation error exists; a just-deted element is removed from the sequence and later elements shift up one position (no `null` placeholder is kept).

## Lifetimes and Automatic Reclamation

- **Leaving scope:** when a block ends (main, function/method bodies, each loop iteration's body, `<catch>` bodies), every cell declared in that block frees its content recursively then is destroyed; its handles cease to be valid and never reappear.
- **Overwriting:** every time a cell's content is replaced by a new value, the old content is freed exactly once (see the safe-overwriting rule in Allocation Sources).
- **Program end:** every living cell is freed when the process stops (including stops via uncaught runtime errors); the runtime leaves no memory behind for the OS to sweep up afterward.
- **No GC-style collection:** there is no threshold-triggered collector; reclamation is deterministic at the points above plus explicit `dete`. Leaks can only arise when a content block loses its reference without passing through those routes - the single-owner design above prevents this in rule-abiding `.ko` code.
- **Arena/GPA at the implementation layer (not exposed to the language):** the compile-time parsing phase uses a bulk-freed arena; long-lived runtime values use a GeneralPurposeAllocator with debug memory tagging for leak/double-free detection during development, per SPEC IV.7.2. `.ko` programmers cannot touch the compilation arena directly; `dete` affects only runtime cells/content.

## Full Lifecycle Example

```ko
[
    bytes(<encode(`UTF-8`)>^("Xin chào .ko\n"))~payload
    int(<memory>^payload)~addr_payload
    <printf>^("payload at cell {addr_payload}, length {<len>^(payload)} bytes\n")

    <memory>dete(payload)
    <printf>^("after dete: {payload}\n")

    <catch>(`NameError`) [
        <printf>^("payload no longer exists after dete\n")
    ]
]
```

First printed line: `payload at cell <handle>, length 13 bytes` (the string "Xin chào .ko" + LF has 13 UTF-8 bytes: `à` and `ò` are 2 bytes each). The second printed line **does not appear**: at `{payload}`, the variable `payload` has disappeared entirely, so reading that name raises `NameError` (as for a never-declared variable), the whole `<printf>` statement is cancelled by the atomicity principle (see PRINT.md), `NameError` is caught by the `<catch>` in the same main block, and the line "payload no longer exists after dete" is printed instead. The handle stored in `addr_payload` is now the invalid handle of a destroyed cell. `addr_payload`'s own cell is freed automatically when leaving the main block.

### Second `dete`: The Variable No Longer Exists

```ko
string("data")~s
<memory>dete(s)
<memory>dete(s)                         | NameError: s no longer exists (already dete'd on the line above)
```

```ko
[
    string("data")~s
    <memory>dete(s)
    <memory>dete(s)

    <catch>(`NameError`) [
        <printf>^("s disappeared entirely after the first dete\n")
    ]
    string("new data")~s              | fresh declaration of the same name (new cell) after catching the error
]
```

## Relations to Other System Tags

- `<len>^(<bytes/string/list/dict>)`: reads length only, changes no cell or content, frees nothing. Measuring the length of an already-dete'd lvalue reads a name that no longer exists -> `NameError`.
- `<encode(...)>^("<string>")`: creates **new content** in the target cell when used in a `bytes(...)` declaration (allocation sources table); the encoding operation itself does not modify the source string.
- `<now>(<value>)><name>`: writes straight through the address/cell of the **existing** target variable - replaces the content inside the cell under the safe-overwriting rule above, handle unchanged, creates no new variable and passes through no auxiliary data-holding variable (a `$` before the target name is optional - with or without `$` it writes straight through alike); the old content is freed exactly once even when the new value comes from the very cell being self-assigned (no-op). Assigning into an undeclared/already-dete'd variable is `NameError` - `<now>` neither resurrects nor creates a replacement variable.
- `<input>`: reads and parses fully before replacing the existing target's content (see INPUT.md); reading errors do not touch the old content. A form-2 target already dete'd is `NameError`; with a destroyed name, redeclare via form 3 (fresh declaration).
- `<enone>^(<name>)`: converts the cell to `none` - the cell still exists with its handle, but from then on it can neither be dete'd (`TypeError`) nor reassigned (TYPE.md).

## Memory Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| Syntax error | `^` operand is not an lvalue; `<memory>dete` missing parentheses/operand; using `dete` inside an expression | Compile time (no code runs) |
| `MemoryError` (**error newly defined in this document**) | `dete` on a cell currently `null` but whose variable still exists (no content to free; a second `dete` on an **already destroyed** variable is `NameError`, see the row below) | Runtime, catchable with `<catch>(`MemoryError`)` |
| `TypeError` | `dete` on a cell holding `none`; an intermediate path link currently `null`; a `^` operand that is not an lvalue (compile time) | Runtime/compile time |
| `IndexError` / `KeyError` | Index/key path resolution when taking an address or `dete`'ing | Runtime |
| `NameError` | Path root undeclared, **or root/target previously destroyed by `<memory>dete`** (the variable no longer exists in scope) | Runtime |
| `RangeError` | `bytes(n)` with negative n at content creation (TYPE.md) | Runtime |
| `OutOfMemory` | Any content allocation fails (oversized `bytes` buffer, concatenation, cloning during overwrite...) | Runtime |

**Design decision:** every memory error is an `int`/`TypeError`/`MemoryError`-family error catchable with `<catch>`, never a process crash - `dete` on a still-existing `null` cell is blocked with `MemoryError`, and a second `dete`/read on a destroyed variable is `NameError` right at name resolution - all before touching the allocator. Failed allocation leaves no half-built content behind: the target cell keeps its old content if any (the safe-overwriting principle).

## Responsible Functions/Files (Target Design)

| Target file | Responsibility | Designed functions/entry points |
|-------------|----------------|---------------------------------|
| `src/runtime/memory.zig` (**new proposed file**) | The runtime cell store: cell creation/destruction with generations, handle issuance, recursive content freeing for a path, cell-number reuse policy | `MemoryStore.allocSlot`, `MemoryStore.destroySlot`, `MemoryStore.addressOf(path)`, `MemoryStore.detePath(path)`, `freeContent(allocator, value)` |
| `src/core/value.zig` | Frees each `Value` variant's content (recursively for containers/instances), shared by `dete`, overwriting and scope exit; copies content when cloning | `Value.deinit`, `Value.clone`, `Value.freeContent` |
| `src/core/arena.zig` | The allocator layer: arena for compilation/parsing, GPA for long-lived runtime content, debug memory tagging | `RuntimeAllocator` helpers |
| `src/semantic/resolver.zig` | Statically checks that `^`/`dete` operands are valid lvalues; registers cells for every new declaration/element/field | `validateLvaluePath` |
| `src/backend/codegen.zig` | Emits code: creates/destroys cells at declarations and scope exits, calls `addressOf`/`detePath`, frees old content on overwrite | `emitMemoryAddress`, `emitDete`, `emitScopeCleanup` |
| `src/frontend/parser.zig` | Parses the two forms `<memory>^<lvalue>` and `<memory>dete(<lvalue>)` (including inside system-tag expressions) | `parseMemoryOpStmt` |

Current-state note (not the target standard): the current repository has only the frame of `<memory>` - the parser parses both forms at `parseMemoryOpStmt` (`src/parser.zig:818`) producing `MemoryOp{address|dete}` (`src/ast.zig:165`); the execution layer at `src/vm.zig:589` evaluates the operand expression then `deinit`s that result, the system-tag form at `evaluateSystemTag` (`src/vm_value_ops.zig:1101`) returns `0`, and the bytecode form at `src/vm.zig:1362` pushes the constant string `"0x7fff"` - all three are stubs issuing no real handle and freeing no target variable. This file's design replaces those stubs with a real cell store in `runtime/memory.zig`.

## Memory System Test Checklist

1. Handles: two `^` of the same lvalue are equal; content overwriting does not change the handle; distinct elements/fields have distinct handles; a destroyed cell's handle never reappears equal to the old handle (generation).
2. `dete` per type (`string`/`bytes`/list/dict/instance/`int`): after `dete`, re-access is `NameError` (variable), `KeyError` (just-deleted dict entry), `MemberError` (just-destroyed field) or the element shifted into that position (list/tuple), and atomic printing per PRINT.md leaves no partial line; remaining elements/fields are unaffected.
3. Second `dete`: two consecutive `dete` calls on the same name -> the second is `NameError` because the variable has disappeared, the process keeps running; redeclaring the same name creates a fresh cell (handle differs from the saved old handle).
4. Safe overwriting: an evaluation/parsing error in the new value leaves the old content intact; self-assignment is a no-op not changing the handle; failed allocation does not corrupt the target content.
5. Lifetimes: locals in functions/loops are freed on scope exit (verified recursively with debug-build allocator counters, no leaks after many recursive calls); `dete` inside a function body affects only that call's copy.
6. Non-lvalue operands (literals, expressions, call results) are rejected at compile time; paths through `null`/`KeyError`/`IndexError` raise the right error right at the `<memory>` statement.
7. Reference `$`: ordinary variables use `$` optionally (with or without it, `<now>` writes straight into the same cell, no auxiliary variable); modules and instances mandate `$`; typeless `$a`/`$b` parameters bind straight to the argument lvalue's cell so edits/deletions from inside a function affect the origin variable, while ordinary parameters still clone as in FUNC.md.
8. Auxiliary variables across scope boundaries: passing a variable into an ordinary parameter shows a different in-function address from the origin variable's address (checked with `<memory>^`), and editing the auxiliary variable does not edit the origin; `$...` parameters, `$instance~field` paths and in-place `<now>` keep the cell address.