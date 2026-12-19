# IR (Intermediate Representation) - Detail

Detailed companion to `SPECIFICATION.md` Section IV.7 (algorithms/architecture), XVI (compilation pipeline) and XVII.2 (project tree). This is the **target design** for `.ko` IR (not yet fully implemented): every rule below is the design standard for implementing and testing against. Related files: memory cells and auxiliary variables in `MEMORY-ko.md`; the runtime call contract in `ABI.md`; loop optimization in `LOOP.md`; the file tree in `file-organization.md`.

## Overall Decision: Hybrid SSA (SSA Values + Memory Cells)

IR is **loosely typed SSA** made of two explicitly distinguished kinds of values:

- **SSA values (`ValueId`):** results of pure expressions (arithmetic, comparisons, constants, temporary operation results) - each value is defined exactly once and obeys the domination rules in the Dominance section. This is the part loop optimization and register allocation consume.
- **Memory cells (`CellId`, still a `ValueId` with type `cell`):** cells of variables/elements/fields that the program can address (`<memory>^`), free (`dete`), or write through across scopes via `$` - these cells are **not** SSA-converted into a fresh version per assignment. A `.ko` name always lowers to a cell; reading a value is `load_cell`.

Rejected alternatives: lowering AST straight to machine code with no IR (no CFG/pass manager for loop optimization and checking), and pure SSA for named variables (cannot naturally represent the stable address of `<memory>^`/`$` references/keeping a cell across loop iterations).

## Module, Function and Basic Block Structure

```text
IrModule
  functions[]           ; one IrFunction per function/method/module entry (main)
  string_pool[]         ; shared string constants, indexed by ConstId
  classes[]             ; class metadata: name, fields (name + cell type), methods (name -> function id)
IrFunction
  name, signature       ; parameters are entries {name, kind: value|cell, type}
  blocks[]              ; BasicBlock; first element is the entry block
  handlers[]            ; the function's catch table: {error_type, landing_block}
  next_value_id         ; monotone ValueId counter within the function
BasicBlock
  id, label             ; numeric id + readable label for dump/debug
  phis[]                ; only at the head of the block
  insts[]               ; ordinary instructions in order
  term                  ; exactly one terminator at the end of the block
```

- Each `.ko` file lowers to exactly one `IrModule`: one function for the main block, one function per function declaration, one function per method (method function names include the class, e.g. `Monster.take_damage`); native modules have no IR of their own - they enter through the export table in ABI.md.
- A `BasicBlock` is a straight-line instruction sequence with no control instructions in the middle: entry is at the block head (or by a jump from a predecessor), exit only through its single terminator. The entry block is the first block and has no predecessor.

## IR Type System

An SSA value's type is a **lattice level** (type lattice), from concrete up to `any` (unknown - a dynamic runtime `KoValue`, see ABI.md):

| Type | Meaning | Notes |
|------|---------|-------|
| `never` | Unreachable (bottom) | Result of a block ending in `unreachable`/`resume` |
| `int`, `freal`, `booling`, `byte` | Scalar arithmetic/logic | From literals and same-type operations |
| `string`, `bytes` | UTF-8/byte sequences | `len`/concat preserve the type |
| `list`, `dict` | Containers | Element types are not locked at the IR level (runtime carries the data) |
| `instance(<Class>)` | Object of a specific class | Used to resolve methods at compile time when statically known |
| `null`, `none` | The two special states from TYPE.md | Produced only by `load_cell` of a cell in that state / the `none` constant |
| `cell` | Memory-cell pointer (not a `.ko` value) | Only used as an operand of cell instructions; never escapes IR as a program value |
| `any` | Unknown (top) | Join of two different types at a phi; most `load_cell` values from not-yet-typed cells |

Join at a phi: two identical types yield that type; `never` vanishes; everything else yields `any` (exception: `instance(A)` with `instance(B)` of different classes also yields `any`). Assignment compatibility when writing into a cell uses the cell's established type per NOW.md, never the IR lattice to coerce implicitly.

## Instruction and Terminator Representation

