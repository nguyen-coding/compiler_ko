# .ko Language Formal Technical Specification & Architectural Manual

> This document is the normalized specification of the `.ko` language and its compiler architecture, implemented entirely in Zig.  
> Goal: future-oriented, independent of the current repository layout. The compiler and runtime are a single-language Zig codebase; two subsystems are named explicitly: the import subsystem (`import.zig`) and the loop engine (`loop.zig`), both written in Zig.

---

## I. RUNTIME ARCHITECTURE & ENGINE TARGET MAPPING

The `.ko` language operates on a **Hybrid Execution Target Engine** model.

The compiler (the conductor) receives source code, parses and analyzes it, and emits native machine code. The import and loop subsystems are compiler components (compile-time module loading and loop optimization) whose results are baked into the generated binary, which then executes directly on the CPU. There is no virtual machine and no interpreted execution at run time.

### 1. Mathematical Pipeline Model and Execution Diagram

$$\mathcal{P}: \text{SourceCode}_{.ko} \xrightarrow{\text{Lexer/Parser}} \text{AST} \xrightarrow{\text{ScopeResolver}} \text{EngineTarget} \xrightarrow{\text{Execution}} \text{State}'$$

```
+-------------------------------------------------------------------+
|                     High-Level Source Code (.ko)                   |
+-------------------------------------------------------------------+
                                   |
                                   v
+-------------------------------------------------------------------+
|        Abstract Syntax Analysis (Conductor / Compiler Core)        |
+-------------------------------------------------------------------+
                    /                                   \
                   /                                     \
                  v                                       v
+--------------------------+           +----------------------------+
|   Subsystem Import Engine|           |    Subsystem Loop Engine   |
|      (import.zig)       |           |         (loop.zig)         |
+--------------------------+           +----------------------------+
| - Dynamic Path Resolution|           | - Low-level Loop Unrolling |
| - Scope Table Ingestion  |           | - Cache Line Optimization  |
| - Module Signature Check |           | - CPU Counter Registers    |
+--------------------------+           +----------------------------+
```

### 2. Mapping Special Keywords to System Execution Files

#### A. Module Import Library: Import Subsystem Target

- **Language Directive:** `@import($<module>)~<var>`
- **Responsible Source Files:** `src/installer.zig` (installation) + the Zig import subsystem (`import.zig`)
- **Simple Explanation:** Think of the Zig import subsystem as a "Librarian". When you use the `Import` keyword or the `ko module install` command, it finds the library package, verifies its validity, compiles it, and places it in your workspace.

**Mathematical & Technical Semantics:**

$$\text{Import}_{\text{subsystem}}: \text{ModuleName} \times \text{VarName} \to \mathcal{S}_{\text{updated\_scope\_table}}$$

- Dynamic file path resolution
- Source code signature verification
- Dynamic module loading and insertion of identifiers into the Scope Table

#### B. High-Performance Loop Engine: Loop Subsystem Target

- **Language Directive:** `<for>` loop statements, written directly (no wrapper syntax)
- **Responsible Source File:** `loop.zig` (Zig loop engine)
- **Simple Explanation:** Think of `loop.zig` as an "F1 Racing Car". Repeating an action millions of times is handed off to natively compiled Zig code running directly at the CPU hardware level.

**Mathematical & Technical Semantics:**

$$\text{Loop}_{\text{subsystem}}: \text{IterCondition} \times \text{BodyBlock} \xrightarrow{\text{Native Zig}} \Delta \text{State}$$

- CPU hardware register allocation and optimization
- Direct native execution, instruction cache line optimization

---

## II. THEORETICAL MODEL AND GENERAL SYNTAX VOCABULARY

### 1. Command and Data Separation Principle

- **Command Space / Scope Block ($\mathcal{B}_E$):** Uses only square brackets `[ ]`.
- **Data & Parameter Space ($\mathcal{D}_P$):** Uses parentheses `( )` for sets/parameters and curly braces `{ }` for Key-Value mappings.

**Axiom:**

$$\mathcal{B}_E \cap \mathcal{D}_P = \emptyset$$

### 2. Special Recognition Symbols

| Symbol | Name | Meaning | Example |
|--------|------|---------|---------|
| `~` | Identifier Sigil | Marks variable/function/class names | `int(10)~age` |
| `< >` | System Tag | Wraps system commands | `<printf>`, `<input>`, `<len>` |
| `$` | Reference Pointer | Accesses properties/methods in Class | `$p1~take_damage()` |
| `"\n"` | Newline Escape | Newline in double-quoted string | `"Hello\n"` |
| `| |` | Comment Separator | Ignored at compile time | `| comment |` |

### 2.1 Region Type Annotations (`@`)

The `@` symbol is a **region/type role sigil**. It is not a variable name; it declares what kind of region or member a block belongs to. `@` has multiple roles depending on context:

- `@also` — example: marks a loop region as sequential.
- `@private` — example in OOP: marks a class member as private/restricted access.
- More `@` roles may be defined for other regions without changing the base meaning: annotate role, not storage.

`@also` is only a visual example for sequential loops, not a rule that `@` means "loop". A `while` loop is resolved by its own control-flow rule; numbered statements such as `{0}`, `{1}` may be used when explicit execution order is required.

**Example:**

```ko
@loop(hp > 0) {
<for.f.while>@also [
    <printf>^("Fighting...\n")
    <now>(hp - 10)>hp
]
}
```

**OOP example:**

```ko
class Player [ 
    @private [
        int(100)~hp
    ]
]
```

### 3. EBNF Syntax

```
Statement          ::= VarDecl | Assignment | FuncDecl | ClassDecl | ControlFlow | MemoryOp | EncodingOp | LenOp | ExceptionHandler ;

Sigil              ::= "~" ;
SystemTagOpen      ::= "<" ;
SystemTagClose     ::= ">" ;
Comment            ::= "|" [^|]* "|" ;
NewlineEscape      ::= '"\n"' ;

Identifier         ::= [a-zA-Z_][a-zA-Z0-9_]* ;
VarDecl            ::= PrimitiveType "(" Expression ")" Sigil Identifier ;
PrimitiveType      ::= "int" | "freal" | "string" | "booling" | "byte" | "bytes" ;
EncodingOp         ::= SystemTagOpen "encode(" EncodingType ")" SystemTagClose "^(" Expression ")" ;
EncodingType       ::= "`ASCII`" | "`UTF-8`" | "`UTF-16`" ;
LenOp              ::= SystemTagOpen "len" SystemTagClose "^(" Expression ")" ;
```

The block above covers only core symbols and declarations; the summarized grammar (including branching, error handling and an abbreviated loop form) is in Section XII, and each construct's detailed syntax is in its companion detail file.

### 4. Operator System

- **Arithmetic Operators:** `+`, `-`, `*`, `/`, `%`
- **Logical Operators:**
  - `&&` : Logical AND
  - `%%` : Logical OR

### 5. Global Execution Scope Axiom

