# Data Types - Detail

Detailed companion to `SPECIFICATION.md` Section III (Data Type System) and Section XVII.4.2 (runtime representation). Each type below is described in the same pattern: **Concrete syntax - Examples - Mathematical logic - Responsible functions in src - Possible errors**. Function names follow the current `src/` in the repository; target paths follow the project tree in `file-organization.md` (in parentheses). Overall file organization in `file-organization.md`; this file covers data types only.

## How Explicitly SPEC Defines Types

The points SPEC does not yet state explicitly (string/bytes length limits, dict iteration order, the separate operations for byte/bytes/class instances) are decided explicitly right in each type's section in this file, because this is a design document for software not yet implemented; each such point begins with the bold label **Design decision**, so implementation and testing can check against it.

## Type `int`

### Syntax

- Declaration: `int(<integer expression>)~<name>` - the parentheses hold an expression, not only a numeric literal.
- Reassignment: `<now>(<expression>)~` is not used; reassignment uses `<now>(<expression>)><name>` as for every variable.
- Negative numbers are written with the unary `-` operator in front (e.g. `-5` inside an expression).
- Used as a list/tuple/string index (`<element><1>`) and as an integer dict key (`dic{1}`).

### Examples

```ko
int(100)~hp
int(7 / 2)~q              | q = 3 (truncating division)
int(-7 / 2)~nq            | nq = -3
<now>(hp - 10)>hp         | hp = 90
```

### Mathematical Logic

- Value domain: signed 64-bit integers, `-2^63 .. 2^63-1` (SPEC III.1).
- Binary operations on same-typed operands: `+`, `-`, `*` are overflow-checked; `/` is truncation-toward-zero division (`@divTrunc`): `7/2=3`, `-7/2=-3`; `%` is the remainder with the dividend's sign (`@rem`): `-7%2=-1`, `7%-2=1`.
- Ordering: `==`, `!=`, `<`, `>`, `<=`, `>=` compare only against another `int` (strict typing, no coercion to `freal`).
- Truthiness (in conditions): true when non-zero.
- Zig representation: `i64`.

### Responsible Functions in src

- `src/value.zig`: `Value.add` (line 181, `.int` branch using `@addWithOverflow`), `Value.sub` (212), `Value.mul` (230), `Value.div` (248, `@divTrunc`), `Value.rem` (265, `@rem`), `Value.less` (278), `Value.greater` (296), `Value.lessOrEqual` (314), `Value.greaterOrEqual` (332), `Value.equals` (129), `Value.toBool` (113, `.int` branch), `Value.clone` (350), `Value.deinit` (20) -> target: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateBinary` (128) and `binaryOp` (1147) dispatch every binary operation down to the functions above -> target: `src/backend/codegen.zig` (emits equivalent machine code).
- `src/lexer.zig`: `tokenize` (373) classifies integer literals; `src/parser.zig`: `parseVarDecl` (433), `parsePrimaryExpr` (1258), `parseAdditiveExpr` (1246), `parseMultiplicativeExpr` (1250) -> target: `src/frontend/`.

### Possible Errors

- `OverflowError`: `+`, `-`, `*` overflowing the 64-bit range (the `@addWithOverflow`/`@subWithOverflow`/`@mulWithOverflow` branches in `value.zig`).
- `DivideByZero` (caught in `.ko` with `<catch>(`DivideByZeroError`)` - error-name mapping via `zigErrorToKoType` at `src/vm_value_ops.zig:1246`): division or remainder by zero.
- `TypeError`: operations/comparisons/mixing with another type (every `else` branch in the functions above), including mixing `freal` and using an unassigned `int` (`null`).

## Type `freal`

### Syntax

- Declaration: `freal(<real expression>)~<name>`; decimal literals carry a decimal point (e.g. `3.14159`).
- Reassignment via `<now>(<expression>)><name>` as for every variable.

### Examples

```ko
freal(3.14159)~pi
freal(7.0 / 2)~half       | half = 3.5
freal(1.5 + 2.25)~sum     | sum = 3.75
```

### Mathematical Logic

- Value domain: IEEE double-precision floating point (SPEC III.1), Zig representation `f64` (a binary approximation of the mathematical real, not an exact infinite-precision real).
- `+`, `-`, `*`, `/` on two `freal`s: the result is `freal`; `/` alone is true division (`a / b` in code), so dividing by 0.0 yields IEEE infinity/NaN and does **not** raise `DivideByZero`.
- `%` does **not** apply to `freal`: `Value.rem` has only an `.int` branch; every other branch returns `TypeError`.
- Comparisons `==`, `!=`, `<`, `>`, `<=`, `>=` only against another `freal`, using direct floating-point comparison (no tolerance).
- Truthiness: true when non-zero `0.0`.

### Responsible Functions in src

- `src/value.zig`: the `.freal` branches in `Value.add` (181), `Value.sub` (212), `Value.mul` (230), `Value.div` (248), `Value.equals` (129), `Value.less` (278), `Value.greater` (296), `Value.lessOrEqual` (314), `Value.greaterOrEqual` (332), `Value.toBool` (113, `.freal` branch) -> target: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateBinary` (128), `binaryOp` (1147) -> target: `src/backend/codegen.zig`.
- `src/lexer.zig`: `tokenize` (373) classifies decimal literals; `src/parser.zig`: `parseVarDecl` (433), `parsePrimaryExpr` (1258) -> target: `src/frontend/`.

