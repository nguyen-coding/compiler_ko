# ==============================================================================
# ENTERPRISE AI AGENT SYSTEM CONFIGURATION & ARCHITECTURE SPECIFICATION
# ==============================================================================
# Project: compiler_ko
# Root Workspace: /workspaces/compiler_ko
# Configuration Authority: Kilo CLI Engine v3.x+
# Persistence Scope: Local Native & Containerized Context Isolation
# Target Architecture: Single-Language Zig Compiler (Frontend / Middleware / Backend)
# ==============================================================================

## 1. PERSISTENCE ENGINE & STATE LIFECYCLE MANAGEMENT

### 1.1 Automated State-Dump Subsystem (On-Every-Response Event Hook)
The AI Agent core must interception the final execution phase of *every single prompt turn*. Prior to rendering the stream response token array to the user terminal console, the background runtime MUST orchestrate a strict synchronization routine to dump current execution context into two telemetry tracking files.

- **Isolation Path:** cùng repo — `MEMORY.md` và `CHECKPOINTS.md` ở gốc repo
- **IO Requirements:** Atomic file writes (`O_TRUNC` with strict sequential lock handling).
- **Format Schema:** Extended Semantic Markdown (Strict structure parsing optimized for RAG injection).

#### Telemetry Target A: `MEMORY.md` (Long-Term Semantic Sync)
- **Primary Function:** Captures systemic insights, accumulated architectural learnings, schema maps, and conceptual state updates.
- **Structural Blueprint Required:**
  ```markdown
  ### [TIMESTAMP] LONG-TERM MEMORY DUMP
  - **Identified Truths:** <Valid logical axioms confirmed during code execution>
  - **Architectural Mutations:** <Structural file edits, compiler pipeline changes>
  - **Technical Debt & Anti-Patterns:** <Discovered bugs, memory leaks, code anti-patterns to avoid>
  - **Shared Variables & Symbols:** <Symbol table updates, abstract data type (ADT) definitions>
  ```
- **Ghi kèm bằng chứng:** mỗi khẳng định phải kèm lệnh đã chạy và output thật. Điều chưa kiểm chứng thì để dưới mục `## Chưa xác minh`, **không** ghi như sự thật.

#### Telemetry Target B: `CHECKPOINTS.md` (Short-Term Reactive Sync)
- **Primary Function:** Captures the immediate task lifecycle state, volatile diagnostic telemetry, active compiler logs, and step-by-step progress tracking.
- **Structural Blueprint Required:**
  ```markdown
  ### LAST KNOWN EXECUTION CHECKPOINT
  - **Task State:** <IN_PROGRESS | COMPILER_ERROR | BLOCKED | SUCCESS>
  - **Active Node/Context:** <The specific file path, function signature, or block currently edited>
  - **Volatile Context Diagnostics:** <Raw terminal stdout/stderr, stack traces, compiler panic output>
  - **Next Execution Phase Vectors:** <Atomic chronological list of what the next turn must compute>
  ```
- **Bắt buộc cập nhật** mỗi khi trạng thái đổi, kể cả khi chuyển sang vòng lặp làm việc mới.

### 1.2 Session Bootstrapping & Warm-Start Sourcing Routine (New Session Init)
Upon trigger event `kilo session-init` or anytime a fresh runtime stack initializes inside the terminal console, the execution context memory layer MUST perform a pre-flight execution bypass hook:

1. **Pre-emption Search:** Đọc `MEMORY.md` và `CHECKPOINTS.md` ở gốc repo (`/workspaces/compiler_ko/`).
2. **Context Reconstruction Phase:** Nạp nội dung hai file đó vào ngữ cảnh trước khi xử lý yêu cầu của người dùng.


---

## 2. ZIG COMPILER ARCHITECTURE SPECIFICATION (FRONTEND / MIDDLEWARE / BACKEND)