Execution statements must not float freely outside the global scope. They are required to be inside a Function or Main Execution Block `[ ]`. The global scope only accepts: Import statements, Function declarations, and Class declarations.

---

## III. DATA TYPE SYSTEM

### 1. Primitive Data Types

| Type | Value Domain | Example |
|------|---------------|---------|
| `int` | $\mathbb{Z} \cap [-2^{63}, 2^{63}-1]$ | `int(100)~hp` |
| `freal` | $\mathbb{R}$ Double Precision | `freal(3.14159)~pi` |
| `string` | UTF-8 character string | `string("Phong\n")~name` |
| `booling` | $\mathbb{B} = \{\mathtt{\backslash True\backslash}, \mathtt{\backslash False\backslash}\}$ | `booling(\True\)~is_active` |
| `byte` | Binary representation | `byte("A")~b_val` |
| `bytes` | Hex buffer area | `bytes(16)~empty_buf` |

### 2. Composite Data Structures

- Tuple / Number array: `(1, 2)~a`
- String array: `('a', 'b')~b`
- Nested list: `(1('a', 'b'))~list`
- Dictionary: `(1{'a'})~dic`

### 3. Null and None Types

- **Null** is a temporary placeholder for a variable that has **not yet been assigned** a value:

```ko
()~var
```

  **Rules for Null:**
  - A `null` variable **must** be assigned a value or converted to `none` before it can be used in any operation.
  - While still `null`, the variable is **unusable**: it cannot be compared (`==`, `!=`, `<`, `>`, ...), cannot participate in arithmetic, cannot be printed as a value, and cannot be passed to functions.
  - Any attempt to use an unassigned `null` raises a runtime `TypeError`.

  - If a variable has a null value and remains unassigned until the end of the program, the system will throw a `NullUnassigned` error.
  - Assignment or conversion must happen explicitly via `<now>`; converting a variable to `none` uses `<enone>^(<name>)` instead:

```ko
<now>(value)>var        | assign a value
<enone>^(var)          | convert var to none
```

- **Design decision:** `<now>(none)>var` cannot convert a variable to `none`: it raises `TypeError` and leaves the variable unchanged (still `null` when it was `null`) - even when the variable is currently `null`. To convert a value (or a `null` variable itself) to `none`, use `<enone>^(var)`.
- **None** is an immutable empty value that **cannot be reassigned** to another value:

```ko
none~a
```

  **Rules for None:**
  - `none` is a final, immutable sentinel; once bound, it cannot be overwritten.
  - `none` supports equality comparison (`none == none` is true; `none == <other>` is false) but no arithmetic or ordering operations.

### 4. Index Access Syntax

Indexing reads a value from a container without mutating it. The brackets choose the container kind:

- **List / tuple / string** — angle brackets `< >`, 0-based integer index:
  - `list<0>` — first element
  - `list<i>` — element at index `i`
  - `list<1<0>>` — element `0` of the sub-list stored at index `1`
  - Out-of-range or negative index raises `IndexError`
  - **Slicing** `list<start:end:step>` — a view of the elements at `start, start+step, ... < end` (omitted `step` defaults to 1, omitted `start`/`end` default to 0/`len`); a slice shares memory with the origin list, Zig-slice style, so editing through a slice edits the origin list. Bounds outside `[0, len]` are `IndexError`, `step < 1` is `RangeError`. List/tuple only in v1. Details in `detail/en/LIST.md`.

- **Dictionary** — braces `{ }`, key expression:
  - `dic{'key'}` — value stored under the string key `"key"`
  - `dic{1}` — value stored under the integer key `1` (for a dict declared as `(1{'a'})~dic`, this yields `'a'`)
  - A missing key raises `KeyError`; the key type must match the dict's key type

- **Nesting / chaining** (left to right):
  - `matrix<row<col>>` — nested list access
  - `table{'users'}{'name'}` — nested dict access
  - `records<0>{'id'}` — list then dict

- **Compact legacy form** `dic{1{'a'}}` is shorthand for the entry above; the canonical form is `dic{1}`.

```ko
('a', 'b', 'c')~letters
letters<0>                       | 'a'
letters<2>                       | 'c'

(1{'a'}, 2{'b'})~dic
dic{1}                           | 'a'
dic{2}                           | 'b'
dic{'missing'}                   | KeyError

matrix = ( (1, 2), (3, 4) )
matrix<1<0>>                     | 3

(1, 2, 3, 4, 5, 6)~n
int(n<0:3>)~sub                    | (1, 2, 3) - view, writing through sub edits n
n<0:6:2>                           | (1, 3, 5)
```

### 5. Type Introspection

- `type(format)` evaluates the runtime type of a value and prints it automatically.

```ko
type("Hello")          # output: string
type(123)~a
<printf>^(a)            # output: int
```

---

## IV. INPUT/OUTPUT SYSTEM, MEMORY, ENCODING, LENGTH

### 1. Data Output Structure

```ko
<print>string^("Xin chao")f"n"
<print>[data_type]^
<printf>^("Player HP: {hp}\n")
```

### 2. System Encoding Tag (`<encode>`)

```ko
<encode(`ASCII`)>^("Hello World\n")
<encode(`UTF-8`)>^("Xin chào .ko\n")
bytes(<encode(`UTF-8`)>^("Secure data\n"))~encoded_data
```

### 3. System Length Tag (`<len>`)

```ko
int(<len>^("Xin chào .ko\n"))~str_length
int(<len>^(buffer))~buf_size
int(<len>^(inventory))~item_count
```

### 4. Data Input Structure (`<input>`)

```ko
<input>("Enter info: \n")

string("")~x
<input>(x)

<input>("Enter name: \n")&=string("")~name
```

### 5. Low-Level Memory Operations (`<memory>`)

```ko
int(0)~h
<memory>^h              | Returns memory cell address

<memory>dete(h)         | Frees memory
```

### 6. Instant State Mutation (`<now>`)

```ko
<now>(100)>hp
<now>(hp - damage)>hp
```

`<now>(<value>)><name>` does not create a new variable: it **writes directly through the address of the existing variable** - `<name>` must already be declared, and the assignment replaces the content in place in that variable's cell (handle unchanged) after the new value has been evaluated. A name that is undeclared or has been destroyed by `<memory>dete` raises `NameError`; `<now>` does not create a replacement variable (see `documentation/detail/en/MEMORY-ko.md`).

`<now>` cannot convert a variable to `none`: `<now>(none)><name>` raises `TypeError` and leaves the variable unchanged - still `null` when it was `null`. Use `<enone>^(<name>)` to convert (see III.3).

### 7. Algorithmic Core and Memory Model (Optimal Design, Repo-Independent)

This subsection describes the **optimal algorithmic and memory-management design** for the `.ko` runtime. It is intentionally **not** a 1:1 mirror of the current repository layout; it states the idealized model and then maps each concept to its target location in the project tree (Section XVII.2) for reference.

#### 7.1 Algorithm Inventory and Effect

