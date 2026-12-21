# Runtime/Native Code Generation ABI Contract - Detail

Detailed companion to `SPECIFICATION.md` Sections XVI (execution model) and XVII (target architecture), `IR.md` (IR instructions that call into the runtime) and `MEMORY-ko.md` (memory cells/ownership). This is the **target design** for the ABI of the not-yet-implemented version: every rule below is the design standard for implementing and testing on all three sides - compiler-generated machine code, the linked runtime library, and native modules loaded at run time.

## Principle: the runtime is a service library, not an interpreter

The target design has no VM and no interpreter: `.ko` statements are lowered to IR and then emitted directly as machine code running on the CPU. The runtime library (`src/runtime/`) is **linked into the executable** and provides only the services that generated code cannot reasonably implement inline: heap allocation/freeing, container operations, system tags that need IO/the system (`<printf>`, `<input>`, `<encode>`, `<len>`, `<memory>`, `<enone>`), member/module lookup, and error information for landing pads. The runtime **never re-executes `.ko` statements**, never walks AST/IR at run time, and does not own control flow - every branching/loop/catch decision lives in the generated machine code. Native modules loaded at run time are Zig libraries exporting this same ABI, not a second interpreter.

Three parties participate in the ABI:

| Party | What it is | Runs where | Its memory |
|-------|------------|------------|------------|
| Generated code | Native machine instructions emitted from IR by the backend | Inside the `.ko` program process | Only the value cells on its own stack frames |
| Runtime library | Zig `callconv(.c)` library linked statically into the executable | Same process | The runtime cell store (MEMORY-ko.md, Three Separate Memory Domains) |
| Native module | Zig shared library loaded by the loader, exporting functions under this ABI | Same process, loaded at run time | Its own internal allocator (see Native Modules) |

## Value Representation: `KoValue`

Every `.ko` value crossing between generated code and the runtime lives in one fixed C struct:

```c
typedef struct {
    uint32_t tag;        // KoTag below
    uint32_t _pad;
    union {
        int64_t i64;     // int, booling (0/1), byte (0..255)
        double  f64;     // freal
        void*   ptr;     // string/bytes/list/dict/instance/function/error
    } as;
    uint64_t len;        // string/bytes: byte count; list: element count; dict: entry count; otherwise: 0
} KoValue;               // 24 bytes, align 8 on every supported target
```

The fixed 24-byte/align-8 size is part of the ABI for current targets (x86_64 under both System V/Windows and AArch64 give the same layout for this struct) - emitted code relies on these constants instead of deriving them from the target ABI.

| Tag | Value | `as.ptr` points to | `len` |
|-----|-------|--------------------|-------|
| `KO_NULL` | 0 | — | 0 |
| `KO_NONE` | 1 | — | 0 |
| `KO_INT` | 2 | — (`as.i64`) | 0 |
| `KO_FREAL` | 3 | — (`as.f64`) | 0 |
| `KO_BOOLING` | 4 | — (`as.i64` is 0/1) | 0 |
| `KO_BYTE` | 5 | — (`as.i64` in 0..255) | 0 |
| `KO_STRING` | 6 | Runtime-owned UTF-8 byte buffer | Byte count |
| `KO_BYTES` | 7 | Runtime-owned byte buffer | Byte count |
| `KO_LIST` | 8 | Array of element cell ids (slot ids) | Element count |
| `KO_DICT` | 9 | Key -> value slot id hash table (runtime-internal) | Entry count |
| `KO_INSTANCE` | 10 | Object header: `{class_id, module_binding, deinit_fn, fields}` owned by the runtime | 0 |
| `KO_FUNCTION` | 11 | Function/method descriptor bound to an instance (when bound) | 0 |
| `KO_ERROR` | 12 | Error header: `{type, code, line}` as runtime-owned strings | 0 |

Scalar kinds live inside the struct itself; every owned kind is a pointer to a block owned by the runtime (or by a module, for module instances) - generated code **never** interprets block contents directly; every operation goes through the runtime functions in the table below under the ownership rules in Ownership.