### Possible Errors

- `TypeError`: mixing `int` or another type in operations/comparisons; using `%` with a `freal` operand.
- No `OverflowError`/`DivideByZero` for `freal` (overflowing/division-by-zero results produce special IEEE values instead of errors).

## Type `string`

### Syntax

- Declaration: `string("<literal>")~<name>` (literal in double quotes; newline escape written `\n`).
- Concatenation: `<string> + <string>` yields a new string.
- Character access: `<string><<index>>` (per SPEC III.4, in the list/tuple/string group).
- Creation from encoding: `bytes(<encode(\`UTF-8\`)>^("<text>"))~<name>` (this is `bytes`, see the `bytes` section).

### Examples

```ko
string("Phong\n")~name
string("Xin chào ")~greet
<now>(greet + name)>greet      | concatenation with +
string(name<0>)~first          | first = "P" (element at index 0)
int(<len>^(name))~n            | string length
```

### Mathematical Logic

- Value domain: UTF-8 character strings - essentially byte sequences; concatenation is sequence addition (`a + b` becomes a new sequence), ordered left-to-right.
- `==`/`!=`: byte-wise equality (`std.mem.eql`). **Design decision:** ordering `<`, `>`, `<=`, `>=` on strings compare byte-wise unsigned from left to right (lexicographic); a shorter string sorts first when it is a prefix of the other.
- Length: `<len>` on a `string` returns the **byte** count.
- Access `<i>`: the element at byte position `i` (0-based) returns the 1-byte string at that position (the `.string` branch of `evaluateIndexAccess` copies exactly 1 byte `s[i..i+1]`) - consequently indices count bytes, and multi-byte UTF-8 characters are cut by byte. SPEC says only "the element at index i"; the byte-level detail is current code behavior.
- Truthiness: true when length > 0 (the empty string is falsy).
- Zig representation: owned `[]const u8` through an allocator; `clone` copies content, `deinit` frees.

### Responsible Functions in src

- `src/value.zig`: `Value.add` (181, `.string` branch concatenating via `allocPrint "{s}{s}"`), `Value.equals` (129, `.string` branch), `Value.toBool` (113, `.string` branch), `Value.clone` (350), `Value.deinit` (20), `Value.print` (63) and `Value.format` (54) -> target: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `unescape` (39, processes escapes like `\n` in literals), `evaluateLiteral` (68, builds string values), `evaluateIndexAccess` (971, `.string` branch), `applyIndexChain` (342, nested access), `printInterpolated` (469) and `printInterpolatedSegment` (154) for `<printf>` interpolation, `evaluateSystemTag` (1050) handling `<encode>`/`<len>` -> target: `src/runtime/interpolation.zig`, `src/runtime/builtins.zig`, `src/backend/codegen.zig`.
- `src/lexer.zig`: `tokenize` (373) classifies string literals; `src/parser.zig`: `parseVarDecl` (433), `parsePrimaryExpr` (1258), `parseEncodingOpStmt` (857), `parseLenOpStmt` (870) -> target: `src/frontend/`.