| # | Algorithm / Mechanism | Purpose (Effect) | Optimal Complexity | Target Location |
|---|------------------------|------------------|--------------------|------------------------------|
| 1 | **Lexical Scanning (DFA-based)** | Convert source text into a token stream; classify sigils, system tags, comments, escapes. | O(n) time, O(n) tokens | `src/frontend/lexer.zig` (`tokenize`) |
| 2 | **Recursive-Descent Parsing** | Build AST from token stream according to EBNF and priority rules; precedence climbing for expressions. | O(n) time, O(depth) stack | `src/frontend/parser.zig` (`parse`, `parseExpr`) |
| 3 | **Scope Resolution (Hash-Table Symbol Table)** | Register identifiers into nested scopes (global/main/func/class); resolve names via parent-chain lookup. | O(1) avg lookup, O(scope depth) worst | `src/semantic/symbol_table.zig` (`Scope`, `getVariable`) |
| 4 | **Native Code Generation (AOT)** | Lower IR directly to target machine code; the generated binary executes directly on the CPU, linked with the native runtime library. No interpreted execution at run time. | O(n) compile; native-speed execution | `src/backend/codegen.zig` (`emitNative`) |
| 5 | **Value Algebra (Unified Binary Ops)** | Single source of truth for all binary operations: arithmetic, comparison, equality, logical. Checked overflow for integer ops; strict typing (no implicit int↔freal coercion). | O(1) per op (O(n) for concat) | `src/core/value.zig` (`add`, `sub`, `mul`, `div`, `rem`, `equals`, `less`, `greater`, `lessOrEqual`, `greaterOrEqual`) |
| 6 | **Truthiness Coercion (`toBool`)** | Convert any value to boolean for logical/control-flow contexts (non-strict, matches AST behavior). | O(1) (O(n) for containers) | `src/core/value.zig` (`toBool`) |
| 7 | **Memory Ownership (Arena + GPA)** | Arena for parse-time/short-lived allocations; GeneralPurposeAllocator for long-lived owned values; explicit `deinit` chains. | O(1) alloc, O(n) bulk free | `src/main.zig` (arena), `src/core/value.zig`/`src/core/arena.zig` (allocator) |
| 8 | **Value Cloning** | Deep-copy owned values (strings, lists, dicts, class instances) when crossing scope boundaries. | O(size of value) | `src/core/value.zig` (`clone`) |
| 9 | **Native Linking** | Link the generated machine code with the native runtime library (`runtime/`) into a standalone executable through the Zig build. | O(n) link | `src/backend/codegen.zig`, `build.zig` |
| 10 | **Exception Scanning by Scope** | Scan backward within function/main/global scope for matching `<catch>` handler; chain priority top-to-bottom. | O(handlers) per throw | `src/backend/codegen.zig` (generated handler tables), `src/runtime/dispatch.zig` (native catch helper) |
| 11 | **Index/Key Access** | Random access into tuples/lists/strings and dict lookup by key. | O(1) avg (dict), O(1) (list index) | `src/backend/codegen.zig` (generated access code with bounds/key checks) |
| 12 | **String Interpolation** | Substitute `{var}` placeholders in printf templates with runtime values. | O(n + m) | `src/runtime/interpolation.zig` (`printInterpolated`), called from generated code |

#### 7.2 Memory Management Strategy (Optimal)

**Principle:** Memory is **explicitly owned**; no hidden global state. Every allocation is tied to an allocator passed down the call chain.

- **Arena Allocator (short-lived):** Used for the entire parse phase. All AST nodes, tokens' derived data, and temporary strings are allocated in one arena; `arena.deinit()` frees everything in O(1) bulk at end of compilation/execution. This eliminates per-node `free` and prevents leaks during error paths.
- **GeneralPurposeAllocator (long-lived values):** Runtime values that outlive the parse arena (variables in scopes, cloned values, class instances) are allocated with a GPA. Each `Value` implements `deinit(allocator)` to recursively release owned memory.
- **Ownership Rules:**
  - **Creator owns:** The function that allocates a value owns it; transfer occurs via explicit `clone` or move.
  - **No implicit sharing:** Strings, lists, and dicts are never shared by reference across scope boundaries without cloning.
  - **Allocator injection:** Every function that allocates takes `allocator: std.mem.Allocator` as a parameter; no module-level allocator global.
  - **Error safety:** `errdefer` is used to roll back partial allocations on failure (e.g., class declaration, function creation).
- **Memory Tagging for Debug:** In debug builds, the GPA detects leaks and double-frees; arena frees are bulk-verified.

#### 7.3 Algorithmic Data Structures (Optimal)

| Structure | Used For | Rationale |
|-----------|----------|-----------|
| **Hash Map (`StringHashMap`)** | Scope variables, class fields/methods, dict values | O(1) average lookup; natural key-based access |
| **Dynamic Array (`[]Value`, ArrayList)** | Tuples, lists, IR blocks, generated code buffers | Contiguous memory, cache-friendly, O(1) amortized append |
| **Tagged Union (`union(enum)`)** | `Value` type | Single type representing all runtime values; exhaustive switch ensures type safety |
| **Arena-allocated AST nodes** | Parse tree | Bulk allocation/deallocation; no per-node lifetime tracking |
| **Native register/stack allocation (compiler-internal)** | Generated code uses machine registers/stack slots directly | Allocated by `codegen.zig` per target ABI |

#### 7.4 Effect Analysis (What Each Algorithm Achieves)

- **Lexer/Parser:** Transforms unstructured text into a structured, type-checked AST; enables all downstream analysis.
- **Scope Resolution:** Ensures variables are declared before use and isolated by scope; prevents name collisions.
- **Native Execution:** Generated machine code executes directly on the CPU; the linked native runtime library provides builtins and catch handling, with no interpreted execution step.
- **Value Algebra:** Centralizes all binary operations; guarantees consistent behavior across both execution paths; checked overflow prevents silent wraparound; strict typing catches type mismatches at runtime.
- **Memory Model:** Prevents use-after-free and leaks via explicit ownership; arena bulk-free makes error paths safe and fast.
- **Exception Handling:** Provides scoped error recovery; allows graceful degradation.

#### 7.5 Where (Current Repo Reference, Not Optimal Layout)

The current repository places all core logic in `src/`:
- `src/lexer.zig` — lexical analysis
- `src/parser.zig` — parsing
- `src/ast.zig` — AST definitions
- `src/vm.zig` — execution engine in the current repository (superseded in the target design by direct native code generation, Section XVII.2)
- `src/value.zig` — value algebra and memory ownership
- `src/compiler.zig` — current-repository compiler backend (superseded in the target design, Section XVII.2)
- `src/bytecode.zig` — current-repository instruction format (superseded in the target design, Section XVII.2)
- `src/main.zig` — entry point, arena setup, orchestration
- `src/builtins.zig` — built-in functions
- `src/installer.zig` — module installation
- `src/module/` — native Zig modules

