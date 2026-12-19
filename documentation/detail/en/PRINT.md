# Printing and Data Output - Detail

Detailed companion to `SPECIFICATION.md` Section IV. This is the **target design** for the `.ko` printing system (not yet fully implemented): every rule below is the design standard for implementing and testing against, including points SPEC leaves open, which are decided explicitly in this file (**design decisions**). Overall file organization in `file-organization.md`; the type system in `TYPE.md`.

## Overview

The printing system has two main text-output routes, both **statements** (not expressions - they cannot be used inside declarations or operations):

| Tag | Syntax | Escape processing | `{...}` interpolation | When to use |
|-----|--------|-------------------|------------------------|-------------|
| `<printf>` | `<printf>^("<template>")` | Yes | Yes | Messages embedding variables; the main formatting route |
| `<print>` | `<print>^(<expression>)` or `<print><type>^(<expression>)`, with the optional suffixes `f"n"`, `f"r"`, `f"t"`, `f"u"` | Yes: `\n`/`\r`/`\t`; `\u{...}` only with `f"u"` | No | Printing one value in its type's default format, or converting before printing |

- `<printf>` takes exactly one argument, a template string in double quotes after `^`. A missing `^`, missing parentheses or extra arguments are compile-time syntax errors.
- `<print>` takes any expression; the `<print><type>^(...)` form converts the expression to the named `<type>` before printing. Strings inside `<print>` **still accept escapes** `\n`, `\r`, `\t`, `\\`, `\"` just like `<printf>`; only `\u{...}` is processed when the `f"u"` suffix is present (the `f"..."` suffix section below).
- Both tags write to **stdout** and have no return value.

### Minimal Example

```ko
<printf>^("Xin chào\n")
<print>string^("Xin chào")f"n"
<printf>^("Player HP: {hp}\n")
```

The three lines produce, in order: `Xin chào` then a newline; `Xin chào` then a newline thanks to the `f"n"` suffix (no `\n` needed in the string); `Player HP: <hp's value>` then a newline.

## Escapes in `<printf>`

Both `<printf>` and `<print>` process the ordinary escapes below. The difference: `<printf>` always processes `\u{...}`; `<print>` processes `\u{...}` only with the `f"u"` suffix, and `<print>` additionally has the `f"n"`/`f"r"`/`f"t"` suffixes to append control characters at the end of the output.

| Escape | Meaning |
|--------|---------|
| `\n` | Newline (LF character, 0x0A) |
| `\t` | Tab (0x09) |
| `\r` | Carriage return (0x0D) |
| `\\` | One backslash |
| `\"` | One double quote (does not end the string) |
| `\{` | One literal `{` (does not open interpolation) |
| `\}` | One literal `}` |
| `\0` | Byte 0 (NUL) - meaningful only when output is read as binary; usually invisible on a terminal |
| `\u{XXXX}` | The Unicode character with that hex codepoint, emitted as UTF-8 (e.g. `\u{1F600}`) |

**Design decision:** an unknown escape (e.g. `\q`) is a compile-time syntax error, not printed verbatim. An unterminated template string is likewise a syntax error.

## The `f"..."` Suffix of `<print>`

Immediately after the closing `)` of the printed expression, `<print>` accepts an optional suffix of the form `f"..."` containing one or more control characters. This is `<print>`'s main difference from `<printf>`: instead of relying only on escapes written inside the string, `<print>` appends control characters to the **end of this statement's own output**.

| Suffix | Character appended at the end | Corresponding escape |
|--------|-------------------------------|----------------------|
| `f"n"` | LF newline (0x0A) | `\n` |
| `f"r"` | CR carriage return (0x0D) | `\r` |
| `f"t"` | Tab (0x09) | `\t` |
| `f"u"` | Appends nothing; **enables `\u{XXXX}` processing** in this statement's string | `\u{...}` |

- Several characters combine in one suffix, applied in exactly the written order: `f"n"`, `f"nt"`, `f"nu"`, `f"nru"` are all valid.
- With no suffix nothing is appended at the end (`<print>` does not add a newline by itself like the usual `print` function).
- A character other than `n`/`r`/`t`/`u` inside a suffix, or placing a suffix after `<printf>`, is a compile-time syntax error.
- Escapes inside the string still work independently of the suffix: `<print>string^("A\tB")f"n"` prints `A` + TAB + `B` + LF.

### Examples