### Possible Errors

- `IndexError`: accessing `<i>` with `i` out of range (the `.string` branch of `evaluateIndexAccess` raises `IndexError`).
- `TypeError`: index is not `int`; concatenating a `string` with another type; index access on a value that is not list/tuple/string/dict; using an unassigned string (`null`).

## Type `booling`

### Syntax

- Declaration: `booling(\True\)~<name>` or `booling(\False\)~<name>` (true/false literals wrapped in backslashes).
- Logic: `&&` is AND, `%%` is OR (SPEC II.4); there is no separate NOT operator in SPEC's operator table.
- Used directly in `<if>`/`<elif>` conditions and through other types' truthiness.

### Examples

```ko
booling(\True\)~active
booling(\False\)~done
<if>(active && hp > 0) [ <printf>^("active\n") ]
```

### Mathematical Logic

- Value domain: exactly two elements {True, False} (SPEC III.1); Zig representation `bool`.
- `&&` is logical AND, `%%` is logical OR over two operands reduced to bool; `==`/`!=` compare true/false within the same type.
- `booling` truthiness is itself; other types follow `toBool`: `int` non-zero, `freal` non-zero `0.0`, non-empty `string`/`bytes`/`list`, `dict` count > 0, `byte` non-zero, `null`/`none` are false.

### Responsible Functions in src

- `src/value.zig`: `Value.toBool` (113, `.booling` branch returns directly), `Value.equals` (129, `.booling` branch) -> target: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateBinary` (128) handles `&&`/`%%` for conditions -> target: `src/backend/codegen.zig`.
- `src/lexer.zig`: `tokenize` (373) reads `\True\`/`\False\` literals into booling tokens; `src/parser.zig`: `parseAndExpr` (1207), `parseOrExpr` (1203), `parseVarDecl` (433) -> target: `src/frontend/`.

### Possible Errors

- `TypeError`: arithmetic (`+`, `-`, `*`, `/`, `%`) on `booling` (there is no `.booling` branch in `add`/`sub`/`mul`/`div`/`rem`); cross-type comparisons; truthiness of values with no `toBool` branch (functions/class instances).

## Type `byte`

### Syntax

- Declaration: `byte("<character>")~<name>` following the sample form `byte("A")~b_val` in SPEC III.1 (one binary data unit).
- **Design decision:** besides `byte("<character>")`, the form `byte(<int>)` is also valid when the value lies in 0..255; outside that range is `OverflowError`. Conversion between `byte` and `int` happens only through explicit declarations `int(<byte>)~x` / `byte(<int>)~x` - no implicit coercion.

### Examples

```ko
byte("A")~b_val        | one byte, the value of character 'A' is 65
booling(b_val != 0)~nz   | byte non-zero
```

### Mathematical Logic

- Value domain: one byte, i.e. the unsigned integer 0..255; Zig representation `u8` (SPEC XVII.4.2).
- `==`/`!=` against another `byte`: value equality. **Design decision:** ordering `<`, `>`, `<=`, `>=` between two `byte`s compares by value 0..255. Truthiness: true when non-zero.
- Arithmetic on `byte`: **design decision** - `byte` is an unsigned 8-bit integer: `+`, `-`, `*`, `/`, `%` between two `byte`s yield a `byte`, with the result checked to lie in 0..255 (outside raises `OverflowError`); `/` truncates toward zero, `%` is the remainder, dividing/remaindering by `byte(0)` raises `DivideByZero`. The current code has no `.byte` branch in these functions yet - it must be added when implementing.

### Responsible Functions in src

- `src/value.zig`: the `.byte` branches in `Value.equals` (129) and `Value.toBool` (113); `Value.clone` (350)/`Value.deinit` (20) handle copying/freeing -> target: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateLiteral` (68) builds `byte` values from literals -> target: `src/backend/codegen.zig`.
- `src/lexer.zig`: `tokenize` (373); `src/parser.zig`: `parseVarDecl` (433), `parsePrimaryExpr` (1258) -> target: `src/frontend/`.