**Target (future) layout:** a professional Zig-only compiler project tree, with concrete files and plug-in (insertion) points, is specified in Section XVII.2. This subsection and Section XVII.2 are an **overview only**; the detailed file-by-file organization (responsibility, key interfaces, and where to insert new code, per file) is maintained in `documentation/detail/file-organization.md`.

---
## V. FUNCTION STRUCTURE, RETURN VALUES, AND MAIN EXECUTION BLOCK

### 1. Function Definition and Call

```ko
calculate_power(int~base) [
    <return>(base * 2)
]

int(~calculate_power(10))~total
<now>(~calculate_power(20))>total
```

### 2. Main Execution Block

Every standalone `.ko` file must have exactly one Main Block `[ ]`.

---

## VI. CONTROL FLOW STRUCTURE

### 1. Conditional Branching

```ko
<if>(hp > 0 && is_active == \True\) [
    <printf>^("Character is alive!\n")
]
<elif>(hp <= 0 %% is_active == \False\) [
    <printf>^("Character is exhausted!\n")
]
<else> [
    <printf>^("Status unknown!\n")
]
```

### 2. Loop System



```ko
<for>(~x=1&=5) [
    <printf>^("x = {x}\n")
]

<for>(~x=1(2)&=5) [
    <printf>^("Odd: {x}\n")
]

@loop(hp > 0) {
<for.f.while>@also [
    <printf>^("Fighting...\n")
    <now>(hp - 10)>hp
]
}
```

---

## VII. MODULE IMPORT AND SCOPE SYSTEM

### 1. Module Import Syntax

An import binds a module to a variable: `@import($<module>)~<var>`.

```ko
@import($Random)~random
int(<$random>(1, 100))~rand_val
```

The `$` prefix before the module name is required (`@import($module)~var`); if `$` is missing, it is an error.

### 2. Scope of Imported Bindings

An `@import($<module>)~<var>` declaration registers the variable in the **global scope**; the binding is then visible inside the main block, functions, and classes through normal scope lookup. There is no per-import scope suffix in this syntax.

### 3. Built-in Standard Library

```ko
@import($Random)~random
int(<$random>(1, 100))~rand_val

@import($Os)~os
<$os>("data.txt")~file_var

@import($Website)~web
<$web>("https://api.example.com")
```

### 4. External Library Management System

#### A. Install Commands

```bash
ko module install "<Library>"
ko module list
ko module search "<query>"
```

#### B. Library Registry Gateway and API

- **Module Store URL:** `https://ko-lang.ai.studio`
- **REST API Endpoints (JSON):**

- `ko module list` only lists modules present on this machine (the local store) - no URL query.
- `ko module search <query>` looks up the Module Store URL and returns the result as JSON to stdout.

**GET - List All Libraries (endpoint used by `ko module search`):**

```
GET https://ko-lang.ai.studio/api/module
Content-Type: application/json

Response (JSON array):
[
  {
    "name": "<name>",
    "githubLink": "<url>",
    "description": "<description>",
    "tags": ["<tag>"],
    "userId": "<userId>",
    "createdAt": "<timestamp>",
    "detail": { ... }
  }
]
```

**GET - Load Specific Library (`ko module install <name>`):**

```
GET https://ko-lang.ai.studio/api/module/<name>
Content-Type: application/json

Response (JSON object):
{
  "name": "<name>",
  "detail": {
    "name": "<name>",
    "githubLink": "<url>",
    "description": "<description>",
    "tags": ["<tag>"],
    "userId": "<userId>",
    "createdAt": "<timestamp>"
  }
}
```

#### C. Automatic Processing Flow

```
+-----------------------------------------------------------------------------------+
| 1. Terminal Call: ko module install "<Library>"                                         |
+-----------------------------------------------------------------------------------+
                                           |
                                           v
+-----------------------------------------------------------------------------------+
| 2. Module Store REST API Query:                                                       |
|    GET https://ko-lang.ai.studio/api/module/<library>                                 |
|    -> Retrieve Metadata & GitHub Repository link of the library                      |
+-----------------------------------------------------------------------------------+
                                           |
                                           v
+-----------------------------------------------------------------------------------+
| 3. Subsystem `import.zig` performs `git clone` of entire Repo                     |
|    to system temp cache directory                                                 |
+-----------------------------------------------------------------------------------+
                                           |
                                           v
+-----------------------------------------------------------------------------------+
| 4. Package File Check (.zip Inspection):                                          |
|    - [CASE 1]: `.zip` file found in Repo                                         |
|      -> Keep ONLY the `.zip` file, DELETE ALL other files/directories.          |
|    - [CASE 2]: NO `.zip` file found                                              |
|      -> Cancel process immediately, DELETE ALL cloned data.                     |
+-----------------------------------------------------------------------------------+
                                           |
                                           v
+-----------------------------------------------------------------------------------+
| 5. Extract `.zip` & Automatic Language Analysis                                   |
+-----------------------------------------------------------------------------------+
                  /                                       \
                 /                                         \
[Success]  v                                           v [Failure]
+----------------------------------+     +----------------------------------+
| Scope Table Integration         |     | 1. Print detailed error to CLI   |
| Ready for `Import` directive    |     | 2. AUTO-CLEAN the library       |
+----------------------------------+     +----------------------------------+
```

---

## VIII. OBJECT-ORIENTED PROGRAMMING

### 1. Class Structure

```ko
Monster !class [
    @private [
        string("Dragon")~name
        int(100)~hp

        take_damage() [
            int(<$random>(15, 35))~damage
            <now>(hp - damage)>hp
            <printf>^("Monster {name} was hit! HP remaining: {hp}\n")
            <return>(hp)
        ]
    ]
]

~Monster~m1
int($m1~take_damage())~remaining_hp
```

---

## IX. ERROR AND EXCEPTION HANDLING MECHANISM

### 1. `<catch>` Syntax

```ko
<catch>(`ErrorCode`) [ Processing_Block ]
```

### 2. Error Scanning Scope Rules

- **A. Internal Catch:** Only scans backward within the Function/Main Block containing it.
- **B. Global Catch:** Scans backward protecting all Functions/Main Blocks preceding it.
- **C. Chain Priority Rule:** Checks from top to bottom, first matching error is processed.

### 3. Intrinsic Exception Variables

```ko
<catch>(`DivideByZeroError`) [
    <printf>^("Error {error<"type">} at line {error<"line">}: {error<"code">}\n")
]
```

---

## X. COMPLETE SAMPLE PROGRAM

