# Dictionaries (Dict) - Detail

Detailed companion to `SPECIFICATION.md` Sections III.2 (composite structures), III.4 (index access) and IV.7.1 (algorithmic data structures). This is the **target design** for the `.ko` dict type (not yet fully implemented): every rule below is the design standard for implementing and testing against, including points SPEC leaves open, which are decided explicitly in this file (**design decisions**). Related files: the overall type system in `TYPE.md`; memory cells/elements and cloning in `MEMORY-ko.md`; writing straight through addresses and creating entries with `<now>` in `NOW.md`.

## Overview

A dict is a finite key-to-value map: each entry consists of a key cell and a value cell owned by the entry. Valid keys are only `string` and `int` (**design decision**), and every entry has a definite insertion order used for iteration and printing. Dicts have no arithmetic and no ordering - they compare for equality by entry content only.

## Syntax

- Literal: `(<key>{<value>}, <key>{<value>}, ...)` placed after `~<name>` as a declaration, e.g. `(1{'a'}, 2{'b'})~dic` (integer keys) or `('hp'{100})~stats` (string keys). Keys and values are expressions evaluated when the dict is created.
- Read access: `<variable>{<key>}` - the key is a `string` or `int` expression computed at run time: `dic{1}`, `stats{'hp'}`.
- Nested/chained access writes alternating brace groups: `table{'users'}{'name'}`, `records<0>{'id'}` - evaluated left to right per SPEC III.4.
- Writing through `<now>`: `<now>(<new value>)><entry path>` overwrites an existing entry or creates a new entry at the final step (see Writing and Creating Entries).
- The compact form `dic{1{'a'}}` is the legacy spelling of the entry with key 1; the canonical form is `dic{1}`.

### Examples

```ko
(1{'a'}, 2{'b'})~dic
string(dic{1})~va               | va = "a"
('hp'{100})~stats
int(stats{'hp'})~hp             | hp = 100
<now>('z')>dic{1}               | overwrites the entry with key 1
<now>('c')>dic{3}               | creates the new entry with key 3
string(dic{9})~missing          | KeyError
```

## Mathematical Logic

- **Value domain:** partial functions from a finite key set to values - an absent key has no value, reading it is `KeyError`, never a default.
- **Valid keys:** only `string` and `int` (**design decision**, matching the current `.dict` branch of `evaluateIndexAccess`). A dict's key type is fixed by its existing entries: adding an entry whose key type differs from the existing entries' is `TypeError` (in literals and via `<now>` alike).
- **Duplicate keys:** **design decision** - in a literal, the later entry overwrites the key's value and keeps the **first occurrence's insertion position**; writing an existing key with `<now>` likewise keeps its insertion position.
- **Iteration and printing order:** insertion order is the standard order (**design decision**). Current dicts are stored in a `StringHashMap`, so current print order follows the hash - the target must additionally record insertion order for stable, testable printing/iteration.
- **Equality:** two dicts are equal when they have the same entry count and every key's values are equal, **independent of insertion order** (`equals` iterates one dict's keys and matches each key in the other).
- **Truthiness:** true when the entry count is > 0. There is **no** arithmetic/`+` dict concatenation and no ordering comparison - every such operation is `TypeError`. The empty dict arises by only two routes: (1) deting entry by entry until an existing dict has no entries left - the holding variable still exists with 0 entries, and (2) a native module call returning an entry-less `KO_DICT` at the ABI layer (`ABI.md`); user code has no empty-dict literal (`()` is a `null` declaration) and no empty-dict constructor function. An empty dict carries no established key type: the first entry written with `<now>` afterwards fixes the key type anew (**design decision**).

## Ownership and Entry Operations

- Each entry consists of its own key cell and value cell, owned by the entry: keys and values are cloned into these cells when the dict is created. Editing the origin key after dict creation does not change the stored key (keys are copied).
- **Reading** `dic{key}` as a value returns a clone of the value cell at read time - editing the read-out copy does not edit the origin entry.
- **Overwriting an existing entry** with `<now>(<new value>)>dic{key}` writes straight into the entry's value cell (the value cell's address does not change), freeing the old content under the safe-overwriting rules (NOW.md). The new value's type must match that value cell's established type (per the target-type rules in NOW.md); a mismatch is `TypeError` and the entry stays unchanged.
- **Creating a new entry** with `<now>(<value>)>dic{new_key}`: a fresh key cell and value cell are created and the entry takes the last insertion position. Keys at intermediate steps of a longer path must already exist - only the final dict step may create an entry.
- **Freeing an entry** with `<memory>dete(dic{key})`: destroys both the key cell and the value cell of the entry and removes the entry from the dict (remaining entries keep their relative insertion order). Reading that key afterwards is `KeyError`, as if it had never existed. Deting the last entry leaves an empty dict that still exists (0 entries, falsy) rather than destroying the dict - see Truthiness above.
- **Freeing a whole dict** with `dete` on the holding variable: recursively destroys every key/value cell, then the containing block; the variable disappears entirely like every other variable.