```ko
<print>string^("Hello")f"n"          | Hello + LF
<print>string^("A\tB")f"n"           | A + TAB + B + LF
<print>string^("X\u{1F600}Y")f"nu"    | X + emoji + Y + LF
<print>^(msg)f"t"                      | msg content + TAB, no newline
<print>^(msg)                           | msg content, nothing appended
```

## `{...}` Interpolation in `<printf>`

### Base Syntax

- `{<name access expression>}` is replaced by the formatted value of that expression at run time.
- An interpolation expression consists of: a variable name, nested index access (`{matrix<1<0>>}`, `{dic{'key'}}`, `{records<0>{'id'}}` - the same index-access syntax as SPEC III.4), and instance fields/methods (`{$p1~name}`) - calling a zero-argument method inside interpolation is also allowed when written with `()`.
- Sample string literal: a lone `{` that cannot be closed is a syntax error; to print literal braces use `\{` / `\}`.

### Examples

```ko
('Sword', 'Shield')~inventory
<printf>^("First item: {inventory<0>}, hp points: {stats{'hp'}}\n")
<printf>^("Opening brace character: \{ \n")
```

### Execution Logic

- The interpolation expression is evaluated as an ordinary `.ko` expression at the printing point (variable reads, index access, zero-argument method calls when `()` is written).
- An evaluation error (reading an unassigned `null`, missing key `KeyError`, out-of-range index `IndexError`) is a runtime error at that very `<printf>` statement, catchable by the enclosing `<catch>` per scope (SPEC Section IX) - the template is not partially printed before failing: the whole template is built in an internal buffer first, then written out in a single pass (see Output Buffering).

## Format Mini-Language `{expr:spec}`

**Design decision:** after the expression, `:spec` may be added to control how that value is printed. Spec syntax:

```text
spec ::= [[fill]align][width][.precision][type]
align ::= < | > | ^        (left | right | center)
type ::= d | x | X | b | f | e | s | q
```

- `width`: the minimum total characters of the result; when shorter, pad with `fill` (default space) according to `align`; the default alignment is right for numbers and left for strings. Values longer than the width are never truncated.
- `precision`: for `freal`, the digits after the decimal point when using `f`/`e`; default follows the default printing rules in the `freal` section. For other types, precision is ignored.
- `type`: the conversion character at the end of the spec; absent means the type's default format.

| Character | Applies to | Meaning | Example `{v:spec}` -> result |
|-----------|------------|---------|------------------------------|
| `d` | `int`, `byte` | Signed decimal (`byte` prints as the number 0..255) | `v=255`, `{v:d}` -> `255`; `{v:05d}` -> `00255` |
| `x` / `X` | `int`, `byte`, `bytes` | Lower/upper hex, no `0x` prefix | `v=255`, `{v:X}` -> `FF`; `bytes` prints each byte as two hex characters in sequence |
| `b` | `int`, `byte` | Binary | `v=5`, `{v:b}` -> `101` |
| `f` | `freal` | Fixed decimals (default 6), round-half-even | `v=3.14159`, `{v:.2f}` -> `3.14` |
| `e` | `freal` | Scientific (mantissa `d.ddd` + `e` + exponent) | `v=12345.0`, `{v:.2e}` -> `1.23e4` |
| `s` | `string` | Verbatim | `{v:s}` -> the string itself |
| `q` | `string` | Quoted form: wrapped in double quotes with special characters escaped | `v` is `a"b` -> `"a\"b"` |

A spec incompatible with the type (e.g. `{string:d}`, `{int:f}`) is a runtime `TypeError`. A syntactically wrong spec (unknown characters, missing numbers) is a compile-time syntax error.

### Examples

```ko
int(42)~n
freal(3.14159)~pi
<printf>^("n={n:05d} pi={pi:.2f} pi-e={pi:.2e} hex={n:X}\n")
| n=00042 pi=3.14 pi-e=3.14e0 hex=2A
<printf>^("|{n:^7d}|\n")
| |  42   | (centered in 7 characters)
```

## Printing Each Primitive Type

### `int`

- Default: signed decimal, no thousands separators, no `+` for positive numbers. `-0` does not exist for `int`.
- `:x`/`:X` hex prints the sign `-` before the hex of the absolute value (e.g. -255 with `:X` gives `-FF`).
- Errors: `f`/`e`/`s`/`q` formats on `int` are `TypeError`.

### `freal`