```ko
@import($Random)~random
@import($Os)~os
@import($Website)~web

init_system_logs() [
    <printf>^("=== .KO SYSTEM INITIALIZATION ===\n")
    <$os>("log.txt")~log_file
    <$web>domain("mygame.com")
    <$web>("https://api.mygame.com/status")
    <return>(\True\)
]

safe_divide(int~dividend, int~divisor) [
    int(dividend / divisor)~result
    int(dividend % divisor)~remainder
    <printf>^("Quotient: {result}, Remainder: {remainder}\n")
    <return>(result)

    <catch>(`DivideByZeroError`) [
        <printf>^("Division by zero error!\n")
        <return>(0)
    ]
]

calculate_crit_damage(int~base_dmg, int~bonus_dmg) [
    int((base_dmg + bonus_dmg) * 2)~crit_dmg
    <return>(crit_dmg)
]

Hero !class [
    @private [
        string("")~name
        int(100)~hp
        ('Sword', 'Shield', 'Potion')~inventory

        setup_player() [
            <input>("Enter name: \n")&=name
            <printf>^("Welcome {name}!\n")
            <return>(name)
        ]

        use_random_item() [
            int(<len>^(inventory))~inv_len
            int(<$random>(0, inv_len - 1))~item_index
            <printf>^("Used: {inventory<{item_index}>}\n")
            <return>(inventory<{item_index}>)
        ]

        check_status() [
            <if>(hp >= 80 && hp <= 100) [
                <printf>^("Status: Very healthy\n")
            ]
            <elif>(hp >= 30 %% hp < 80) [
                <printf>^("Status: Normal\n")
            ]
            <else> [
                <printf>^("Status: Dangerous!\n")
            ]
            <return>(hp)
        ]
    ]
]

[
    booling(~init_system_logs())~is_ready
    
    ~Hero~p1
    string($p1~setup_player())~player_name
    
    byte("A")~binary_char
    bytes(8)~hex_buffer
    <printf>^("Binary char: {binary_char}\n")
    
    int(<len>^("Hello .ko\n"))~str_len
    int(<len>^(hex_buffer))~buf_len
    <printf>^("String length: {str_len}, Buffer size: {buf_len}\n")

    <encode(`UTF-8`)>^("Direct UTF-8 encoding\n")
    bytes(<encode(`ASCII`)>^("Hello .ko"))~asc_bytes
    int(<len>^(asc_bytes))~encoded_len
    <printf>^("ASCII encoding length: {encoded_len}\n")
    
    int(~safe_divide(100, 0))~calc_test
    <printf>^("Safe division check: {calc_test}\n")

    <for>(~i=1(2)&=5) [
        <printf>^("--- Turn {i} ---\n")
        string($p1~use_random_item())~used_item
    ]
    
    int($p1~check_status())~current_hp
    int(~calculate_crit_damage(50, 10))~final_strike
    <printf>^("Critical damage dealt: {final_strike}\n")

    int(999)~temp_data
    <printf>^("Memory address: {<memory>^temp_data}\n")
    <memory>dete(temp_data)

    <catch>(`RuntimeError`) [
        <printf>^("Caught exception in Main at line {error<"line">}: {error<"code">}\n")
    ]
]
```

---

## XI. CURRENT IMPLEMENTATION STATUS

### Implemented

- [x] FullLexer
- [x] Expression and statement Parser
- [x] AST representation
- [ ] Native code generation backend (direct machine code; replaces interpreted execution - see Known Sync Notes) — not yet wired into the pipeline; current `src/` still runs the VM engine
- [x] Variable declaration and assignment
- [x] Arithmetic and logical expressions
- [x] Flow control (if/elif/else)
- [x] System tags: printf, input, len, encode, memory (only the parsing frame exists at `parseMemoryOpStmt`; execution is still a stub returning 0 - see `MEMORY-ko.md`), now
- [x] Class declarations
- [x] Exception handling (catch)
- [x] Instant mutation (<now>)
- [x] Import statement with scope registration
- [x] Function definition and call
- [x] Loops (for/while)
- [x] Method calls on class instances
- [x] Index access operators
- [x] Return statement
- [x] String interpolation in printf
- [x] Bytes buffer allocation
- [x] `ko module install` with Module Store REST API
- [x] `ko module list` - list modules present on this machine (local store, no URL query)
- [x] `ko module search` - search the Module Store URL, returns JSON
- [x] Git clone and zip inspection
- [x] Zig-native compile/link pipeline (.ko and Zig modules)
- [x] Scope registration (file-based)
- [x] Complete Zig import subsystem (import.zig) with HTTP client, git clone, zip inspection, compile/link
- [x] Zig loop optimization engine (loop.zig)
- [x] Module Store REST API client (in the Zig installer; the store service itself is external)

### Not Yet Implemented

- [ ] Runtime module loading (import.zig integration into generated native code / runtime library)
- [ ] Default standard library (stdlib)
- [ ] loop.zig integration into generated native code
- [ ] Native code generation backend wired into the build/run pipeline (replaces interpreted execution)
- [ ] System tag `<enone>` (no handler in current `src/` yet - see `TYPE.md` and `NOW.md`)
- [ ] Token source positions and multi-error diagnostics
- [ ] Dict literals and `bytes(<expr>)`
- [ ] Method call arguments and method access without call
- [ ] Second `<input>` in one program
- [ ] Generics / type parameters (`@girc(T)`)
- [ ] Shell completion verification for zsh/fish

### Known Sync Notes

- Spec previously overstated Import/Loop integration; those remain open issues.
- Execution model: this revision removes the virtual machine from the target design - programs compile ahead of time to native machine code and execute directly. The execution engine still present in the current repository is superseded by this design and remains to be replaced; this document does not claim that migration is already implemented.
- This revision converts the architecture to Zig-only in the specification: the former non-Zig subsystems are renamed to their Zig counterparts (`import.zig`, `loop.zig`) on paper. This document alone does not remove those components from the repository and does not claim the Zig replacements are already implemented; that migration is implementation work tracked under Not Yet Implemented / Future Direction.
- Leaked Firestore API key removed from this document; Module Store now uses `https://ko-lang.ai.studio/api/module` without API key.

---

## XII. SYNTAX SUMMARY

```
program         -> statement*
statement       -> priority_stmt | var_decl | func_decl | class_decl | if_stmt | catch_stmt | expr
var_decl        -> type '(' expr ')' '~' identifier
type            -> 'int' | 'freal' | 'string' | 'booling' | 'byte' | 'bytes'
func_decl       -> identifier '(' param_list? ')' '[' statement* ']'
param_list      -> param (',' param)*
param           -> type '~' identifier | '$' identifier
class_decl      -> 'class' identifier '[' class_body ']'
class_body      -> ( '@private' '[' statement* ']' )* statement*
if_stmt         -> '<' 'if' '>' '(' expr ')' '[' statement* ']'
elif_stmt       -> '<' 'elif' '>' '(' expr ')' '[' statement* ']'
else_stmt       -> '<' 'else' '>' '[' statement* ']'
catch_stmt      -> '<' 'catch' '>' '(' error_type ')' '[' statement* ']'
error_type      -> '`' identifier '`'
expr            -> or_expr
or_expr         -> and_expr ('%%' and_expr)*
and_expr        -> equality_expr ('&&' equality_expr)*
equality_expr   -> relational_expr ('==' | '!=' relational_expr)*
relational_expr -> add_expr ('<' | '>' add_expr)*
add_expr        -> mul_expr ('+' | '-' mul_expr)*
mul_expr        -> unary_expr ('*' | '/' | '%' unary_expr)*
unary_expr      -> '-' unary_expr | primary_expr
primary_expr    -> identifier | literal | '(' expr ')' | system_tag | func_call
literal         -> INT | FLOAT | STRING | '\\True\\' | '\\False\\'
system_tag      -> '<' identifier '>' '^' '(' expr ')'
func_call       -> identifier '(' arg_list? ')'
arg_list        -> expr (',' expr)*
priority_stmt   -> '{' NUMBER '}' statement ;
NUMBER          -> [0-9]+ ;
```

