# Sequences (List/Tuple) - Detail

Detailed companion to `SPECIFICATION.md` Sections III.2 (composite structures) and III.4 (index access and slicing). This is the **target design** for the `.ko` sequence type (not yet fully implemented): every rule below is the design standard for implementing and testing against, including points SPEC leaves open, which are decided explicitly in this file (**design decisions**). Related files: the overall type system in `TYPE.md`; memory cells/elements and cloning in `MEMORY-ko.md`; writing straight through addresses in `NOW.md`.

## Overview

Tuples and lists are **one and the same sequence domain** (**design decision** settled in TYPE.md): a finite ordered sequence of arbitrary `.ko` values, including nested ones. There is no type distinction between "tuple" and "list" at the semantic level - how a literal is written makes no difference when reading, comparing or concatenating. Each element lives in its own cell (MEMORY-ko.md); a sequence holds its elements' cell identifiers in order, not inline value copies.

## Syntax

- Literal: `(<element>, <element>, ...)` placed after `~<name>` as a declaration, e.g. `(1, 2, 3)~a`; elements are **expressions** and may themselves be nested sequences: `((1, 2), (3, 4))~matrix`, `(1('a', 'b'))~list`.
- Access: `<variable><<index>>` with the index an `int` expression (computed at run time): `a<0>`, `matrix<1<0>>`. Indices count from 0.
- **Slicing:** `<sequence><<start>:<end>:<step>>` - all three parts are `int` expressions computed at run time; `step` is optional and defaults to 1. An omitted `start` defaults to `0`, an omitted `end` defaults to the origin sequence length (Zig-style `arr[..end]`/`arr[start..]`). Examples: `n<0:3>`, `n<0:6:2>`, `n<:3>`, `n<2:>`, `n<::2>`.
- Declaring a slice variable: `int(<sequence><start:end:step>)~<name>` (the settled form) or the bare form `<sequence><start:end:step>~<name>` - **design decision:** the `int(...)` prefix in this declaration is the declaration label of the view variable; it does not narrow the slice value to a single `int` - the value still is the sliced sequence.
- Concatenation: `<seq1> + <seq2>` yields a new sequence. Length: `int(<len>^(<sequence>))~n`.
- A single element still writes a trailing comma when it must be distinguished from a grouping parenthesis: the design decision in Mathematics below gives no special name to the one-element tuple - `(5)~a` reads as a one-element sequence with value 5 when used in a sequence context; to be certain, build it through an intentionally sequenced expression (see Limitations).
- **There is no empty-sequence literal in v1 (design decision):** bare `()` is a `null` declaration, not an empty sequence. The empty sequence arises only as the result of an operation returning an empty sequence (or after deting elements away one by one - see Freeing Elements). `[]` is not used as a sequence literal because `[ ]` is a statement block.
- There is no per-element assignment syntax (`a<0> = ...` does not exist); writing an element uses `<now>(<new value>)><element path>` (NOW.md).

### Examples

```ko
(1, 2, 3)~a
int(a<0>)~first                 | first = 1
('a', 'b', 'c')~letters
string(letters<2>)~last         | last = "c"
((1, 2), (3, 4))~matrix
int(matrix<1<0>>)~cell          | cell = 3
<now>(99)>matrix<1<0>>          | matrix=((1, 2), (99, 4))
int(matrix<5>)~oob              | IndexError
(1, 2, 3, 4, 5, 6)~n
int(n<0:3>)~sub                   | sub = (1, 2, 3), a view sharing backing with n
<now>(99)>sub<0>                  | n=(99, 2, 3, 4, 5, 6)
<now>(77)>n<1>                    | sub=(99, 77, 3)
n<0:6:2>~evens                    | evens = (99, 3, 5)
```

## Mathematical Logic