### Possible Errors

- `TypeError`: arithmetic on `byte`; comparisons/mixing with another type (including `int` - strict typing, no implicit conversion despite the shared numeric nature).
- `OverflowError`: `byte(<int>)` with an int outside 0..255, or `byte` arithmetic whose result leaves 0..255.
- `DivideByZero` (caught with `<catch>(`DivideByZeroError`)`): division/remainder by `byte(0)`.

## Type `bytes`

### Syntax

- Sized allocation: `bytes(<n>)~<name>` where n is the byte count to allocate (e.g. `bytes(16)~empty_buf`).
- Creation from an encoded string: `bytes(<encode(\`UTF-8\`)>^("<text>"))~<name>`.
- Length via `int(<len>^(<bytes>))~<name>`; the memory cell is freed with `<memory>dete(<name>)` on the variable holding `bytes`, per SPEC IV.5.

### Examples

```ko
bytes(16)~empty_buf
bytes(<encode(`UTF-8`)>^("Xin chào .ko\n"))~encoded_data
int(<len>^(encoded_data))~n
bytes(<encode(`ASCII`)>^("Hello"))~asc_bytes
```

### Mathematical Logic

- Value domain: ordered byte sequences of length n; `bytes(n)` creates an empty n-byte buffer, `bytes(<encode(...)>)` creates a buffer holding exactly the encoded bytes of the source string.
- Truthiness: true when length > 0.
- **Design decision** for operations on `bytes`: `==`/`!=` compare byte by byte (different lengths are unequal); `+` concatenates two `bytes` into a new `bytes`; access `buf<i>` (0-based by byte) yields the `byte` at position i. `-`/`*`/`/`/`%` and ordering comparisons on `bytes` are unsupported (`TypeError`). The current code has none of these branches in `value.zig`/`evaluateIndexAccess` yet - they must be added when implementing.
- Zig representation: owned `[]u8` through an allocator.

### Responsible Functions in src

- `src/value.zig`: `Value.toBool` (113, `.bytes` branch), `Value.clone` (350) and `Value.deinit` (20) for buffer copying/freeing -> target: `src/core/value.zig`, `src/core/arena.zig`.
- `src/vm.zig`: the `bytes(...)` declaration branch in var_decl handling (allocates n bytes for an `int` expression, copies content for strings/encodings) -> target: `src/backend/codegen.zig`, `src/runtime/builtins.zig`.
- `src/vm_value_ops.zig`: `evaluateSystemTag` (1050) handles `<encode>` producing data for `bytes(...)` and `<len>` measuring length; `evaluateLiteral` (68) -> target: `src/runtime/builtins.zig`.
- `src/parser.zig`: `parseVarDecl` (433), `parseEncodingOpStmt` (857), `parseLenOpStmt` (870), `parseMemoryOpStmt` (818) -> target: `src/frontend/`.

### Possible Errors

- `TypeError`: `-`/`*`/`/`/`%` and ordering comparisons on `bytes`; mixing `bytes` with another type in operations; `<len>` on an unsupported type; a non-`int` access index.
- `IndexError`: accessing `buf<i>` with i outside 0..len-1.
- Current-code note: `equals` and `evaluateIndexAccess` currently have no `.bytes` branch, so they return `TypeError` for `==` and index access today - both must be added per the decision above when implementing.
- `RangeError` (**error newly defined in this document**, caught with `<catch>(`RangeError`)`): `bytes(n)` when n is a negative `int`. A non-`int` n raises `TypeError`. Allocation exhaustion is the runtime error `OutOfMemory` (mapped via `zigErrorToKoType` at `src/vm_value_ops.zig:1246`). `string`/`bytes` have no language-level maximum length beyond physical memory.

## Type Tuple / List

### Syntax

- Tuple/sequence declaration: `(<element>, <element>, ... )~<name>`; elements are expressions and may nest sub-sequences: `(1('a', 'b'))~list`.
- Element access: `<variable><<integer index>>`, nesting written as a chain of indices: `matrix<1<0>>`. The index is an `int` expression (computed dynamically, SPEC III.4).
- Concatenating two sequences: `<a> + <b>` yields a new sequence. Length: `int(<len>^(<variable>))~n`.
- Slicing: `<variable><<start>:<end>:<step>>` yields a view sharing backing with the origin sequence; declare it as `int(<variable><start:end:step>)~<name>` (details in `LIST.md`).
- There is no per-element assignment syntax (`a<0> = ...` does not exist) - change the whole variable with `<now>(<new value>)><name>`.