Abbreviated summary: `<for>`/`<for.f.while>` loops (Section VI.2), `@import` (Section VII) and the `<now>`, `<memory>`, `<input>`, `<printf>`, `<enone>` system tags (Section IV) are not repeated here; see those sections and the companion detail files for their detailed syntax.

---

## XIII. PROCESS MANAGER VISIBILITY

When a generated native binary runs, it exposes itself in the process manager using the format:

```
file:main-function
```

**Examples:**

```
test.ko:main
test.ko:main-test_func
```

**Design decision:** Visibility is a **single line updated in place**: entering a running function changes the suffix to that function's name; the function returning restores `file:main`. Changing functions prints no extra line to stdout or stderr — the process title is not program data (details in `detail/en/PROCESS.md`, channels in `CLI.md`).

This allows external tools and debuggers to track which file, main block, or function is currently executing.

---

## XIV. PRIORITY ORDER SYNTAX

Statements can be prefixed with a priority number in curly braces `{number}` to control execution order. Lower numbers execute first.

**Examples:**

```ko
{1}<print>string^("test")
{0} <printf>^("hello")
```

In the example above, `{0} <printf>^("hello")` runs before `{1}<print>string^("test")` because `0` has higher priority.

**Priority rules:**

- Statements without an explicit priority default to priority `0`.
- When multiple statements share the same priority, their relative order follows source order.
- Priority affects statement scheduling within the same block scope.

---

## XV. GENERICS (TYPE PARAMETERS) (FUTURE EXTENSION — NOT IMPLEMENTED)

> Status: not implemented in the compiler source. Syntax is reserved for future work.

### 1. Declaration

A generic function is declared by attaching a type-parameter clause to a function definition. `@girc(T)` introduces `T` as a type parameter for the following function:

```ko
@girc(T)
identity(T~value) [
    <return>(value)
]
```

`T` is a type-level parameter, not a runtime value. It ranges over valid `.ko` types (primitive or composite) as permitted by the call context.

### 2. Usage

```ko
int(~identity(100))~number
string(~identity("Phong"))~name
```

The concrete type is supplied by the surrounding type context or inferred from the argument. The compiler must derive `T` from either:

1. An explicit expected type at the call site (for example `int(...)` or `string(...)`), or
2. The static type of the argument passed to the generic parameter.

### 3. Type Rules

- The return value of a generic function must have a type compatible with the inferred type parameter `T`.
- If `T` cannot be inferred unambiguously from the call site and its arguments, compilation fails with a type error.
- A generic function may be instantiated (monomorphized) once per distinct concrete type; the implementation may defer this to compile time or runtime, but observable typing must follow the rules above.
- Type compatibility follows the standard `.ko` assignment rules: a value of type `T` may be returned where `T` is expected, and no implicit conversion beyond the language's defined conversions is permitted.

---

## XVI. COMPILER EXECUTION MODEL: HOW EACH STATEMENT IS RUN

This section defines **how the compiler processes each statement** through a normalized pipeline, independent of repository layout.

### 1. Standard Pipeline (Conductor)

$$\text{Source} \xrightarrow{\text{Lex}} \text{TokenStream} \xrightarrow{\text{Parse}} \text{AST} \xrightarrow{\text{Resolve}} \text{TypedAST} \xrightarrow{\text{Lower}} \text{IR} \xrightarrow{\text{Opt}} \text{IR}' \xrightarrow{\text{Dispatch}} \text{EngineTarget} \xrightarrow{\text{Exec}} \text{State}'$$

Phases:

1. **Lexical Analysis** — split source into tokens per the symbol table (Sigil, System Tag, Comment, Escape).
2. **Parsing** — build AST per EBNF and priority rules `{n}`.
3. **Scope Resolution** — register identifiers into the Scope Table (imports register in the global scope).
4. **Type Checking** — infer types, check compatibility, handle generics (future).
5. **Lowering** — lower AST to canonical IR.
6. **Optimization** — optimize IR (loops delegated to the Zig loop engine, `loop.zig`).
7. **Dispatch** — choose EngineTarget (Import / Loop / Runtime).
8. **Execution** — the generated binary executes and updates state.

### 2. Processing per Statement Type

| Statement Type | Processing Phase | EngineTarget | Notes |
|----------------|------------------|--------------|-------|
| `VarDecl` | Parse → Resolve → TypeCheck → Lower | Native code | Allocate stack slot/register; register scope at compile time |
| `Assignment` (`<now>`) | TypeCheck → Lower | Native code | Instant state mutation |
| `FuncDecl` | Resolve → Lower | Native code | Register function, defer body |
| `ClassDecl` | Resolve → Lower | Native code | Create class blueprint, members per `@private` |
| `If/Elif/Else` | TypeCheck → Lower (branch) | Native code | Evaluate condition, select branch |
| `Loop` (`<for>` / `<for.f.while>`) | TypeCheck → Lower → Opt | **loop.zig** | CPU-level loop optimization |
| `Import` (`@import($<module>)~<var>`) | Resolve → Lower | **import.zig** | Load module, update Scope Table |
| `Catch` | Resolve → Lower (handler) | Native code | Scan errors by scope |
| `System Tag` (`<printf>`, `<input>`, `<len>`, `<encode>`, `<memory>`, `<enone>`) | Lower → Dispatch | Native code (linked runtime library) | I/O, encoding, memory |
| `Return` | Lower | Native code | Exit function, return value |
| `Priority Stmt` `{n}` | Parse → Schedule | Native code | Schedule by priority |

### 3. EngineTarget Dispatch Rules

- If the statement is `Loop`, the entire loop block is packaged as IR and handed to the Zig loop engine (`loop.zig`) at compile time for unroll/optimization; the optimized loop is emitted as native code in the generated binary.
- If the statement is `Import`, the entire module-loading process is handled at compile time by the Zig import subsystem (`import.zig`); new identifiers are inserted into the Scope Table.
- All other statements are compiled to native machine code (`backend/codegen.zig`) and execute directly in the generated binary; system tags call the linked native runtime library (`runtime/`).

### 4. Error Handling in the Pipeline

- Syntax errors: stop at Parse, report token position.
- Type errors: stop at TypeCheck.
- Runtime errors: trigger `<catch>` mechanism per scope.
- Import/Loop errors: propagate standardized error codes to the compiler/runtime library.

---