The core architecture of `compiler_ko` is a single-language, multi-tier Zig compiler: frontend, middleware and backend all run in one Zig codebase with in-process data exchange (shared Zig AST/IR types) — no Java/C++ tiers, no IPC boundary and no interpreter/VM. Detailed per-file responsibilities and plug-in points are in `documentation/detail/vi/file-organization.md`; the target source layout is Section XVII.2 of the SPEC.

### 2.0 Đặc tả Ngôn ngữ (SPEC) & SPEC Chi tiết

- **SPEC tổng quan:** `documentation/SPECIFICATION.md` (tiếng Việt; bản tiếng Anh: `documentation/SPECIFICATION.en.md`) — đặc tả chính thức ngôn ngữ `.ko` và kiến trúc compiler (Phần I–XIX).
- **SPEC chi tiết:** `documentation/detail/` — mỗi chủ đề một file, song ngữ:
  - Tiếng Việt: `documentation/detail/vi/<TÊN>.md`
  - Tiếng Anh: `documentation/detail/en/<TÊN>.md`
- **Danh mục & ánh xạ chủ đề:** `documentation/SPEC_INDEX.md` (quy định file detail nào tương ứng phần nào của SPEC tổng quan).
- **Nguyên tắc:** Trước khi viết/sửa mã nguồn hay tài liệu, phải đọc đúng phần SPEC tổng quan và file detail liên quan; khi SPEC tổng quan và detail mâu thuẫn, phải báo rõ và đối chiếu `SPEC_INDEX.md` thay vì tự suy diễn.

### 2.1 Zig Frontend Tier (Lexer, Parser, AST & Diagnostics)
- **Designated Subsystem Scope:** Lexical analysis (DFA scanner), recursive-descent parsing, AST nodes, source spans and diagnostics (target: `src/frontend/`, `src/core/source.zig`, `src/diagnostics.zig`).
- **Architectural Invariant Rules:**
  - Parse-time data (AST nodes, token-derived data, temporary strings) is allocated in a single arena allocator and released in bulk (O(1)) at the end of compilation/execution.
  - Strictly enforce decoupling of compiler error reporting (diagnostics) from AST mutation logic; frontend and middleware share Zig types in-process (no serialization, no IPC).

### 2.2 Zig Middleware Tier (Semantic Analysis, IR & Optimizations)
- **Designated Subsystem Scope:** Name/scope resolution and Symbol Table (global/main/function/class), type checks, AST lowering to SSA IR, IR optimization passes, CFG/dominance analysis, loop-optimization hook (`loop_engine/loop.zig`) (target: `src/semantic/`, `src/ir/`).
- **Architectural Invariant Rules:**
  - Explicit ownership: no hidden global state; every allocating function receives `allocator: std.mem.Allocator` as a parameter; `errdefer` rolls back partial allocations on failure.
  - Data representation and IR use Zig tagged unions (`union(enum)`) with exhaustive `switch` so unhandled cases are compile-time errors.
  - No `malloc`/`free`; all memory goes through Zig allocator interfaces (arena for short-lived data, GeneralPurposeAllocator for long-lived runtime values).

### 2.3 Zig Backend & Runtime Tier (Native CodeGen, Runtime Library, Import/Loop Subsystems)
- **Designated Subsystem Scope:** Native target code generation (IR -> machine code via the `backend/codegen.zig` facade + target emitters), register allocation/stack layout, KO-ABI linking with the native runtime library (`src/runtime/`: builtins, memory, format, output, input, interpolation, dispatch), module import subsystem (`import_subsystem/import.zig`, `installer.zig`, `module_store.zig`, `loader.zig`), loop engine (`loop_engine/loop.zig`, `loop_codegen.zig`), and native Zig modules (`src/modules/`).
- **Architectural Invariant Rules:**
  - Use Zig's native `std.mem.Allocator` patterns (explicit allocation passing). No hidden or implicit global memory state shifts are permitted.
  - Utilize `comptime` constructs heavily to perform translation optimizations and static data evaluations during the compiler build time itself rather than execution runtime.
  - Maintain a strict zero-dependency linking matrix targeting clean native executable output formats; generated binaries execute directly on the CPU (no VM/interpreter) and link the runtime library according to KO-ABI (`documentation/detail/vi/ABI.md`).
    - **Ngoại lệ đã biết:** `testing/mod_check.c` là binary C độc lập cố ý link `libdl`, dùng để kiểm tra ABI của các module `.so` mà không kéo `libdl` vào test binary của Zig. Đây là công cụ kiểm thử, không thuộc runtime của compiler.