### Examples

```ko
(1, 2, 3)~a
int(a<0>)~first                 | first = 1
((1, 2), (3, 4))~matrix
int(matrix<1<0>>)~cell          | cell = 3
()~merged
<now>((1, 2) + (3, 4))>merged   | merged = [1, 2, 3, 4] (sequence concatenation with +)
int(<len>^(merged))~mlen        | mlen = 4
int(<len>^(a))~count            | count = 3
```

### Mathematical Logic

- Value domain: finite ordered sequences of arbitrary `.ko` values (including nested ones); `len` is the number of direct elements.
- Access `<i>`: the index function `i` lies in `[0, len)`; outside (including negative) is `IndexError`. The result is a **clone** of the element, not a reference to the original element. **Design decision:** slicing is the sole view exception - its result shares the origin element cells, so writing through a slice edits the origin sequence (full rules in `LIST.md`).
- Equality: two sequences are equal when lengths are equal and every pair of elements is equal (recursively). **Design decision:** tuples and lists are the same sequence domain - `(1, 2) == (1, 2)` is true whether either side is written as tuple or list, because `equals` merges the `.tuple, .list` branches.
- Concatenation `+`: the result is a new sequence of all left-operand elements followed by all right-operand elements; current code always tags the result `.list`.
- Truthiness: true when `len > 0` (the empty sequence is falsy).

### Responsible Functions in src

- `src/value.zig`: `Value.add` (181, `.tuple, .list` branch concatenating sequences), `Value.equals` (129, `.tuple, .list` branch comparing elements recursively), `Value.toBool` (113, `.tuple, .list` branch), `Value.clone` (350, deep-copies each element), `Value.deinit` (20) -> target: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateLiteral` (68, builds tuples/lists from literals), `evaluateIndexAccess` (971, `.tuple, .list` branch: clones the element or raises `IndexError`), `applyIndexChain` (342, nested `matrix<1<0>>` access), `printInterpolatedSegment` (154, prints index access inside `<printf>`) -> target: `src/backend/codegen.zig`, `src/runtime/interpolation.zig`.
- `src/parser.zig`: `parsePrimaryExpr` (1258, tuple/list literals), `parseIndexAccessSuffix` (1266, index-access suffixes) -> target: `src/frontend/parser.zig`, `src/frontend/ast.zig`.

### Possible Errors

- `IndexError`: index outside `[0, len)` (including negative per SPEC III.4); slice bounds outside `[0, len]` or `end < start`.
- `RangeError`: slice `step` smaller than 1.
- `TypeError`: index is not `int`; concatenating/comparing a sequence with another type; comparing two sequences whose elements differ in type at the same position (propagated from recursive `equals`); index access on a value that is not list/tuple/string/dict.

## Type Dict

### Syntax

- Declaration: `(<key>{<value>}, <key>{<value>}, ... )~<name>` - each entry is a key in braces followed by the value in braces, e.g. `(1{'a'}, 2{'b'})~dic`.
- Access: `<variable>{<key>}`; the key is a string or integer expression. Nested access: `table{'users'}{'name'}`, `records<0>{'id'}`.
- The compact form `dic{1{'a'}}` is legacy shorthand; the canonical form is `dic{1}` (SPEC III.4).

### Examples

```ko
(1{'a'}, 2{'b'})~dic
string(dic{1})~va               | va = "a"
dic{3}                          | KeyError (key 3 does not exist)
('hp'{100})~stats
int(stats{'hp'})~hp             | hp = 100
```

### Mathematical Logic

- Value domain: finite key-to-value maps (partial functions - an absent key has no value, accessing it is `KeyError`).
- Valid keys: **design decision:** only `string` and `int` (matching the current `.dict` branch of `evaluateIndexAccess`); other key types are `TypeError`. The key type must match the dict's declared key type (SPEC III.4).
- Duplicate keys at declaration: **design decision:** the later entry overwrites the key's value and keeps the first occurrence's position.
- Iteration/printing order: **design decision:** insertion order. Dicts are currently stored in a `StringHashMap`, so print order follows the hash - the target implementation must additionally record insertion order for stable printing/iteration.
- Equality: two dicts are equal when they have the same key count and every key's values are equal (independent of insertion order) - the `.dict` branch of `equals`.
- Truthiness: true when `count > 0`. Arithmetic/`+` on dicts: unsupported (`TypeError`).

### Responsible Functions in src

- `src/value.zig`: `Value.equals` (129, `.dict` branch), `Value.toBool` (113, `.dict` branch: `count() > 0`), `Value.clone` (350), `Value.deinit` (20), `Value.print` (63; the dict branch prints each key-value via `printAllowNull`) -> target: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateLiteral` (68, loads `DictEntry` items into a `StringHashMap`), `evaluateIndexAccess` (971, `.dict` branch: converts an `int` key to its decimal string for lookup, clones the value or raises `KeyError`), `applyIndexChain` (342, nested access) -> target: `src/backend/codegen.zig`.
- `src/parser.zig`: `parsePrimaryExpr` (1258, dict literals), `parseIndexAccessSuffix` (1266) -> target: `src/frontend/parser.zig`, `src/frontend/ast.zig` (the `DictEntry` type).