## XVII. OPTIMAL ALGORITHMIC FILE STRUCTURE AND ZIG-ONLY ARCHITECTURE

This section defines the **optimal algorithmic file structure** and the **data-exchange mechanism** of the single-language Zig architecture, independent of the current repository layout. The entire compiler and runtime (frontend, semantic analysis, optimization, backend) are implemented in Zig, so there is no second implementation language and no language boundary inside the runtime. This section is an overview only: the detailed file-by-file organization (responsibilities, interfaces, and plug-in points per file) is maintained in `documentation/detail/file-organization.md`.

Detailed IR design: `documentation/detail/en/IR.md`; ABI contract between generated code and runtime: `documentation/detail/en/ABI.md`.

### 1. Optimal Algorithmic File Structure (Normalized)

Every `.ko` file follows the standard layout:

```
[SECTION A] Import Declarations
[SECTION B] Function Declarations
[SECTION C] Class Declarations
[SECTION D] Global Exception Handlers (catch)
[SECTION E] Main Execution Block [ ... ]
```

Rules:

- Imports appear only in SECTION A (global scope).
- Function/class declarations in SECTION B/C.
- Exactly one main block in SECTION E.
- Free execution statements outside function/class/main block are invalid.

### 2. Project File Structure (Overview)

The compiler is organized as a single Zig project. Folders mirror the tiers: `frontend/` (frontend tier), `semantic/` + `ir/` (middleware tier), `backend/` + `runtime/` (backend tier), with `core/` shared by all tiers. The tree below is the **target** layout; until the repository is migrated to it, the current flat `src/` layout in Section IV.7.5 remains the factual reference.

```
compiler_ko/
|-- build.zig                      # build graph: exe, libraries, tests, module builds
|-- build.zig.zon                  # package/version pin (minimum Zig version)
|-- src/
|   |-- main.zig                   # entry point: arena setup, command dispatch
|   |-- cli.zig                    # argument parsing, exit codes
|   |-- diagnostics.zig            # source spans + error reporting (all tiers)
|   |-- core/
|   |   |-- value.zig              # Value tagged union + value algebra
|   |   |-- source.zig             # source text, spans, line/column
|   |   `-- arena.zig              # arena/GPA ownership helpers
|   |-- frontend/                  # Zig frontend tier
|   |   |-- tokens.zig             # token kinds, sigils, system tags
|   |   |-- lexer.zig              # DFA scanner: source -> tokens
|   |   |-- parser.zig             # recursive-descent parser: tokens -> AST
|   |   `-- ast.zig                # AST node types + deinit
|   |-- semantic/                  # Zig middleware tier
|   |   |-- symbol_table.zig       # Scope chain (global/main/func/class)
|   |   |-- resolver.zig           # name resolution, registration
|   |   `-- type_checker.zig       # strict typing checks (generics: future)
|   |-- ir/
|   |   |-- ir.zig                 # SSA IR: blocks, instructions, phis, terminators
|   |   |-- lowering.zig           # AST -> IR
|   |   |-- cfg.zig                # CFG, critical edges, natural loops
|   |   |-- dominance.zig          # dominators / dominance frontier
|   |   |-- verify.zig             # IR verification
|   |   `-- pass_manager.zig       # pass pipeline + analysis cache
|   |-- backend/                   # Zig backend tier
|   |   |-- codegen.zig            # facade: IR -> emission dispatch (plug-in point)
|   |   |-- abi.zig                # KO-ABI v1: calling convention to runtime/modules
|   |   |-- regalloc.zig           # register allocation
|   |   |-- stacklayout.zig        # stack frames / KoValue slots
|   |   |-- emit_x86_64.zig        # x86_64 emission
|   |   |-- emit_aarch64.zig       # AArch64 emission
|   |   `-- standalone.zig         # `ko build` output footer / readback
|   |-- runtime/
|   |   |-- memory.zig             # runtime cell store: KoValue slots, alloc/free/ref
|   |   |-- builtins.zig           # system-tag handlers registry (plug-in point)
|   |   |-- format.zig             # value formatting for print tags
|   |   |-- output.zig             # stdout buffering / staged writes
|   |   |-- input.zig              # shared stdin reader + typed parsing
|   |   |-- interpolation.zig      # printf {var} substitution, index printing
|   |   `-- dispatch.zig           # catch dispatch; loop/import call routing
|   |-- import_subsystem/          # plug-in point: module loading
|   |   |-- import.zig             # @import($<module>)~<var> handling
|   |   |-- installer.zig          # ko module install/-list/-search pipeline
|   |   |-- module_store.zig       # Module Store REST API client
|   |   `-- loader.zig             # compile/load native module, register exports
|   |-- loop_engine/               # plug-in point: loop execution/optimization
|   |   |-- loop.zig               # loop optimization passes over IR
|   |   `-- loop_codegen.zig       # emits the optimized loop as native code
|   `-- modules/                   # native Zig modules (plug-in point)
|       |-- Os/Os.zig
|       |-- Random/Random.zig
|       `-- Website/Website.zig
|-- testing/
|   |-- test_harness.zig           # smoke tests (basic programs)
|   |-- test_lexer_extended.zig
|   |-- test_parser_extended.zig
|   |-- test_value.zig
|   |-- test_spec_new.zig          # SPECIFICATION.md conformance tests
|   `-- test_modules.zig           # native module ABI tests
`-- documentation/
    |-- SPECIFICATION.md           # this document (overview)
    `-- detail/
        |-- vi/                    # Vietnamese detail documents
        `-- en/                    # English detail documents
```

**Plug-in (insertion) points** - where new code enters the system:

| To add | Insert in | Hook / interface |
|--------|-----------|------------------|
| Builtin / system tag | `runtime/builtins.zig` (+ token in `frontend/tokens.zig`, parse in `frontend/parser.zig`) | handler registry; generated native code calls it directly (linked runtime library) |
| Native module | `src/modules/<Name>/` + registration in `build.zig` | `import_subsystem/loader.zig` loads the built shared library, looks up its exports by name, registers them in the scope table |
| Import source / store | `import_subsystem/module_store.zig` | list/load API consumed by `installer.zig`; `@import(...)` handling in `import.zig` unchanged |
| Loop optimization pass | `loop_engine/loop.zig` | pass over `ir/ir.zig` blocks; `loop_codegen.zig` emits the result as native loop code in the generated binary |
| Backend / codegen target | `backend/codegen.zig` (facade) + `backend/emit_<target>.zig` | Consumes `ir/ir.zig` through the abi/regalloc/stacklayout modules and emits machine code directly; adding a target adds only an emit file registered in the facade - IR/runtime unchanged; links the runtime under the KO-ABI (`documentation/detail/en/ABI.md`) |
| CLI command | `cli.zig` + dispatch in `main.zig` | exit codes per Section XI / CLI conventions |
| Diagnostic kind | `diagnostics.zig` (+ spans from `core/source.zig`) | frontend and semantic tiers report through the same channel |