```zig
pub const ValueId = u32;
pub const BlockId = u32;
pub const Operand = union(enum) { value: ValueId, konst: ConstId, block: BlockId };

pub const IrInst = struct {
    op: Opcode,
    result: ?ValueId,          // null for instructions producing no SSA value (store_cell)
    operands: [3]Operand,      // at most 3 operands; overflow goes to the per-opcode side table
    aux: AuxData,              // name/key/constant/class per opcode (index into the module side table)
    span: Span,                // source position for diagnostics
    may_error: bool,           // the instruction may raise a runtime error -> codegen inserts a status check
};

pub const Phi = struct { result: ValueId, incoming: []const PhiInput };
pub const PhiInput = struct { block: BlockId, value: ValueId };

pub const Terminator = union(enum) {
    ret: ?ValueId,             // return from the function (null = fell off the body, returns null)
    br: BlockId,               // unconditional jump
    cond_br: struct { cond: ValueId, then_block: BlockId, else_block: BlockId },
    resume,                    // propagate the error to the caller (no matching handler)
    unreachable,               // block semantically never reached
};
```

### Opcode Table

| Group | Opcode | Operands / result | Semantics and errors |
|-------|--------|-------------------|----------------------|
| Constants | `const_int`, `const_freal`, `const_bool`, `const_string`, `const_none` | `aux` = the constant (strings via the pool); SSA result | Produce scalar values; `const_string` creates a fresh owned string each time the instruction executes |
| Memory cells | `alloc_cell` | `aux` = cell name/type; result of type `cell` | Creates a cell for one declaration/auxiliary variable in the current IR scope |
| | `load_cell` | `cell` operand; result `any`/the cell's type | Reads the cell's content (cloned out as a temporary value); a `null` cell yields the `null` value - reading an unassigned `null` *name* is already blocked at the name layer before this instruction |
| | `store_cell` | `cell` operand, value; no result | Replaces the cell's content (the `<now>`/parameter-write semantics): the new value is fully evaluated before the old content is freed and the new one installed; target-type errors are caught by the earlier check |
| | `ref_field` | Instance value operand, `aux` = field name; result `cell` | The `$instance~field` path taking the real field cell; missing field is `MemberError` |
| | `ref_index` | Container operand, index/key; result `cell` | The element/dict-entry cell for write paths; out of range is `IndexError`, a missing intermediate key is `KeyError` (a missing final dict key is created by `store_cell` to a new target - see Lowering) |
| Arithmetic | `add`, `sub`, `mul`, `div`, `rem` | Two scalar operands; result `int`/`freal` per operands | `int` overflow-checked (`OverflowError`), division/remainder by zero is `DivideByZeroError`; wrong types are `TypeError`; `may_error=true` |
| | `neg` | One operand | Negates a number; overflow on `-INT64_MIN` is `OverflowError` |
| Comparisons | `cmp_eq`, `cmp_ne`, `cmp_lt`, `cmp_le`, `cmp_gt`, `cmp_ge` | Two operands; result `booling` | Strict typing per TYPE.md; recursive comparison for list/dict, identity for instances |
| Logic | `to_bool` | One operand; result `booling` | Shared truthiness (IFELSE.md); `&&`/`%%` are **not** opcodes - lowering turns them into short-circuit blocks with a phi booling result |
| Containers | `make_list` | Element operands; result `list` | Creates a new sequence; elements are cloned into their own element cells |
| | `make_dict` | `aux` = side table of (key constant/expression, value) pairs; result `dict` | Loads entries one by one; a duplicate key's later entry overwrites the earlier one |
| | `index_load` | Container, index/key; result is a clone of the element | Reading as a value (kept distinct from `ref_index` when only reading); bounds/key errors as above |
| | `len_of` | One container/string/bytes operand; result `int` | `<len>`; other types are `TypeError` |
| Calls | `call_user` | `aux` = function id; value arguments as operands | Calls a compile-time-known function; wrong argument count is `ArgumentError` detected by lowering/codegen before the call |
| | `call_method` | First operand is the instance, `aux` = method name, remaining operands are arguments | Resolves the method by the instance's class at run time (dynamic instance) or statically when the type is known |
| | `call_runtime` | `aux` = runtime function name (per ABI.md); value/`cell` operands per function | System tags executed by the runtime: `<printf>`, `<input>`, `<encode>`, `<len>`, `<memory>` address-of, `<enone>`, `type()` |
| | `call_module` | `aux` = module alias; argument operands | A `<$alias>(...)` call to a native module export under ABI.md |
| Conversion / copying | `clone` | One operand; result is a deep copy | Lowered explicitly at every auxiliary-variable creation point (ordinary arguments, index reads, returns...) so passes/codegen see ownership costs clearly |
| | `convert` | `aux` = explicit target type; one operand | Only for explicit declaration casts (`int(x)`, `bytes(x)`...); never arises from implicit conversion |
| Exceptions | `landing` | Only as the first instruction of a landing block; result is the error value | Marks the entry point when a `may_error` instruction fails; codegen links it to the status check after the corresponding instruction |