### Possible Errors

- `KeyError`: accessing a nonexistent key.
- `TypeError`: key is neither `string` nor `int`; key type mismatches the declared dict key type; arithmetic on dicts; comparing a dict against another type.

## Type `null`

### Syntax

- Unassigned declaration: `()~<name>` (no expression inside the parentheses).
- First value assignment: `<now>(<value>)><name>`; conversion to `none`: `<enone>^(<name>)` - `<now>(none)><name>` is the wrong route in every case, even when the variable is currently `null` (see below).

### Examples

```ko
()~var
<now>(100)>var        | var = 100 (int)
()~maybe
<enone>^(maybe)     | maybe becomes none (immutable from here on)
```

### Mathematical Logic

- `null` is an **undefined** state (bottom), not a usable value: it participates in no operation - no comparisons (`==`, `!=`, `<`, `>`), no arithmetic, no printing as a value, no passing into functions (SPEC III.3).
- State transitions (state machine): `null --<now>(value)--> typed value`; `null --<enone>^(var)--> none`; from an existing value, `<enone>^(var)` also converts straight to `none`. There is no route back to `null`.
- **Wrong route:** `<now>(none)>var` raises `TypeError` and leaves the variable in the `null` state - even when the variable is currently `null` this route still errors; never use it to convert to `none`.
- A variable still `null` at program end: the `Null Unassigned` error.
- Zig representation: the empty optional. Internal exception: `toBool` of `null` is false for branching, but reading an unassigned `null` variable already errors before reaching `toBool` (see Responsible Functions).

### Responsible Functions in src

- `src/vm_value_ops.zig`: `evaluateIdentifier` (100, reading a `null` variable raises `TypeError`), `evaluateNow` (1140, executes `<now>` value assignment), `evaluateExpression` (22) -> target: `src/backend/codegen.zig` (emits checks at variable use), `src/runtime/builtins.zig` (including the new `<enone>` handler).
- `src/value.zig`: `Value.format` (54, printing `null` returns `error.TypeError` at line 64), `Value.print` (63), `Value.printAllowNull` (70, only for printing elements inside containers), `Value.toBool` (113, `.null` branch = false), `Value.equals` (129, `null` falls into the `else` branch -> `TypeError` even for `null == null`) -> target: `src/core/value.zig`.
- `src/parser.zig`: `parseVarDecl` (433, the `()~<name>` form), `parseNowStmt` (807) -> target: `src/frontend/parser.zig`.

### Possible Errors