- Default: the shortest decimal that round-trips to the exact value: `3.0` prints `3`, `3.5` prints `3.5`, `0.1` prints `0.1`. Very large/small magnitudes still print all decimal digits; the default form never switches to scientific notation by itself.
- Infinity prints `inf`/`-inf`, NaN prints `nan` (NaN sign not distinguished).
- `:f` fixes the decimals per precision (default 6); `:e` is scientific with one digit before the point; rounding is round-half-even.
- Errors: `d`/`x`/`b` on `freal` are `TypeError` (to get the integer part, convert explicitly with `int(...)`).

### `string`

- Default: prints the string's UTF-8 bytes verbatim, no added quotes, nothing escaped further through `<printf>` (the template's escapes were already processed). `<print>` needs the additional `f"u"` to process `\u{...}`.
- `:q`: wraps in double quotes and escapes `\n`, `\t`, `\r`, `\"`, `\\`; bytes that cannot be printed (outside 0x20..0x7E except the escapes above) are emitted as `\xNN`.
- `<len>` counts bytes (see TYPE.md) - format-spec width also counts raw bytes, not Unicode terminal columns.

### `booling`

- Prints `True` or `False` (the type's own literals without the backslashes). There is no default 1/0 numeric form; for 1/0, branch conditionally and print the number.

### `byte` and `bytes`

- `byte`: default prints like `int` decimal 0..255 (`:d`); `:x` prints exactly two hex characters (`255` -> `FF`, `5` -> `05`).
- `bytes`: default prints the bytes as lowercase hex pairs joined with no spaces (e.g. `DEADBEEF` written lowercase `deadbeef`); `:X` gives uppercase. Odd lengths never occur because every byte always takes two characters.

### Worked Primitive Example

```ko
booling(\True\)~ok
byte("A")~code
bytes(<encode(`UTF-8`)>^("Hi"))~data
<printf>^("ok={ok} code={code:d} hex={code:X} bytes={data:x}\n")
| ok=True code=65 hex=41 bytes=4869
```

## Printing Containers and Special Values

### Tuple / List

- Default: `(elem1, elem2, ...)` - elements separated by `, `, each formatted recursively; the empty sequence prints `()`; tuples and lists print identically (not distinguished when printing).
- A `string` element inside a container prints in quoted form (`:q`) so it cannot be confused with a variable name; `bytes` elements print in hex as above; nested containers print recursively under the same rules.
- An error while printing an element (a `null` element is not an error here - see `null` below) ruins the whole statement under the atomicity rule in Output Buffering.

### Dict

- Default: `{key1: value1, key2: value2}` in **insertion order** of keys (the TYPE.md decision); an empty dict prints `{}`.
- Keys and values format like container elements (strings are quoted).

### Container Example

```ko
((1, 2), (3, 4))~matrix
('Sword', 'Shield')~inventory
(1{'a'}, 2{'b'})~dic
<printf>^("matrix={matrix} inv={inventory} dic={dic}\n")
| matrix=((1, 2), (3, 4)) inv=("Sword", "Shield") dic={1: "a", 2: "b"}
<printf>^("first={inventory<0>} hp-val={dic{2}}\n")
```

### `null` and `none`

- Printing a `null` value directly (unassigned variable, or an access result that is `null`) with `<printf>`/`<print>` is `TypeError` - the same rule as every other operation on `null` (TYPE.md).
- A `null` element **inside** a container being printed prints as the word `null` (no error), because containers print through a recursion that allows nested nulls.
- `none` prints as the word `none` everywhere (directly or inside containers).

### Class Instance, Function, Error Object

- Default instance: `<{ClassName} instance>` (e.g. `<Monster instance>`), fields not printed.
- **Design decision** - debug form `{instance:#}`: prints `<{ClassName} instance {field1: value1, ...}>` with fields in declaration order, values formatted like container elements.
- A function value prints `<function {name}>`.
- An error object (the `error` variable inside `<catch>`, see SPEC Section IX) prints `<Error {type}: {code}>`.

## Output Buffering and Write Order

**Design decision:** compiled-program output goes through a stdout buffer of the native runtime (`runtime/output.zig` proposed in Responsibilities):

- Each `<printf>`/`<print>` statement first builds its entire result into its own staging buffer; only when building completes without error is it written into the stdout buffer in **one atomic write** - a mid-statement error (e.g. `IndexError` right inside interpolation) leaves no half line on stdout.
- The stdout buffer is 4096 bytes; flushing (flush) happens when: the buffer is full; before each `<input>` read (so the prompt appears before waiting for input); when stdout is a terminal and a newline character was just written; when the program ends normally; and immediately before the runtime writes a diagnostic to stderr (to keep log order correct).
- Runtime diagnostics go to **stderr** and never through `<printf>`; the language has no print-to-stderr tag in this design.
- A failed write (e.g. a closed pipe reader - broken pipe) raises the runtime error `IOError`; after this error every subsequent print also raises `IOError`.
- Output is the string's raw UTF-8 bytes; a string containing bytes invalid in UTF-8 still prints those bytes as-is in the default form (only the `:q` form escapes). Single-threaded programs: statement print order is write order, with no interleaving mid-statement.

## Errors That Can Occur While Printing

| Error | Triggered by | Kind |
|-------|--------------|------|
| Syntax error | Unknown escape, unclosed `{`, malformed format spec, `<printf>` missing `^`/argument, `<print>` missing its expression, an `f"..."` suffix containing a character other than n/r/t/u or placed after `<printf>` | Compile time (no code runs) |
| `TypeError` | Printing `null` directly; a spec incompatible with the type (`{int:f}`, `{string:d}`...); an unsupported container format for that type | Runtime, catchable with `<catch>` |
| `IndexError` | Interpolation/access `{v<i>}` with i out of range | Runtime |
| `KeyError` | Interpolation `{v{key}}` with a missing key | Runtime |
| `IOError` | Writing to stdout fails (broken pipe...) | Runtime |
| `OutOfMemory` | Failure to allocate the staging buffer for an over-long print statement | Runtime |

## Responsible Functions/Files (Target Design)

| Target file | Responsibility | Designed functions/entry points |
|-------------|----------------|-------------------------------|
| `src/backend/codegen.zig` | Parses the template at compile time: escapes, interpolation holes, `spec` syntax; emits format calls for each segment | `emitPrintf`, `emitPrint` |
| `src/runtime/format.zig` (**new proposed file**) | Formats every value per `FormatSpec`; recursive container printing; spec/type compatibility checks | `formatValue(writer, allocator, value, spec)`, `parseFormatSpec(text)` |
| `src/runtime/output.zig` (**new proposed file**) | 4096-byte stdout buffer, per-statement atomic staging buffer, flush policy above | `writeStaged`, `flushOutput` |
| `src/runtime/builtins.zig` | `<printf>`/`<print>` handlers connecting to format/output; coordinates flushing before `<input>` | `builtinPrintf`, `builtinPrint` |
| `src/core/value.zig` | Default formatting of each `Value` variant as the base for `formatValue` (when no spec is given) | `Value.format` |

Current-state note (not the target standard): the repository currently prints interpolation via `printInterpolated` in `src/vm_value_ops.zig` - this file's design replaces that route with codegen + `runtime/format.zig` as above.

## Worked Final Example

```ko
int(100)~hp
string("Phong")~name
('Sword', 'Shield')~inventory
(1{'a'}, 2{'b'})~dic
booling(\True\)~alive
<printf>^("=== {name} HP={hp:3d} alive={alive} ===\n")
<printf>^("inv[0]={inventory<0>:q} dic={dic:#}\n")
bytes(<encode(`UTF-8`)>^("OK"))~payload
int(<len>^(payload))~plen
<printf>^("bytes={payload:x} len={plen}\n")
<print>^(hp)f"n"
```

Expected output (except the final `<print>^(hp)f"n"` line has no trailing newline of its own beyond the suffix):

```text
=== Phong HP=100 alive=True ===
inv[0]="Sword" dic={1: "a", 2: "b"}
bytes=4f4b len=2
100
```

In the example: `{name}` prints the string verbatim; `{hp:3d}` is the integer right-aligned in width 3; `{alive}` prints `True`; `{inventory<0>:q}` quotes the string; `{dic:#}` here does not change default dict printing (`#` only affects class instances and hex numbers, adding a `0x`/`0X` prefix).

## Print System Test Checklist

1. Every escape in the escape table: byte-exact output (read stdout as binary, not through a terminal). Also check the `f"n"`/`f"r"`/`f"t"`/`f"u"` suffixes of `<print>`.
2. Nested interpolation (`{matrix<1<0>>}`, `{records<0>{'id'}}`) and `IndexError`/`KeyError` inside interpolation: no half line reaches stdout (per-statement atomicity).
3. Every conversion character `d/x/X/b/f/e/s/q` on its correct type and `TypeError` on mismatched types.
4. Empty/nested containers, a nested `null` in a dict printing as `null`, printing `null` directly being `TypeError`, `none` printing as `none`.
5. Flushing before `<input>` (the prompt appears before waiting for input) and flushing at program end; a broken pipe yields `IOError`.