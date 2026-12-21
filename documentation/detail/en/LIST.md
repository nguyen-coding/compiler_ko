# Sequences (List/Tuple) - Detail

Detailed companion to `SPECIFICATION.md` Sections III.2 (composite structures) and III.4 (index access). This is the **target design** for the `.ko` sequence type (not yet fully implemented): every rule below is the design standard for implementing and testing against, including points SPEC leaves open, which are decided explicitly in this file (**design decisions**). Related files: the overall type system in `TYPE.md`; memory cells/elements and cloning in `MEMORY-ko.md`; writing straight through addresses in `NOW.md`.

## Overview

Tuples and lists are **one and the same sequence domain** (**design decision** settled in TYPE.md): a finite ordered sequence of arbitrary `.ko` values, including nested ones. There is no type distinction between "tuple" and "list" at the semantic level - how a literal is written makes no difference when reading, comparing or concatenating. Each element lives in its own cell (MEMORY-ko.md); a sequence holds its elements' cell identifiers in order, not inline value copies.

## Syntax

- Literal: `(<element>, <element>, ...)` placed after `~<name>` as a declaration, e.g. `(1, 2, 3)~a`; elements are **expressions** and may themselves be nested sequences: `((1, 2), (3, 4))~matrix`, `(1('a', 'b'))~list`.
- Access: `<variable><<index>>` with the index an `int` expression (computed at run time): `a<0>`, `matrix<1<0>>`. Indices count from 0.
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
```

## Mathematical Logic

- **Value domain:** finite ordered sequences; `len` is the number of direct elements (a nested element counts as one).
- **Access `<i>`:** the index `i` lies in `[0, len)`; negative or `>= len` is `IndexError`. Nested access evaluates left to right: `matrix<1<0>>` is element 0 of element 1. A read result is a **clone** of the element at read time - editing the read-out copy does not edit the original element; to edit the original element, write through the path with `<now>` (below).
- **Equality:** two sequences are equal when lengths are equal and every corresponding element pair is equal recursively (per each element type's `equals`). Tuples and lists compare against each other because they are one domain.
- **Concatenation `+`:** the result is a **new** sequence of all left-operand elements followed by all right-operand elements, each element cloned into a fresh element cell of the result; both operands stay unchanged.
- **Ordering:** `<`, `>`, `<=`, `>=` on sequences are unsupported (`TypeError`) - only equal/not-equal are defined.
- **Truthiness:** true when `len > 0`; the empty sequence is false.

## Ownership and Element Operations

- Each element has its own cell when the sequence is created (literal, `+` concatenation, cloning): once evaluated, content is moved/cloned into its element cell and the temporary is freed (MEMORY-ko.md).
- **Reading** through an index (`a<0>` as a value) returns a clone of the element - independent of the origin cell.
- **Writing** through an element path with `<now>(<new value>)>seq<1<0>>` writes straight into exactly that element's cell (the element's address is unchanged), under the element cell's type check per NOW.md (an element cell whose type is established from the literal accepts only that same type).
- **Freeing an element** with `<memory>dete(seq<1>)`: destroys that element's cell (freeing its content recursively) and **removes the element from the sequence** - later elements shift up one position, length drops by 1, and the remaining elements' cells keep their identity (they are separate cells, not array positions). No `null` placeholder is kept.
- **Freeing a whole sequence** with `dete` on the variable holding it: recursively destroys every element cell, then the containing block; the variable disappears entirely like every other variable.

## Responsible Functions in src

- `src/value.zig`: `Value.add` (181, `.tuple, .list` branch concatenating sequences), `Value.equals` (129, `.tuple, .list` branch comparing elements recursively), `Value.toBool` (113, `.tuple, .list` branch = `len > 0`), `Value.clone` (350, deep-copies each element into fresh cells), `Value.deinit` (20), `Value.print` (63) -> target: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateLiteral` (68, builds tuples/lists from literals), `evaluateIndexAccess` (971, `.tuple, .list` branch: clones the element or raises `IndexError`, a non-`int` index is `TypeError`), `applyIndexChain` (342, nested `matrix<1<0>>` access), `printInterpolatedSegment` (154, prints index access inside `<printf>` interpolation) -> target: `src/backend/codegen.zig`, `src/runtime/interpolation.zig`.
- `src/parser.zig`: `parsePrimaryExpr` (1258, tuple/list literals), `parseIndexAccessSuffix` (1266, the `<...>` access suffix), `parseVarDecl` (433) -> target: `src/frontend/parser.zig`, `src/frontend/ast.zig`.

## Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| `IndexError` | Index outside `[0, len)` including negative, at any nesting level of the path | Runtime, catchable with `<catch>` |
| `TypeError` | Index is not `int`; sequence concatenation/ordering comparisons; concatenating a sequence with another type; writing a wrong-typed value into an established-type element cell; index access on a value that is not list/tuple/string/dict | Runtime |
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
]
```

Expected output: the first three lines are `n=3 sum=4`, `cell=99 matrix=((1, 2), (99, 4))`, `mlen=4 merged=(1, 2, 3, 4)`; the last line is `after dete: n=2 a=(1, 3) second=3` because the middle element was removed and the last element shifted up into position 1.

## Known Limitations

- No empty-sequence literal, no slicing, no ready-made loop concatenation: all element processing is hand-written loops using indices and `<len>^(...)`.
- `(5)~a` (one element) and the grouping parenthesis `(5)` in an expression are very similar syntaxes - when a one-element sequence must be certain, build it by concatenating with a sequence or verify by `<len>` in tests instead of inferring from parenthesis shape.

## Test Checklist

1. Literals and access: one-element sequences built by concatenation, nested sequences read correctly level by level, computed dynamic indices, negative and `>= len` indices are `IndexError` at exactly the failing level.
2. Cloning and ownership: reading an element yields an independently editable copy that does not change the origin; `+` concatenation does not modify either operand; writing through an element path changes exactly that cell and keeps its address.
3. Element freeing: `dete` on one element removes it from the sequence (length drops, later elements shift and keep their cell addresses), `dete` on the whole sequence recursively destroys every child cell.
4. Mathematics: recursive pairwise equality, including tuple-vs-list; concatenation yields a new sequence in the right order; ordering comparisons and type mixing are `TypeError`; the empty sequence (when produced by an operation) is falsy.
5. Element types: writing a wrong type into a typed element is `TypeError` and keeps that element's old value.