## Calling Convention (KO-ABI v1)

**Design decision:** every runtime/module call follows one uniform shape, independent of how a 24-byte `KoValue` struct would be register-classified on each target:

- Runtime/module functions have the form: `KoStatus <fn>(KoValue* out, const KoValue* args, ...)` - `out` is a result cell **allocated by the caller on its own stack** (a standardized sret model for all targets); `args` is an array of `KoValue` values prepared by the caller.
- `KoValue` arguments are always passed **by pointer** (including scalars) - avoiding divergent register classification of a 24-byte struct across System V, Windows x64 and AArch64. Internal scalar-only runtime helpers (raw block allocation, lengths) take integer arguments directly under the target C ABI.
- The call itself uses the **target C ABI** for pointer/integer argument registers: the table below is what the backend must follow when emitting a call; runtime and modules compiled with Zig `callconv(.c)` match it by default.

| Target | First pointer/integer arguments | Stack alignment at call | Notes |
|--------|--------------------------------|--------------------------|-------|
| x86_64 System V | `rdi, rsi, rdx, rcx, r8, r9` | 16 bytes | `rax` = number of vector registers (always 0 for KO-ABI calls) |
| x86_64 Windows | `rcx, rdx, r8, r9` + 32-byte shadow space reserved in the frame | 16 bytes | Shadow space reserved by `stacklayout.zig` in every frame that makes calls |
| AArch64 (AAPCS64) | `x0..x7` | 16 bytes | Register-pair returns are unused because results go through `out` |

- Return data travels on two separate channels: **status** in the C ABI integer return register (`KoStatus`, see Error Handling), and **data** in the `out` cell - no value is returned through register pairs or vector registers outside the rules above.
- Saved/volatile registers follow the target C ABI: the backend register allocator (`regalloc.zig`) must not keep live values across a call in that target's caller-saved registers.
- Reference (`$`) parameters follow this same shape, except the `KoValue` in the argument array is a **pointer to the original argument's cell** instead of a copy - the `tag` in that cell may differ; a `$` parameter passes `KoValue*` to the very cell instead of to a temporary clone cell.

## Runtime Function Table Called by Generated Code

Generated code calls only the following functions (prefix `ko_rt_`); anything outside this table must be emitted as inline machine code by the backend when it can prove equivalence:

| Function | Abbreviated signature | Role |
|----------|-----------------------|------|
| `ko_rt_clone` | `(out, src)` | Deep-clone a value into `out` (auxiliary-variable creation point) |
| `ko_rt_free_content` | `(value*)` | Free a cell's content and set the cell to `KO_NULL` |
| `ko_rt_alloc_string` / `ko_rt_alloc_bytes` | `(out, srcText or size)` | Create a new owned string/byte buffer |
| `ko_rt_make_list` / `ko_rt_make_dict` | `(out, elems, count)` | Build a container, cloning each element into new cells |
| `ko_rt_index_load` | `(out, container, index)` | Read an element by index/key (cloned out). On `KO_ERROR`, the string keys `"type"`/`"code"` yield the matching string and `"line"` yields `KO_INT` (how the three `error<"type">`... reads of the error binding in `CATCH.md` lower); another string key returns `KO_KEY_ERROR`, a non-string index returns `KO_TYPE_ERROR` |
| `ko_rt_ref_index` | `(container, index, &status) -> KoValue*` | Return a pointer to the real element/entry cell for write paths |
| `ko_rt_ref_field` | `(instance, name, &status) -> KoValue*` | `$instance~field` path: pointer to the real field cell inside the instance |
| `ko_rt_len` | `(out, value)` | Length for `<len>` |
| `ko_rt_encode` | `(out, string, encoding_id)` | `<encode>` producing `KO_BYTES` |
| `ko_rt_write_text` / `ko_rt_write_formatted` | `(text)` / `(value, spec_id)` | Write to stdout through the output buffer (PRINT.md) |
| `ko_rt_input_read` | `(out, prompt_or_null, target kind)` | Read one line and parse it into the target kind (INPUT.md) |
| `ko_rt_type_name` | `(out, value)` | `type()` and `<type>` |
| `ko_rt_error_info` | `(out)` | Package the last failed call's error as a `KO_ERROR` for the landing pad |
| `ko_rt_module_call` | `(out, binding, export_name, args, argc)` | Used only at load/lookup time; later calls invoke the resolved export pointer directly |