This subsection is an **overview only**. Responsibilities, key interfaces, and extension steps for every file above are detailed in `documentation/detail/file-organization.md`.

### 3. Zig Architecture Tiers

```
+----------------------------------------------------------+
|                    ZIG FRONTEND                          |
|   Lexical Analysis -> Parsing -> Concrete AST            |
+--------------------------+-------------------------------+
                           |  in-process: shared Zig AST types
                           v
+----------------------------------------------------------+
|                    ZIG MIDDLEWARE                        |
|   Semantic Analysis -> Symbol Table -> Optimizations     |
+--------------------------+-------------------------------+
                           |  in-process: shared Zig IR types
                           v
+----------------------------------------------------------+
|                    ZIG BACKEND                           |
|   Native CodeGen -> Linked Binary -> Runtime Library  |
+----------------------------------------------------------+
```

- **Frontend (Zig):** Lexer, parser, AST, diagnostic tooling. Error reporting is decoupled from AST mutation. Parse-time allocations use an arena allocator.
- **Middleware (Zig):** Semantic analysis, IR lowering, optimization, global symbol table. Explicit ownership through allocator passing and `deinit` chains; no hidden global state.
- **Backend (Zig):** Native code generation (IR -> machine code) and linking with the native runtime library (`runtime/`); generated binaries execute directly on the CPU. Explicit `std.mem.Allocator` in the compiler/runtime everywhere, `comptime` optimization, exhaustive `switch` on tagged unions for type safety. Code generation is split into facade, abi, register allocation, stack layout and per-target emitters (subsection 2); the runtime is linked under the KO-ABI contract in `documentation/detail/en/ABI.md`.

In this Zig-only design, native modules are Zig shared libraries produced by the same Zig build and loaded by the Zig runtime; module ABI verification is done by the native module tests (`testing/test_modules.zig`), which are a test tool, not part of the compiler runtime.

### 4. In-Process Data Exchange (Zig-internal)

#### 4.1 Exchange Model

All tiers run in one Zig codebase, so data exchange is ordinary in-process function calls over shared Zig types (AST nodes, IR blocks, symbol entries). No serialization layer and no inter-process protocol are required inside the runtime. If AST/IR must be persisted (cache or debug dump), it is serialized by Zig code with a versioned header; unknown trailing fields are ignored for backward compatibility.

#### 4.2 Runtime Value Representation

| `.ko` Type | Zig representation |
|------------|--------------------|
| `int` (i64) | `i64` |
| `freal` (f64) | `f64` |
| `string` | `[]const u8` (UTF-8, owned through the allocator) |
| `booling` | `bool` |
| `byte` | `u8` |
| `bytes` | `[]u8` |
| `Null` | empty optional (`null`) |
| `None` | immutable sentinel (`void`-like) |
| Tuple/List | `std.ArrayList(Value)` |
| Dict | `std.StringHashMap(Value)` |
| Class instance | Zig struct pointer holding fields and methods |

#### 4.3 Ownership & Memory Rules

- **Creator owns:** The function that allocates a value owns it; crossing a scope boundary transfers ownership through explicit `clone` (deep copy) or an explicit move.
- **No implicit sharing:** Strings, lists, and dicts are cloned when crossing scope boundaries; nothing is shared by reference unless the value model says so explicitly.
- **Allocator injection:** Every allocating function takes `allocator: std.mem.Allocator` as a parameter. No module-level allocator global.
- **Arena + GPA:** Arena for parse-time/short-lived data (bulk free), GeneralPurposeAllocator for long-lived runtime values, `errdefer` rollback on partial failure.
- **Principle:** No raw `malloc`/`free` anywhere; all memory goes through the Zig allocator interfaces above.

#### 4.4 Internal Subsystem Boundaries

- **Frontend to middleware:** The parser hands the AST (shared Zig structs) to semantic analysis by ordinary Zig function calls.
- **Middleware to backend:** The optimizer hands IR blocks to native code generation (`backend/codegen.zig`) the same way; there is no ABI boundary to maintain.
- **Import and loop subsystems:** Invoked directly by the compiler at compile time as Zig modules (Section XVII.5); loop optimizations are emitted as native code and import results (loaded modules, registered identifiers) are baked into the generated binary.

#### 4.5 Error Propagation

- **Compiler/runtime (Zig):** Zig error unions (`!T`) everywhere; errors propagate to the top level and are reported as diagnostics with source position.
- **Runtime `.ko` errors:** Lowered by the compiler into generated handler tables plus a small native catch helper in the runtime library, preserving the by-scope scanning semantics of Section IX.
- **Import/loop subsystem errors:** Returned as Zig error unions to the compiler/runtime library and surfaced through the same paths above.
- **Rule:** Never swallow errors (empty `_ = catch {}` forbidden). All errors propagate as Zig errors.

#### 4.6 AST/IR Representation & Versioning

- AST/IR are in-memory Zig tagged unions; exhaustive `switch` makes unhandled node kinds a compile-time error.
- If serialized: AST/IR are written by Zig serialization code with a schema version in the header; readers ignore unknown trailing fields.
- A checksum over the serialized payload detects corruption when a cache/dump is read back.

#### 4.7 Performance & Exchange Optimization

- Zero-copy where possible: pass byte slices (`[*]const u8` + length) as views into owned buffers; clone only at scope boundaries.
- Batch symbol-table registration instead of one allocation per identifier where practical.
- Cache digests of loaded modules to avoid re-parsing unchanged modules.

### 5. Roles of `import.zig` and `loop.zig`

- **`import.zig`:** The Zig import subsystem. Performs the Module Store REST API query, `git clone`, zip inspection, compiles/loads the Zig module, and registers its identifiers into the Scope Table.
- **`loop.zig`:** The Zig loop engine. Receives the loop IR block from the optimizer at compile time, optimizes it (unrolling, register/cache hints in Zig), and emits it as native loop code in the generated binary.

## XVIII. FUTURE DIRECTION

- Full runtime module loading (import.zig ↔ generated native code).
- loop.zig integration into the native code generation pipeline.
- Native code generation backend wired into the build/run pipeline (replaces interpreted execution).
- Token source positions and multi-error diagnostics.
- Dict literals and `bytes(<expr>)` support.
- Method calls with arguments and method access without call.
- Second `<input>` in one program.
- Generics / type parameters (`@girc(T)`).
- Shell completion verification for zsh/fish.
- Data-exchange optimization: shared memory, zero-copy, compression.
- IR standardization and schema versioning for long-term compatibility.

---

## XIX. COMPLIANCE NOTES

- Single-language implementation: the entire compiler and runtime are written in Zig; no other implementation language is used anywhere in the runtime.
- No raw `malloc`/`free` anywhere; all allocation goes through Zig `std.mem.Allocator` (arena/GPA) with explicit ownership.
- No swallowed errors in Zig loops; errors propagate via Zig error unions.
- No global allocator state; every allocating function takes an explicit allocator.
- No modifications without reviewing latest execution state.
- Technical documentation follows project language policy.

---