## Responsible Functions in src

- `src/value.zig`: `Value.equals` (129, `.dict` branch matching key by key), `Value.toBool` (113, `.dict` branch: `count() > 0`), `Value.clone` (350, deep-copies keys and values into fresh cells), `Value.deinit` (20), `Value.print` (63, the dict branch printing each key-value via `printAllowNull`) -> target: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateLiteral` (68, loads `DictEntry` items into a `StringHashMap`), `evaluateIndexAccess` (971, `.dict` branch: an `int` key is converted to its decimal string for lookup in the current table, clones the value or raises `KeyError`, another key type is `TypeError`), `applyIndexChain` (342, nested `table{'users'}{'name'}` access), `printInterpolatedSegment` (154, prints key access inside `<printf>` interpolation) -> target: `src/backend/codegen.zig`, `src/runtime/interpolation.zig`.
- `src/parser.zig`: `parsePrimaryExpr` (1258, dict literals), `parseIndexAccessSuffix` (1266, the `{...}` suffix), `parseVarDecl` (433) -> target: `src/frontend/parser.zig`, `src/frontend/ast.zig` (the `DictEntry` type).

## Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| `KeyError` | Reading an absent key (including a just-dete'd key); an absent intermediate key in a nested path | Runtime, catchable with `<catch>` |
| `TypeError` | Key is neither `string` nor `int`; key type mismatched against the declared dict key type; writing a wrong-typed value into an entry's cell; arithmetic/`+`/ordering on dicts; comparing a dict against another type | Runtime |
| `NameError` | Reading/writing through an undeclared or dete'd root | Runtime |
| Pairwise propagated errors | Comparing two dicts whose same key holds differently-typed values raises `TypeError` from recursive `equals` | Runtime |

## Worked Example

```ko
[
    (1{'a'}, 2{'b'})~dic
    string(dic{1})~va
    <printf>^("va={va} dic={dic}\n")          | va=a dic={1: "a", 2: "b"}

    <now>('c')>dic{3}
    <now>('z')>dic{1}
    <printf>^("dic={dic}\n")                  | dic={1: "z", 2: "b", 3: "c"}

    ('hp'{100}, 'mp'{50})~stats
    <now>(80)>stats{'hp'}
    int(stats{'hp'} + stats{'mp'})~total
    <printf>^("total={total}\n")              | total=130

    <memory>dete(dic{2})
    <printf>^("dic={dic}\n")                  | dic={1: "z", 3: "c"}

    ('users'{(1{'name'})})~table
    string(table{'users'}<0>{'name'})~first_name
    <printf>^("first={first_name}\n")
]
```

Expected output in order: `va=a dic={1: "a", 2: "b"}`, `dic={1: "z", 2: "b", 3: "c"}` (overwriting key 1 keeps the first position, the new key 3 takes the last), `total=130`, and after deting entry key 2: `dic={1: "z", 3: "c"}`.

## Known Limitations

- No set operations (union/intersect/difference), no built-in key iteration in the language beyond your own loops over known keys: to enumerate every key, keep a parallel key sequence yourself.
- `freal`/`booling` keys and container keys are invalid in this design.
- Current print order follows the `StringHashMap` hash, not insertion order - only the target design guarantees insertion order (see Mathematical Logic).

## Test Checklist

1. Literals and access: integer and string keys read correctly; a duplicate key in a literal overwrites the value but keeps the first position; reading an absent key is `KeyError`.
2. Writing and entry creation: overwriting an existing key keeps the value cell's address and insertion position; writing a new key creates an entry at the end with a key type matching the dict; a missing intermediate key is still `KeyError` rather than auto-created.
3. Ownership: reading an entry yields a clone independent of the origin cell; editing the origin key after dict creation does not change the stored key; `dete` on one entry removes exactly that entry from the dict and keeps the remaining entries' relative order.
4. Mathematics: equality is insertion-order independent; an empty dict produced by deting every entry (or returned by a native module) is falsy, its holding variable still exists, and the next `<now>` write fixes the key type anew from its first entry; arithmetic, `+` concatenation and ordering comparisons on dicts are all `TypeError`.
5. Nesting: chains like `records<0>{'id'}` and `table{'users'}{'name'}` evaluate link by link left to right, and an error at any link raises exactly that link's error kind.