- **Value domain:** finite ordered sequences; `len` is the number of direct elements (a nested element counts as one).
- **Access `<i>`:** the index `i` lies in `[0, len)`; negative or `>= len` is `IndexError`. Nested access evaluates left to right: `matrix<1<0>>` is element 0 of element 1. A read result is a **clone** of the element at read time - editing the read-out copy does not edit the original element; to edit the original element, write through the path with `<now>` (below).
- **Slicing `<start:end:step>`:** the origin positions `start, start+step, ... < end`; the view length is `0` when `start == end`, otherwise `(end-start-1)/step + 1` (integer division). Validity: `0 <= start <= end <= len` - outside that range, or `end < start`, is `IndexError` (there is no Python-style negative indexing); `step < 1` is `RangeError`; a non-`int` bound is `TypeError`. The empty slice (`start == end`, including `start == len`) is valid and falsy.
- A slice of a slice composes in the intermediate view coordinates: element `j` of `sub<a:b:step2>` is the origin cell at `start + (a + j*step2)*step`, bounds-checked against the length of `sub`.
- **Equality:** two sequences are equal when lengths are equal and every corresponding element pair is equal recursively (per each element type's `equals`). Tuples and lists compare against each other because they are one domain.
- **Concatenation `+`:** the result is a **new** sequence of all left-operand elements followed by all right-operand elements, each element cloned into a fresh element cell of the result; both operands stay unchanged.
- **Ordering:** `<`, `>`, `<=`, `>=` on sequences are unsupported (`TypeError`) - only equal/not-equal are defined.
- **Truthiness:** true when `len > 0`; the empty sequence is false.

## Ownership and Element Operations

- Each element has its own cell when the sequence is created (literal, `+` concatenation, cloning): once evaluated, content is moved/cloned into its element cell and the temporary is freed (MEMORY-ko.md).
- **Reading** through an index (`a<0>` as a value) returns a clone of the element - independent of the origin cell.
- **Writing** through an element path with `<now>(<new value>)>seq<1<0>>` writes straight into exactly that element's cell (the element's address is unchanged), under the element cell's type check per NOW.md (an element cell whose type is established from the literal accepts only that same type).
- **Views share backing (Zig slice style):** creating a slice clones no element - the slice variable holds a view descriptor (the origin sequence backing plus `start`/`end`/`step`), and every element still is exactly the origin sequence element cells. Reading `sub<i>` as a value still returns a content clone (as with plain index reads), but **writing** through a slice path, `<now>(<new value>)>sub<i>`, writes straight into the origin cell at `start + i*step`, so the origin sequence changes with it; conversely, writing the origin sequence is immediately visible through the slice. `<memory>^sub<i>` equals `<memory>^n<start+i*step>`.
- `dete` on a slice variable destroys only the view descriptor, not the elements in the sliced range. Deting the origin sequence, or replacing the whole origin sequence via `<now>`/`&=`, does not destroy the backing while a view lives: the backing stays alive until the last view is destroyed (reference counting in the target design) and the view keeps seeing the old backing; access through the deted origin name is still `NameError`. Deting one element removes it from the backing and every view adjusts its `start`/`end` so it still points at exactly the remaining cells.
- Cloning the view descriptor (ordinary parameters, returns) still shares the backing; only creating a newly owned sequence (literal, `+` concatenation) clones elements. `sub + x` yields a separately owned sequence - editing it does not touch the origin sequence.
- **Freeing an element** with `<memory>dete(seq<1>)`: destroys that element's cell (freeing its content recursively) and **removes the element from the sequence** - later elements shift up one position, length drops by 1, and the remaining elements' cells keep their identity (they are separate cells, not array positions). No `null` placeholder is kept.
- **Freeing a whole sequence** with `dete` on the variable holding it: recursively destroys every element cell, then the containing block; the variable disappears entirely like every other variable.

## Responsible Functions in src