Pure scalar IR instructions (`add`, `cmp_*`, `to_bool` when the type is statically known) are emitted by the backend as equivalent machine instructions with overflow/type checks instead of runtime calls - the runtime joins in only when a dynamic value forces a run-time type check, in which case the backend emits a call to the corresponding arithmetic helper from this table (same `out`/`args` shape) and consumes its `KoStatus`.

## Error Handling

- Every runtime/module function returns `KoStatus` (typedef `int32_t`): `0` is success; other codes carry the exact `.ko` error names so landing pads can match `<catch>` without remapping:

```c
enum { KO_OK=0, KO_TYPE_ERROR=1, KO_INDEX_ERROR=2, KO_KEY_ERROR=3, KO_NAME_ERROR=4,
       KO_MEMBER_ERROR=5, KO_CALL_ERROR=6, KO_ARGUMENT_ERROR=7, KO_OVERFLOW_ERROR=8,
       KO_DIVIDE_BY_ZERO=9, KO_END_OF_INPUT=10, KO_PARSE_ERROR=11, KO_MEMORY_ERROR=12,
       KO_LOOP_ERROR=13, KO_RANGE_ERROR=14, KO_IO_ERROR=15, KO_OUT_OF_MEMORY=16,
       KO_IMPORT_ERROR=17, KO_RUNTIME_ERROR=18, KO_STACK_OVERFLOW=19 };
```

- On a non-`KO_OK` status: `out` (if any) is set to `KO_NULL`, no ownership transfers, and detail (type/code/line) is obtained only through one subsequent `ko_rt_error_info` call - the runtime keeps the last error inside the cell store's internal state, with no global state exposed through the ABI.
- Generated code checks the status **immediately after each `may_error` call** and branches straight to the linked landing block from IR; the runtime never jumps on its own, never prints diagnostics, never uses host-language exceptions, and never lets an error escape across a module boundary untrapped.
- The `error` binding inside a `<catch>` body holds exactly the `KO_ERROR` value `ko_rt_error_info` built for the matched landing pad; the runtime builds **no** extra view `KO_DICT` for it - every field access on the binding goes through `ko_rt_index_load` on the `KO_ERROR` as described in this function table row (see `CATCH.md`, Intrinsic `error` Variable).
- **Process-level failure (design decision):** `KO_STACK_OVERFLOW` (19) is never returned to a landing pad - it is the internal state of the process-failure path: the runtime places a guard on the main thread stack, and when recursion hits the guard (or core runtime memory such as the cell store cannot grow any further - reported at the diagnostic layer as `OutOfMemory`) no landing pad or handler can run any more, so the runtime writes the diagnostic block directly (`StackOverflow [E1021]` / `OutOfMemory [E1014]`, code group in `STDERR.md`) with one direct write to fd 2 that allocates nothing, then ends the process with exit code 5 (exit-code table in `CLI.md`) - no signal-based `abort()`, no user `deinit` or cleanup runs. Distinct case: a single **value** allocation failing cleanly (the allocator returns null for exactly that allocation) is still a normally catchable `KO_OUT_OF_MEMORY` handled by the landing pad, becoming exit 3 only when nobody catches it.

## Ownership Rules