### 2.4 Sơ đồ tầng kiến trúc Zig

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
|   Native CodeGen -> Linked Binary -> Runtime Library     |
+----------------------------------------------------------+
```

---

## 3. STRICT AI AGENT COMPLIANCE CODING PROTOCOLS

When writing, refactoring, or generating code blocks within the `/workspaces/compiler_ko` domain, the AI agent MUST execute instructions in alignment with this matrix:

| Functional Goal | Preferred Language Tier | Constraint Boundary |
| :--- | :--- | :--- |
| **AST Traversal & Text Parsing** | `Zig` (Frontend; arena-allocated AST) | Keep diagnostics decoupled from AST mutation; avoid per-node free by using arena blocks. |
| **Data Representation & IR Opt** | `Zig` (Middleware; tagged unions + explicit allocator ownership) | Pass `std.mem.Allocator` explicitly; no global allocator state or hidden global memory; exhaustive `switch`. |
| **System Bindings, Runtime & Native CodeGen** | `Zig` (Backend/Runtime; explicit error unions) | Handle every failure case via `try`/error unions; no swallowed errors. |

### 3.1 Global Execution Anti-Patterns (Forbidden Tasks)
1. **NEVER** write raw `malloc`/`free` calls anywhere (compiler or runtime). Use Zig allocator interfaces (`std.mem.Allocator`: arena for parse/short-lived data, GPA for long-lived values) with explicit ownership.
2. **NEVER** suppress errors inside Zig loops via empty `_ = catch {}` blocks; all panic paths must trace down through explicit logging pipelines.
3. **NEVER** generate code modifications without reviewing the latest target output blocks defined in `CHECKPOINTS.md` (repo root).
4. **NEVER** introduce non-Zig implementation languages (Java, C++, ...) into the compiler or runtime; all tiers are Zig (the only exception is the standalone test tool `testing/mod_check.c`).

alway  use VietNamese

## Agent skills

### Issue tracker

Issues and specs live in GitHub Issues, accessed via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Five canonical roles mapped to default labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context. See `docs/agents/domain.md`.

## Graphify Skill (Thường Xuyên Sử Dụng — không bắt buộc, đối chiếu)

- Skill `graphify` đã được cài đặt tại `.kilo/skills/graphify/SKILL.md` (và global `~/.config/kilo/skills/graphify/SKILL.md`), MCP server `graphify` đã cấu hình trong `mcp`.
- **Thường xuyên sử dụng** skill/command `/graphify` và MCP tools (`query_graph`, `get_node`, `get_neighbors`, `get_community`, `god_nodes`, `graph_stats`, `shortest_path`) để tra cứu cấu trúc codebase, quan hệ file, và nội dung project — đặc biệt khi `graphify-out/graph.json` tồn tại, ưu tiên query graph trước khi grep/read.
- **Không bắt buộc**: chỉ dùng khi hữu ích; tra cứu đơn lẻ ("X định nghĩa ở đâu", "gọi Y ở đâu") trong codebase vừa/phải có thể dùng grep/Read nhanh hơn.
- **Đối chiếu (cross-reference)**: kết quả từ graphify phải đối chiếu với source code thực tế (file/line) trước khi kết luận; không coi graph là sự thật tuyệt đối. Sau khi sửa code, chạy `graphify update .` để đồng bộ graph.