### Terminators and CFG

- Every block ends with exactly one terminator; `ret`/`resume`/`unreachable` have no successors, `br` has one, `cond_br` has two. Predecessor/successor relations are derived from terminators, computed by the CFG analysis (`cfg.zig`), and not redundantly stored in blocks.
- Critical edges (the source block has several successors and the target block has several predecessors) are split into empty intermediate blocks before phi value updates are inserted - lowering's builder splits automatically, and the `loop_simplify` pass splits any remaining edges before loop optimization.
- Natural loops are recognized from back edges to a block that dominates its own head; the loop header is that dominating block (used by unrolling at the pass layer).

## Phis and SSA Rules

- A `phi` appears only at a block head; each `phi` has exactly one incoming entry per predecessor and defines a single `ValueId` used in the block and in blocks it dominates.
- An incoming phi value must be defined at the end of the corresponding predecessor block (or be that predecessor's own phi) - this check runs at every verification.
- Lowering creates phis for: short-circuited `&&`/`%%` expression results across blocks, pure temporaries jointly used after an if/elif/else chain where every branch assigns them (at the `.ko` name level, assignment to a named variable goes through `store_cell` into a cell - phis are only needed for pure SSA temporaries), and loop accumulators optimized into pure SSA form when a pass proves it safe.

## Lowering from AST

Builder API (`ir.zig`): `createBlock`, `setInsertBlock`, `emit(op, operands, aux)`, `emitTerminator` - every block is created explicitly, there are no implicit jumps. Main lowering rules:

| AST construct | IR lowering |
|---------------|-------------|
| Variable declaration `<type>(expr)~name` | `alloc_cell`, then evaluate expr (through `convert` when an explicit declaration cast applies) and `store_cell` |
| Reading a variable name | `load_cell` from the resolved cell (there are no same-named SSA variables - every `.ko` name is a cell) |
| `<now>(expr)>target` | Resolve the target to a `cell` (`ref_field`/`ref_index`/variable cell/`$` parameter), evaluate expr, target type checking is the already-run semantic layer's job, then `store_cell` |
| if/elif/else chain | cond_br pyramid: one check block per condition, one separate block per branch body, all exits converge on the continuation block; skipped conditions emit no instructions |
| `&&` / `%%` | Left-operand check block, cond_br to the right-operand evaluation block or to a constant-result block; both routes converge with a booling `phi` |
| Bounded for loop | Entry block locks start/step/end into hidden cells; header block compares the loop variable's cell against the bound; body; step-addition block via `add`+`store_cell`; back edge to the header |
| While loop | Header block holds `to_bool` of the condition then cond_br to body/exit; body; back edge to the header |
| Ordinary function call | Evaluate arguments at the call site; ordinary parameters add a `clone` into the callee's auxiliary variable, `$` parameters pass the argument's `cell` directly; then `call_user` |
| `<catch>` in a function | Each catch generates a landing block headed by `landing`, linked into the function's `handlers[]` in scan order; a failed `may_error` instruction jumps to its linked landing block at the codegen layer |

## Dominance

- `dominance.zig` computes the dominator tree with the Cooper iterative algorithm (reverse postorder + finger intersection) per function: it yields each block's `idom`, dominated sets and **dominance frontiers** (for future pass phi placement).
- Domination definition: block A dominates block B when every path from the entry to B passes through A; the entry block dominates every other block; a block dominates itself. A natural loop's back edge is an edge to a block dominating its own head.
- Analyses are computed lazily by function version: every pass mutation bumps the function version and marks analyses (CFG, dominance) dirty to be recomputed when the next pass needs them.

## Verification

`verify.zig` runs after lowering and after every transforming pass (the pass manager enforces this), reporting compile errors with the offending instruction's `span`. Minimum checks:

1. Structure: a non-empty block has exactly one terminator, at its end; the entry block exists and has no predecessor; every successor id points at an existing block.
2. SSA: every result `ValueId` is defined exactly once; every use (including terminator uses) is dominated by its definition, except phi uses counted at the end of the predecessor block.
3. Phis: only at block heads; incoming count equals predecessor count; incoming block ids match the predecessor set exactly; incoming value types are lattice-compatible (a join other than `any` must be consistent).
4. Cells: operands of `load_cell`/`store_cell`/`ref_*` must be values of type `cell`; an `alloc_cell` is not used after its owning scope ends per the static scope check of the semantic layer (already run before lowering).
5. Calls: correct argument count per signature (`call_user`), `$` parameters receive `cell` operands, landing blocks in `handlers[]` exist and begin with `landing`.
6. Loops: a natural-loop header block has no phi using a value undefined outside the loop (except the incoming entry from the outside predecessor).

## Pass Manager

Pass interface: each pass declares a `name`, its required analyses (`cfg`, `dominance`), and whether it changed IR so the pass manager can invalidate related analyses. Standard pipelines:

| Level | Pass sequence |
|-------|---------------|
| `-O0` | `verify` (after lowering) -> final assembly (no optimization) |
| `-O1` (default) | `verify` -> `cfg`/`dominance` -> `loop_simplify` (split critical edges, build natural loops) -> loop-optimization passes from `loop_engine/loop.zig` (unroll when provably semantics-preserving) -> final `verify` -> hand off to the backend |

Register allocation and machine emission are **not** in the IR pass manager: they are the backend stage consuming final IR plus the already-computed analyses (see ABI.md and the Backend section in `file-organization.md`). Every transforming pass must pass `verify` to be kept - the pass manager automatically rolls back to the pre-pass IR copy if post-pass verification fails, and reports a compile error instead of silently using broken IR.

## Example: IR Dump of an Accumulating Loop

```text
fn sum_to(n: int) -> int
entry:
  %acc0 = const_int 0
  %i_cell = alloc_cell aux="i"
  store_cell %i_cell, %acc0
  br header
header:
  %acc = phi [%entry: %acc0, %body: %acc1]
  %iv = load_cell %i_cell
  %done = cmp_gt %iv, %n
  cond_br %done, exit, body
body:
  %acc1 = add %acc, %iv        ; may_error (overflow)
  %one = const_int 1
  %next = add %iv, %one        ; may_error (overflow)
  store_cell %i_cell, %next
  br header
exit:
  ret %acc
```

In this example the loop variable `i` is a real cell (read/written via `load_cell`/`store_cell`, the body may `<now>` it), while the pure accumulator is an SSA value with a `phi` at the header - illustrating the hybrid model exactly: only what needs a stable address is a cell, pure temporaries are SSA.

## Files in `src/ir/`

| File | Responsibility |
|------|----------------|
| `ir.zig` | Core types (module/function/block/instruction/phi/terminator), opcodes, type lattice, builder API, text dump for debugging |
| `lowering.zig` | AST -> IR lowering per the rules table above |
| `cfg.zig` | Predecessor/successor computation, critical-edge splitting, natural-loop recognition |
| `dominance.zig` | Dominator tree (idom), dominance frontiers, per-function analysis versioning |
| `verify.zig` | Full verification per the section above, the final lock before the backend |
| `pass_manager.zig` | Pass registration, required-analysis declarations, `-O0`/`-O1` pipeline runs, analysis invalidation and rollback on post-pass verify failure |

Current-state note (not the target standard): the `src/ir/` directory does not exist in the current repository - the current execution layer goes straight from the AST (the old path in `src/vm.zig`/`src/executor.zig`, plus the old bytecode backend removed from the target design). This whole file is new design for the target project tree in SPEC XVII.2; the filenames here match that tree as synchronized.

## IR Test Checklist

1. Structure: every function has an entry block, every block exactly one terminator at its end, successors/predecessors consistent; critical edges are split before phis need them.
2. SSA/phis: every value has one definition dominating all uses; phis have exactly one incoming entry per predecessor and correct lattice joins; long `&&`/`%%` chains yield a correct booling phi at the convergence block.
3. Cells: every `.ko` name access goes through `load_cell`/`store_cell` on a valid `cell`; `$` parameters carry `cell`, ordinary parameters carry cloned values; `ref_field`/`ref_index` produce `cell` only for write/address paths.
4. Loops: the header checks before the first iteration; step addition reads the variable after the body; a zero step is blocked at the semantic/runtime layer per LOOP.md; unroll passes do not change side-effect order or the iteration at which errors arise.
5. Exceptions: every `may_error` instruction has a route to a landing block; every landing block is reachable from its own function's handlers; verification runs after every transforming pass with rollback on failure.
6. Analyses: dominators of nested loops and nested if/elif/else chains are correct by the path definition; editing IR dirties analyses for exactly that function's version without recomputing other functions unnecessarily.