- `TypeError` (or `UnassignedError`): using an unassigned `null` variable in any operation - reading the variable, printing, passing to functions, comparing, computing.
- `Null Unassigned`: a variable still `null` when the program ends. **Design decision:** the target emits this check at the point of leaving the declaring block (and at main's end) for every still-`null` variable.

## Type `none`

### Syntax

- Direct declaration: `none~<name>`.
- Conversion to `none`: `<enone>^(<name>)` - applies to a variable currently `null` or holding a value.

### Examples

```ko
none~a
<if>(a == none) [ <printf>^("a is none\n") ]   | true
()~b
<enone>^(b)                                    | b becomes none
```

### Mathematical Logic

- `none` is an immutable singleton: its value domain has exactly one element (Zig `void`/sentinel).
- Equality: `none == none` is true; `none == <another value>` is false - **without** raising an error (the dedicated `.none` branch in `equals`). `none == null` is likewise false by that branch, but reading a `null` variable to compare it raises `TypeError` first (see the `null` section).
- No arithmetic and no ordering comparisons on `none`. Truthiness: false.
- Immutability: **design decision:** conversion to `none` happens only through `<enone>^(<name>)`; once `none`, every further assignment (including `<enone>` again) is `TypeError`.

### Responsible Functions in src

- `src/value.zig`: `Value.equals` (129, `.none` branch), `Value.toBool` (113, `.none` branch = false), `Value.clone` (350), `Value.deinit` (20) -> target: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateNow` (1140, executes `<now>` value assignment), `evaluateIdentifier` (100); `<enone>` is a new system tag with no handler in current `src/` - add a branch in `evaluateSystemTag` (1050) -> target: `src/runtime/builtins.zig`.
- `src/semantic/type_checker.zig` (target): static checking of `none` immutability - this file does not exist in the current version; the rule is scattered inside `evaluateNow`.
- `src/parser.zig`: `parseVarDecl` (433), `parsePrimaryExpr` (1258) -> target: `src/frontend/parser.zig`.

### Possible Errors

- `TypeError`: reassigning a `none` variable; arithmetic or ordering comparisons on `none`; using `<now>(none)>var` to convert - even when the variable is currently `null` this route raises `TypeError` and leaves the variable in the `null` state.
- Equality comparisons never error: the result is always true/false per the table above.

## Class Instance (Class Object)

### Syntax

- Class declaration: `<Name> !class [ @private [ <members> ] ]` (SPEC Section VIII); members consist of data fields declared like ordinary variables and methods declared like functions.
- Instantiation: `~<ClassName>~<instance name>` (e.g. `~Monster~m1`).
- Field/method access: `$<instance>~<name>`; method call: `$<instance>~<name>(<arguments>)`; results are usually type-wrapped on assignment: `int($m1~take_damage())~remaining_hp`.

### Examples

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
~Monster~m1
int($m1~take_damage())~remaining_hp   | 85
```

### Mathematical Logic

- An instance is a pair of the class definition plus a private scope holding current field values; methods run in that scope (reading/writing fields via `<now>`) and see outer variables through the parent scope chain.
- Equality: **design decision:** `$a == $b` compares by object identity (the same freshly created instance or the same variable) - a clone produced by `clone` is a different instance and therefore unequal; ordering comparisons on instances are `TypeError`. (Currently `equals` has no `.class_instance` branch and returns `TypeError` - the identity branch must be added in the target implementation.)
- Truthiness: **design decision:** a living instance is true (currently `toBool` has no such branch and returns `TypeError` - add it when implementing).

### Responsible Functions in src

- `src/value.zig`: `ClassInstance.deinit` (449), `Value.clone` (350, deep-copies the instance including fields), `Value.print` (63, prints as `<{class name} instance>`), `ClassDef.deinit` (522), `Scope` (478-488) -> target: `src/core/value.zig`, `src/semantic/symbol_table.zig`.
- `src/vm_value_ops.zig`: `instantiateClassByName` (519, creates instances), `evaluateCall` (691, class-instance branch: calls methods), `callUserFunction` (543) and `callUserFunctionValues` (617) execute method bodies with the instance as context, `evaluateMemberAccess` (935, field/method access without a call such as `$g~Show`) -> target: `src/backend/codegen.zig`, `src/runtime/dispatch.zig`.
- `src/parser.zig`: `parseClassDecl` (729), `parseClassInstantiation` (375), `parseBlock` (395) -> target: `src/frontend/parser.zig`, `src/semantic/resolver.zig`.

### Possible Errors

- `MemberError`: accessing a field or calling a method that does not exist on the instance ("Member not found" in `evaluateMemberAccess`, "Method not found" in `evaluateCall` in `src/vm_value_ops.zig`); caught with `<catch>(`MemberError`)`.
- `CallError`: calling a value that is not a function/method ("Cannot call non-function", "Cannot call method on non-object" in `evaluateCall`).
- `ArgumentError`: wrong argument count versus the declaration (including method calls).

## Type Inspection `type()` (Not a Type, an Introspection Operation)

### Syntax

- `type(<value>)`: both prints the runtime type name and returns that name as a string, so it serves both standing alone and bound to a variable (matching SPEC III.5's example: `type(123)~a` then `<printf>^(a)` prints `int`).

### Examples

```ko
type("Hello")            | prints: string
type(123)~a
<printf>^(a)              | prints: int
```

### Mathematical Logic

- `type` maps a value to its type name by the `Value` tagged union's tag: `int`->`int`, `freal`->`freal`, `string`->`string`, `booling`->`booling`, `byte`->`byte`, `bytes`->`bytes`, tuple->`tuple`, list->`list`, dict->`dict`, none->`none`; no coercion happens in this operation.
- **Design decision:** `type()` on an unassigned `null` variable raises `TypeError` like every variable read; it does not print `null`.

### Responsible Functions in src

- `src/vm_value_ops.zig`: `valueTypeName` (1031, maps `Value` tags to type-name strings), `evaluateCall` (691, the `type()` call branch), `callBuiltin` (1155, the `type` builtin) -> target: `src/runtime/builtins.zig` (shared by the AST walker, the `<type>` system tag and the builtin).

### Possible Errors

- `TypeError`: `type()` on an unassigned `null` variable (design decision above).
- A missing argument is a syntax error in `src/parser.zig` (`parsePrimaryExpr`/`parseExpression`).

## Error Cross-Reference Table by Type (Summary)

| Error | Triggered by | Main origin |
|-------|--------------|-------------|
| `OverflowError` | `int` overflow in `+`/`-`/`*`; `byte` outside 0..255 | `src/value.zig` (`add`/`sub`/`mul`, `.int` branch) |
| `DivideByZero` (caught with `<catch>(`DivideByZeroError`)`) | `int` (and `byte`) division/remainder by 0 | `src/value.zig` (`div`/`rem`) |
| `TypeError` | Type mixing in operations/comparisons; wrong-typed indices; wrong-typed dict keys; using an unassigned `null`; reassigning `none` | Most `else` branches in `src/value.zig` and `evaluateIndexAccess` |
| `IndexError` | list/tuple/string/bytes index out of range | `evaluateIndexAccess` (`src/vm_value_ops.zig:971`) |
| `KeyError` | Nonexistent dict key | `evaluateIndexAccess` `.dict` branch |
| `RangeError` (new, this document) | `bytes(n)` with negative n | The `bytes` declaration branch in var_decl handling / target `backend/codegen.zig` |
| `MemberError`/`CallError`/`ArgumentError` | Missing field/method; calling an uncallable value; wrong argument count | `evaluateMemberAccess` (935), `evaluateCall` (691) in `src/vm_value_ops.zig` |
| `Null Unassigned` | A variable still `null` at program end | The main/scope exit point in target `backend/codegen.zig` |

## Quick Cross-Reference for Changing/Adding Types

- Changing a type's semantics: edit SPEC Section III first, then `src/value.zig` (algebra/representation), `src/vm_value_ops.zig` (`evaluateBinary`/`evaluateIndexAccess`/`evaluateLiteral`), target `src/semantic/type_checker.zig` (static checks) and `backend/codegen.zig` (generated code); add tests in `testing/test_value.zig`, `testing/test_spec_new.zig`.
- Adding a type: declare its value domain + syntax in SPEC Section III, add the variant to `Value` (`src/value.zig`), tokens/literals in `src/lexer.zig`/`src/parser.zig`, type rules in `semantic/type_checker.zig`, the Zig representation in SPEC XVII.4.2, and the corresponding section in this file in the exact 5-part pattern - missing any step counts as incomplete.