| Situation | Owner | The other side |
|-----------|-------|----------------|
| The `out` cell when a function returns `KO_OK` | Caller owns the cell and everything it points to | Callee keeps no reference to the result |
| `KoValue*` arguments | Caller - values are borrowed during the call | Callee only reads; keeping a value long-term requires cloning it (into its own cell) |
| A `store_cell` target (via `<now>`) | The target cell receives a clone of the new value | The caller's temporary is freed after installation completes |
| `ko_rt_free_content(cell)` | Delegates freeing to the runtime; the cell becomes `KO_NULL` | The old content pointer loses validity at this call |
| Cell pointer from `ko_rt_ref_field`/`ko_rt_ref_index` | The original cell keeps ownership of the field/element | Generated code only borrows the pointer within the statement resolving that path |
| Results from a native module | The caller (program-side runtime) once the module allocated through the runtime allocator via the API table | The module keeps no ownership and does not free after returning |
| Module internals | The module, for all of its internal state | No internal pointer crosses the ABI except the declared instance header |

## Native Modules

- A native module is a Zig shared library exporting two entry points: `ko_module_info()` returns an info table (name, ABI version, export table of names and function pointers) and `ko_module_init(const KoRuntimeApi*)` receives the runtime function table. The loader checks `KO_ABI_VERSION` matches before accepting the module - a mismatch is an `ImportError` at load time and no module function is ever called.
- `KoRuntimeApi` is the versioned function-pointer table the runtime passes to the module at init: the allocation functions for values crossing outward (`alloc_string`, `alloc_bytes`, `clone`, `free_content`, `make_list`, `make_dict`, ...) plus the version constant. **Every value a module returns across the ABI must be allocated through these functions** - that is the ownership boundary: from return on, the program-side runtime owns it and frees it via `ko_rt_free_content`.
- Conversely, the module's internal state (caches, private buffers, its own control structures) uses an allocator the module creates at init - that allocator never allocates a block handed across the ABI. This distinction is exactly the three memory domains in MEMORY-ko.md: compiler memory, running-program memory and module-internal memory are separate domains, meeting only at blocks whose ownership has been transferred as above.
- A module must not free itself while the process is alive outside its own functions; dynamic unload does not exist in ABI v1 (**design decision**) - a loaded module lives until process exit, at which point the runtime calls declared `deinit` hooks (if any) in reverse load order.
- Instances created by a module use the `KO_INSTANCE` header with `module_binding` pointing at the owning module and `deinit_fn` so the runtime frees the correct domain when the instance is destroyed/overwritten (see Ownership Rules).

## Backend Responsibility Split

The contract above is emitted by separate parts inside `src/backend/` (file details in `file-organization.md`):

| Module | Responsibility under this ABI |
|--------|-------------------------------|
| `codegen.zig` | Coordinator: walks final IR, decides which instructions emit directly and which become runtime/module calls in the `out`/`args` shape |
| `abi.zig` | Per-target C ABI description (argument registers, alignment, shadow space), KO-ABI v1 call frame construction and post-call status checks |
| `regalloc.zig` | Register allocation for SSA values, respecting caller-saved registers around KO-ABI calls |
| `stacklayout.zig` | Stack frame layout: local/auxiliary `KoValue` cells, outgoing argument area, spill slots, shadow space (Windows), 16-byte call alignment |
| `emit_x86_64.zig` / `emit_aarch64.zig` | Target-specific machine emission from the same call model in `abi.zig` |

## ABI Test Checklist

1. Layout: `KoValue` is exactly 24 bytes/align 8 and every tag maps to the operations in TYPE.md on both test targets; these constants are never derived from the target ABI.
2. Calls: argument count, `out` pointer, stack alignment at the call point and shadow space (Windows) are correct on every target; values live across a call never sit in that target's volatile registers.
3. Status/errors: every function returning non-zero leaves `out` as `KO_NULL`, one subsequent `ko_rt_error_info` yields the exact type/code/line, and generated code branches to the landing block of the first matching handler.
4. Ownership: balanced alloc/free counts (no leaks) after programs using nested containers, clones across many scope boundaries, `dete`, overwrites and module-returned values; ordinary parameters clone distinctly from `$` parameters passing the cell pointer straight through.
5. Modules: a mismatched `KO_ABI_VERSION` is rejected at load; values returned by a module are fully freeable by the runtime; freeing after a (non-existent) dynamic unload cannot occur because v1 has no dynamic unload.