- `src/value.zig`: `Value.add` (181, `.tuple, .list` branch concatenating sequences), `Value.equals` (129, `.tuple, .list` branch comparing elements recursively), `Value.toBool` (113, `.tuple, .list` branch = `len > 0`), `Value.clone` (350, deep-copies each element into fresh cells), `Value.deinit` (20), `Value.print` (63) -> target: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateLiteral` (68, builds tuples/lists from literals), `evaluateIndexAccess` (971, `.tuple, .list` branch: clones the element or raises `IndexError`, a non-`int` index is `TypeError`), `applyIndexChain` (342, nested `matrix<1<0>>` access), `printInterpolatedSegment` (154, prints index access inside `<printf>` interpolation), plus the new slice branch of `evaluateIndexAccess`/`applyIndexChain` (builds a backing-sharing view; not present in current `src/`) -> target: `src/backend/codegen.zig`, `src/runtime/interpolation.zig`.
- `src/parser.zig`: `parsePrimaryExpr` (1258, tuple/list literals), `parseIndexAccessSuffix` (1266, the `<...>` access suffix; distinguishes `<i>` from `<start:end:step>` by the `:` sign), `parseVarDecl` (433) -> target: `src/frontend/parser.zig`, `src/frontend/ast.zig`.

## Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| `IndexError` | Index outside `[0, len)` including negative, at any nesting level of the path; slice bounds outside `[0, len]` or `end < start` | Runtime, catchable with `<catch>` |
| `RangeError` | Slice `step` smaller than 1 | Runtime |
| `TypeError` | Slice index/bound/`step` is not `int`; slicing a value that is not list/tuple (string/bytes/dict in v1); index is not `int`; sequence concatenation/ordering comparisons; concatenating a sequence with another type; writing a wrong-typed value into an established-type element cell; index access on a value that is not list/tuple/string/dict | Runtime |
| `NameError` | Reading/writing an element path through an undeclared or dete'd root | Runtime |
| Pairwise propagated errors | Comparing two sequences whose same-position elements differ in type raises `TypeError` from recursive `equals` | Runtime |

## Worked Example

```ko
[
    (1, 2, 3)~a
    int(<len>^(a))~n
    int(a<0> + a<2>)~sum
    <printf>^("n={n} sum={sum}\n")          | n=3 sum=4

    ((1, 2), (3, 4))~matrix
    <now>(99)>matrix<1<0>>
    int(matrix<1<0>>)~cell
    <printf>^("cell={cell} matrix={matrix}\n")   | cell=99 matrix=((1, 2), (99, 4))

    (1, 2) + (3, 4)~merged
    int(<len>^(merged))~mlen
    <printf>^("mlen={mlen} merged={merged}\n")   | mlen=4 merged=(1, 2, 3, 4)

    <memory>dete(a<1>)
    int(<len>^(a))~n2
    int(a<1>)~now_second
    <printf>^("after dete: n={n2} a={a} second={now_second}\n")

    (1, 2, 3, 4, 5, 6)~n
    int(n<0:3>)~sub
    <now>(99)>sub<0>
    <now>(77)>n<1>
    <printf>^("slice: sub={sub} n={n}\n")
    n<0:6:2>~evens
    <printf>^("evens={evens}\n")
]
```

Expected output: the first three lines are `n=3 sum=4`, `cell=99 matrix=((1, 2), (99, 4))`, `mlen=4 merged=(1, 2, 3, 4)`; the last line is `after dete: n=2 a=(1, 3) second=3` because the middle element was removed and the last element shifted up into position 1. The two slice lines are `slice: sub=(99, 77, 3) n=(99, 77, 3, 4, 5, 6)` (writing `sub<0>` edits `n<0>`, and writing `n<1>` is immediately visible through `sub`) and `evens=(99, 3, 5)`.

## Known Limitations

- No empty-sequence literal besides the empty slice, no string/bytes/dict slicing in v1, no negative or reversing `step`: all element processing is hand-written loops using indices and `<len>^(...)`.
- `(5)~a` (one element) and the grouping parenthesis `(5)` in an expression are very similar syntaxes - when a one-element sequence must be certain, build it by concatenating with a sequence or verify by `<len>` in tests instead of inferring from parenthesis shape.

## Test Checklist

1. Literals and access: one-element sequences built by concatenation, nested sequences read correctly level by level, computed dynamic indices, negative and `>= len` indices are `IndexError` at exactly the failing level.
2. Cloning and ownership: reading an element yields an independently editable copy that does not change the origin; `+` concatenation does not modify either operand; writing through an element path changes exactly that cell and keeps its address.
3. Element freeing: `dete` on one element removes it from the sequence (length drops, later elements shift and keep their cell addresses), `dete` on the whole sequence recursively destroys every child cell.
4. Mathematics: recursive pairwise equality, including tuple-vs-list; concatenation yields a new sequence in the right order; ordering comparisons and type mixing are `TypeError`; the empty sequence (when produced by an operation) is falsy.
5. Element types: writing a wrong type into a typed element is `TypeError` and keeps that element old value.
6. Slicing: bounds default when omitted, `step > 1` maps to exactly the origin cells, the empty slice is valid, out-of-range bounds are `IndexError` and `step < 1` is `RangeError`; editing through a slice changes the origin sequence and vice versa; `dete` on a slice variable does not destroy origin elements; a slice of a slice composes coordinates correctly.