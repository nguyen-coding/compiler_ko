# ROADMAP — compiler_ko · Bản dựng 0.1.0 (toàn bộ repo)

> **Trạng thái tài liệu:** viết mới ngày 2026-12-25, thay thế toàn bộ ROADMAP cũ.
> Roadmap cũ mô tả kiến trúc đã bị xóa khỏi repo (bytecode VM `src/vm.zig`/`src/bytecode.zig`,
> `src/Loop.cpp`/`libko_loop`, `src/Import.java`, CI job C#) — các mục đó **không còn thuộc phạm vi**
> và được liệt kê ở Phụ lục A để đối chiếu, không thực hiện lại.
> **Nguyên tắc xuyên suốt:** chỉ đánh dấu `[x]` khi có lệnh đã chạy + output thật (theo `AGENTS.md` §1.1);
> kiến trúc đích là Zig-only 3 tầng theo `documentation/SPECIFICATION.md` + `documentation/detail/vi/*.md`;
> toolchain khóa cứng Zig `0.17.1` (`build.zig.zon`).

---

## 1. Mục tiêu bản 0.1.0

Phát hành **compiler_ko 0.1.0** — bản đầu tiên đóng gói được toàn bộ repo ở trạng thái nhất quán:

1. Một phiên bản duy nhất ở mọi nơi (`build.zig.zon`, `ko --version`, README, release tag).
2. Ba tầng Zig (frontend → semantic/IR → backend/runtime) build xanh, test xanh trên cả x86_64 lẫn aarch64 thật.
3. Ba đường backend được định nghĩa rõ phạm vi thay vì ngầm định: transpile (mặc định), KO-ABI x86_64, KO-ABI aarch64 (subset).
4. CLI hoàn chỉnh cho người dùng cuối: `run` / `repl` / `build` (standalone) / `module` / completion / `--help` / `--version`.
5. Import subsystem, module store và loop engine hoạt động trong repo (không phụ thuộc file/loại ngôn ngữ đã xóa).
6. Tài liệu (README/SPEC/Overview) khớp code thật; CI + release pipeline phát hành được artifact `v0.1.0`.

## 2. Hiện trạng đã kiểm chứng (2026-12-25, lệnh thật)

| Hạng mục | Kết quả kiểm chứng |
|---|---|
| Toolchain | `zig version` → `0.17.1` |
| Build | `zig build` → exit 0 |
| Test | `zig build test --summary all` → success, 16/16 steps (lần chạy này dùng cache — gate phát hành ở §3 yêu cầu chạy lại không cache) |
| Mã nguồn | 44 file `.zig` trong `src/` (~12.216 dòng), 921 file tracked toàn repo, **chưa có git tag nào** |
| Git | `main` ahead origin 1 commit (`f2a57994 feat: implement all SPEC gaps B1-B9`), working tree còn nhiễu (xem M0) |
| Frontend | `src/frontend/{lexer,parser,ast,tokens}.zig` + `src/core/{arena,source,value,env}.zig` + `src/diagnostics.zig` (Holder đa chẩn đoán [4]Diag — gap B3 đã đóng) |
| Semantic/IR | `src/semantic/{resolver,type_checker}.zig`; `src/ir/{ir,ssa,cfg,dominance,lowering,pass_manager,verify}.zig` |
| Backend | `src/backend/codegen.zig` (facade) chọn backend qua `KO_BACKEND`: mặc định transpile Zig-source (`emit_x86_64.zig`), `koabi` → `emit_koabi_x86_64.zig`, `koabi-aarch64` → `emit_koabi_aarch64.zig` (**subset**, construct ngoài subset fail loudly); kèm `standalone.zig`, `abi.zig`, `regalloc.zig`, `stacklayout.zig` |
| Runtime | `src/runtime/{gen_runtime,builtins,dispatch,format,input,interpolation,memory,output}.zig` |
| Import / Loop | `src/import_subsystem/{import,installer,loader,module_store}.zig`; `src/loop_engine/{loop,loop_codegen}.zig` (đếm vòng + bảo toàn ngữ nghĩa, chưa unroll tối ưu); `plugins/compiler-ko/` |
| CLI | `src/cli.zig` + `src/main.zig`: `ko <file>`, `ko run`, `ko repl`, `ko build`, `ko module install/list/search/plugins`, `--generate-completion <bash|zsh|fish>`, `--version`, `--help`; lỗi dùng mã `E####` (vd `UsageError [E2001]`, `BuildFailed [E2007]`) |
| Test | 6 suite trong `build.zig` (`test_value/frontend/ir/harness/cli/modules`); `test_harness.zig` chạy song song transpile + KO-ABI, assert **output thật + exit code + stderr** (không chỉ crash-free) |
| CI | `.github/workflows/ci.yml`: job x86_64 (full suite + diagnose KO-ABI trực tiếp) và job `ubuntu-24.04-arm` chạy suite + smoke aarch64 thật có assert output/exit/stderr |
| SPEC gaps B1–B9 | Đã đóng theo `MEMORY.md`/`CHECKPOINTS.md` (dete null → MemoryError; NullUnassigned chỉ quét cuối chương trình; multi-diagnostic; generic conflict detection; `&=` thay cell cho member/index; chặn `instance_decl` top-level và `@girc` trên method lớp; CLI `E2001`) |

### Lệch pha phải xử lý trước khi phát hành

- **Version không nhất quán:** `build.zig.zon` = `0.1.0` nhưng `src/cli.zig` `version_str = "0.2.0"`, README ghi `ko 0.1.0`. Bản 0.1.0 phải thống nhất về `0.1.0` ở cả ba nơi.
- **Tài liệu còn mô tả file đã xóa:** `README.md`/`Overview.md`/`REVIEW.md`/`BUG.md` vẫn nhắc `src/vm.zig`, `src/bytecode.zig`, `src/Loop.cpp`, `src/Import.java`, `src/api_server.py`, `src/module/` (Os/Random/Website), `libko_*.so` — không tồn tại trên đĩa; `src/modules/` cũng không tồn tại.
- **Release pipeline chưa đối chiếu output thật:** `.github/workflows/release.yml` (tag `v*`, mặc định `v0.1.0-beta`) đóng gói `zig-out/lib/*.so`, trong khi `build.zig` hiện chỉ install executable `ko` — phải audit trước khi tag.
- **Hygiene working tree:** file lạ chưa track (`b2.log`, `b4.log`, `build.log`, `nul`), file tracked lạc ở root (`test.txt`, `test_dict_index.ko`), `.gitignore` chưa chặn `*.log`/`nul`; commit ahead 1 chưa push.

## 3. Định nghĩa "Done" của 0.1.0 (release gates — tất cả phải đạt)

- [ ] Một version `0.1.0` duy nhất: `build.zig.zon` ≡ `ko --version` ≡ README ≡ git tag `v0.1.0`.
- [ ] `zig build` và `zig build test` xanh **không dùng cache** (`--summary all`, 16/16 steps) trên máy dev; CI xanh cả 2 job (x86_64 + aarch64) trên chính commit phát hành.
- [ ] Chạy thật bằng `zig-out/bin/ko`: `examples/simple.ko`, `examples/medium.ko`, `testing/ko.ko` đúng output + exit 0; `ko build` tạo standalone chạy không cần `ko`.
- [ ] Ma trận backend (§M2) được ghi vào README + SPEC detail `ABI.md`: đường nào mặc định, đường nào subset, construct ngoài subset báo lỗi gì.
- [ ] Không còn tham chiếu tới file đã xóa trong README/Overview/release script; không secret trong code/docs (quét trước khi tag).
- [ ] Working tree sạch (không log/file lạ), commit phát hành đã push, tag `v0.1.0` tạo từ commit đó, release notes ghi phạm vi thật (kể cả giới hạn aarch64 subset và generics).

## 4. Milestone

### M0 — Baseline, hygiene & thống nhất version 0.1.0 — [x] ĐÃ HOÀN TẤT (evidence lệnh thực)
- [x] Chốt version = `0.1.0`: sửa `version_str` trong `src/cli.zig` (`0.2.0` → `0.1.0`), đối chiếu README; thêm test trong `test_cli.zig` assert `ko --version` in đúng `ko 0.1.0`. — `./zig-out/bin/ko --version` → `ko 0.1.0` EXIT=0; test "version is unified on 0.1.0" pass.
- [x] Dọn working tree: xóa `b2.log`, `b4.log`, `build.log`, `nul`; xóa `test.txt` (rỗng); chuyển `test_dict_index.ko` → `testing/test_dict_index.ko`; bổ sung `.gitignore` (`*.log`, `nul`). — `git status --porcelain` sạch (trừ 2 file config môi trường đã có trước phiên).
- [x] Chạy lại sạch từ đầu: xóa `.zig-cache`/`zig-out` → `zig build` → BUILD_EXIT=0; `zig build test --summary all` → 16/16 steps, 49/49 tests passed, TEST_EXIT=0 (baseline 0.1.0, không cache). Output lưu vào CHECKPOINTS.md.
- [x] Quét secret toàn repo — 0 khóa cứng trong source/docs/scripts compiler_ko (hit chỉ là lời khuyên bảo mật trong `.kilo/` skills, bên ngoài project).
- [x] Push commit `e75f01a6` (B1–B9 đã push ở commit trước `f2a57994`) sau khi tree sạch; cập nhật `MEMORY.md`/`CHECKPOINTS.md` theo §1.1 `AGENTS.md`. — `git push origin main` thành công.

**Tiêu chí đạt:** `ko --version` = `ko 0.1.0`; `git status --porcelain` không còn file lạ; build/test xanh không cache.

### M1 — Frontend, semantic & IR cứng cáp (đã có nền, đóng nốt đầu mối)
- [x] Cốt lõi đúng SPEC: lexer/parser/AST, resolver/type-checker, IR/SSA+CFG+dominance+phi, diagnostics đa lỗi có vị trí token (review SPEC vs `src/` đã kết luận cốt lõi đúng).
- [x] B1–B9 đóng hết (MemoryError khi dete biến null; NullUnassigned cuối chương trình; Holder đa chẩn đoán; generic conflict exit 2; `&=` thay cell; chặn cú pháp sai vị trí; `E2001`).
- [x] Kiểm chứng lại toàn bộ mã lỗi `E####` trong `documentation/detail/vi/STDERR.md` đều emit thật từ `src/` (grep đối chiếu từng mã) và có test phủ exit code tương ứng trong `test_frontend.zig`/`test_cli.zig`. — Đã grep đối chiếu: E#### trong src/ = E0001, E0002, E1001, E1002, E1015, E1016, E1018, E2001, E2002, E2004–E2007; runtime E1xxx in tên lỗi nhưng chưa kèm mã `E####` (ghi là gap M1, đã bổ sung test exit code cho E0001→2, E1001→3, E1002→3, E2001→1).
- [x] Test IR/verify: mọi chương trình hợp lệ trong `testing/` + `examples/` qua `verify` không lỗi nội bộ (7 file: testing/ko.ko, test_dict_index.ko, class_test.ko, empty_test.ko; examples/simple.ko, medium.ko, loop_algo_test.ko); chương trình sai type/scope (duplicate class → E0001) bị chặn ở semantic, không lọt xuống backend; cú pháp sai bị chặn ở parse. Test trong `testing/test_ir.zig`.
- [x] Rà soát giới hạn đã biết và ghi công khai: generics `@girc(T)` chỉ conflict detection, chưa monomorphize đầy đủ → đưa vào "Ngoài phạm vi" (§5), nêu rõ trong release notes.

**Tiêu chí đạt:** bảng mã `E####` (SPEC ↔ code ↔ test) khớp cho các mã đã phát hành; `zig build test` xanh gồm `test_frontend` + `test_ir`.

### M2 — Backend & runtime: chốt phạm vi 3 đường sinh mã
- [x] Mặc định: transpile sang mã nguồn Zig rồi biên dịch (`emit_x86_64.zig` qua `codegen.generateSource`).
- [x] `KO_BACKEND=koabi` (x86_64): dict/list/slice/string/bytes/function/class/func-call đã có harness chạy song song với transpile và assert output.
- [x] `KO_BACKEND=koabi-aarch64`: slice dọc đầu (int/freal/booling/string/bytes, printf, if/for/while, now/return) + smoke thật trên ARM CI; construct ngoài subset **fail loudly** bằng `unsupported(...)` có dòng nguồn.
- [x] Lập **ma trận parity** transpile × koabi-x86_64 × koabi-aarch64 theo nhóm tính năng (scalar, string/bytes, list/dict/slice, function/class, input, catch/error, generics) — ghi vào README (mục The three code-generation paths) và `documentation/detail/vi/ABI.md`. Nhóm chưa parity (catch, generics, list/dict/slice/function/class/input trên aarch64) được ghi là giới hạn 0.1.0; không có hành vi ngầm khác nhau giữa các backend.
- [x] Mọi construct ngoài subset ở backend KO-ABI phải lỗi biên dịch rõ ràng (kèm tên construct + dòng), tuyệt đối không sinh mã sai âm thầm — verify bởi test `koabi backend subset` (`@import` ngoài subset → `E2007`), `dicts` (KeyError exit 3), `loops` (LoopError step=0 exit 3) trong `test_harness.zig`.
- [ ] Standalone: `ko build <file.ko>` → `build/<stem>` chạy độc lập, footer hỏng báo `BuildFailed [E2007]` kèm hint rebuild; test trong `test_cli.zig`.
- [ ] Runtime dùng chung (`gen_runtime.zig` + shim `ko_rt_*`): đảm bảo cùng một chương trình cho output/exit/stderr giống hệt nhau trên cả 3 backend đối với phần tính năng thuộc subset; env được khôi phục đúng trên Linux (đã có `src/core/env.zig` — giữ test cross-compile).

**Tiêu chí đạt:** ma trận parity được publish; harness xanh trên cả transpile + koabi (x86_64) và smoke aarch64 xanh trên CI ARM.

### M3 — Stdlib v1 & builtins (phạm vi đóng băng cho 0.1.0)
- [x] Builtins nền chạy được và có harness assert output thật: `<print>`/`<printf>` (nội suy), `<input>` (nhiều dạng + EOF/sai định dạng → `EndOfInput`/`ParseError`), `<now>`, convert int/freal/booling/string/bytes, list/dict/slice, `<catch>` với mã lỗi `E####`.
- [ ] Chốt danh mục stdlib 0.1.0 tối thiểu tương ứng `detail/vi/{TYPE,PRINT,INPUT,LIST,DIC,MEMORY-ko,NOW,STDERR}.md` — tính năng nào trong SPEC chi tiết chưa có runtime thì hoặc implement kèm test output thật, hoặc hạ xuống "Ngoài phạm vi" kèm ghi chú; không để SPEC hứa mà code thiếu lặng lẽ.
- [x] Bổ sung test assert output (không chỉ exit 0) cho các nhóm còn thiếu phủ: định dạng giá trị (freal/booling/dict/list in ra — có trong test "misc": `{n:05d}`, `{pi:.2f}`, hex), toán tử trên `bytes` (==/!=/+/<len> — test "bytes operators and comparisons", cả transpile + koabi), lỗi định danh người dùng (chia 0→3, index ngoài biên→3, key thiếu→3, slice sai bước→3 — test có sẵn).

**Tiêu chí đạt:** mọi builtin thuộc danh mục 0.1.0 có ít nhất một harness case assert đúng stdout/stderr/exit.

### M4 — Import subsystem, module store & plugin
- [x] Nền Zig-only đã có: `import_subsystem/{import,installer,loader,module_store}.zig`, `@import($module)~var` kiểm tra `$`, đường dẫn quy ước, CLI `ko module install/list/search/plugins`.
- [ ] Kiểm chứng đầu-cuối offline: cài từ thư mục cục bộ/`plugins/compiler-ko/` không cần mạng, gói hỏng/thiếu khóa API phải lỗi rõ ràng và **dọn artifact tải dở** (không để lại bản cài nửa vời trong `.ko_cache`/module dir).
- [ ] Chốt phạm vi registry cho 0.1.0: nếu chưa có registry từ xa ổn định thì phát hành ở chế độ local/`plugins/` + Module Store qua biến môi trường, ghi rõ trong README; SemVer + `ko.lock` chỉ đưa vào 0.1.0 nếu implement xong kèm test (nếu không chuyển §5).
- [ ] Dọn tham chiếu module cũ: xóa khỏi README mọi nhắc tới `src/module/`, `libko_os/random/website.so` nếu không còn artifact thật — hoặc khôi phục thư mục/module tương ứng nếu quyết định giữ tính năng (một trong hai, không để treo).

**Tiêu chí đạt:** `ko module install` (local) → chương trình `.ko` dùng `@import` chạy đúng (có test), đường lỗi hiển thị `E####` + hint và không để rác.

### M5 — Loop engine
- [x] `loop_engine/loop.zig` + `loop_codegen.zig`: bước tối ưu bảo toàn ngữ nghĩa quan sát được theo `detail/vi/LOOP.md` (không unroll phá vỡ quan sát; `LoopError` step=0 đúng).
- [x] Thêm benchmark lặp lại được trong repo: `benchmarks/hotloop.ko` (vòng for 100000 + 1000, in `sum=5000050000`/`f=501`) và `benchmarks/bench.sh` (chạy `ko run benchmarks/hotloop.ko`, in exit code + thời gian ms). Chỉ dùng làm căn cứ trước/sau, không đặt ngưỡng hiệu năng làm điều kiện phát hành 0.1.0. Verify: `hotloop.ko` exit 0, output xác định; `bench.sh` exit 0, in `elapsed: <ms> ms`.
- [x] Unrolling/cache-line optimization: chưa làm trong 0.1.0 → ghi rõ "loop engine 0.1.0 chỉ bảo toàn ngữ nghĩa" trong release notes (M7).

**Tiêu chí đạt:** harness `loops`/`loopzero` xanh cả 3 backend; có benchmark script chạy được.

### M6 — CLI, REPL, completion & standalone UX
- [x] Lệnh bề mặt đã định hình: `run <file|code>`, `<file>` trực tiếp, `repl`, `build`, `module ...`, `--generate-completion`, `--version`, `--help` (`src/cli.zig`); UsageError chuẩn `E2001` + hint.
- [x] Kiểm chứng đủ **ba** shell completion (bash/zsh/fish) bằng cách sinh script và kiểm tra nội dung kỳ vọng (bash: `compgen` + `module`; zsh: `compdef` + `module`; fish: `complete -c ko` + `install`; tcsh: lỗi exit 1). Test trong `testing/test_cli.zig` ("shell completion scripts").
- [x] REPL: test "repl exits cleanly on empty stdin" in `testing/test_cli.zig` — `ko repl` với stdin EOF in "ko repl"/"bye", exit 0. (Phiên multi-chunk giữ biến qua `.ko_repl_state.txt` là gap: cần harness truyền stdin tương tác, để sau 0.1.0 hoặc làm khi có decision.)
- [x] Rà soát exit code toàn CLI: thành công 0; lỗi runtime 3 (DivideByZero/KeyError/IndexError/RangeError/LoopError/TypeError/NameError), hết input 4 (EndOfInput), lỗi cú pháp/đối sánh 1–2 (E0001/E2001) — có test exit code thật trong `test_harness.zig`/`test_cli.zig`; bảng exit code đã ghi vào README mục CLI.

**Tiêu chí đạt:** `--help` khớp hành vi thật; completion 3 shell có test; REPL chạy qua kịch bản mẫu ghi output thật.

### M7 — Tài liệu, CI & phát hành 0.1.0
- [ ] **Đồng bộ tài liệu với code thật:** viết lại mục Architecture/Components trong `README.md` theo cây `src/` hiện tại (3 tầng Zig, 3 backend, import/loop subsystem Zig); sửa hoặc archive `Overview.md`/`REVIEW.md`/`BUG.md` (đánh dấu là tài liệu cũ của kiến trúc polyglot đã xóa, dẫn tới roadmap này); đối chiếu `documentation/SPEC_INDEX.md` với `detail/vi` + `detail/en` (24 file) và ghi rõ phần nào SPEC là đích tương lai.
- [ ] **CI:** giữ 2 job (x86_64 full suite + ARM thật); bỏ mọi bước chẩn đoán tạm thời chỉ còn giá trị debug nếu đã hết cần; CI phải chạy đúng các lệnh trong §3 (build/test không cache + smoke backend).
- [ ] **Release pipeline:** audit `.github/workflows/release.yml` theo artifact `build.zig` thật (hiện chỉ có `ko`; nếu không còn `.so`/`mod_check` thì sửa bước Package tương ứng, không copy file không tồn tại); kiểm tra `Dockerfile` và `scripts/build-deb.sh` build được đúng từ tree hiện tại hoặc gỡ khỏi phạm vi 0.1.0 có ghi chú.
- [ ] **Phát hành:** push `main` sạch → CI xanh trên commit phát hành → tạo tag `v0.1.0` → release notes gồm: phạm vi đã đạt (§3), giới hạn đã biết (aarch64 subset, generics chưa mono đầy đủ, loop chưa unroll nếu còn), cách build/chạy, yêu cầu Zig 0.17.1.
- [ ] Sau phát hành: cập nhật `MEMORY.md`/`CHECKPOINTS.md` với output CI + tag thật; đóng các issue backlog cũ chỉ khi đối chiếu được bằng chứng trong code (snapshot `docs/backlog/issues-snapshot.json` thuộc kiến trúc cũ — lập lại backlog theo milestone M0–M7 này thay vì giữ issue dựa trên `Loop.cpp`/`Import.java`).

**Tiêu chí đạt:** tag `v0.1.0` tồn tại trên remote; tải artifact của release chạy được `ko --version` = `ko 0.1.0` và một chương trình mẫu; README không còn tham chiếu file đã xóa.

## 5. Ngoài phạm vi 0.1.0 (đẩy xuống 0.2.0+, ghi rõ để không ngầm hứa)

- Parity đầy đủ của KO-ABI aarch64 (ngoài subset hiện tại) và sang kiến trúc khác.
- Monomorphization generics `@girc(T)` đầy đủ (0.1.0 chỉ có conflict detection + giới hạn công khai).
- Loop unrolling / tối ưu hiệu năng sâu (chỉ benchmark + bảo toàn ngữ nghĩa trong 0.1.0).
- Registry từ xa + `ko.lock`/SemVer đầy đủ nếu M4 không đóng trong 0.1.0.
- Concurrency, FFI mở rộng, tooling ngoài SPEC `Future Extensions` — giữ ở tầng SPEC định hướng, không coi là cam kết của 0.1.0.

## 6. Thứ tự thực thi khuyến nghị

1. **M0** (version + hygiene + baseline không cache) — chặn mọi thứ khác.
2. **M7-phần tài liệu/README** làm sớm song song để mọi milestone sau có "sự thật công khai" mà đối chiếu.
3. **M1 → M2 → M3**: chuẩn hoá lỗi/gen → parity backend → stdlib đóng băng.
4. **M4 → M5 → M6**: import/module, loop, CLI/REPL/completion.
5. **M7-phần phát hành** cuối cùng: CI xanh trên commit sạch → tag `v0.1.0` → release notes.

## Phụ lục A — Roadmap cũ bị thay thế (để tránh lặp lại)

| Mục roadmap cũ | Vì sao không còn áp dụng |
|---|---|
| Bytecode VM (`src/vm.zig`, `src/bytecode.zig`, backend wired) | File đã xóa khỏi repo; pipeline hiện tại là transpile + KO-ABI native, không có VM/bytecode |
| `libko_loop` / `Loop.cpp` (C++) | Đã thay bằng `src/loop_engine/*.zig` Zig-only |
| `Import.java` / Java bridge | Đã thay bằng `src/import_subsystem/*.zig` |
| C# CI job | Repo không có mã C#; CI hiện tại là Zig x86_64 + ARM (`.github/workflows/ci.yml`) |
| "chưa verify vì thiếu toolchain, zig build ghi xanh" | Nay đã verify trực tiếp: `zig build` exit 0, `zig build test --summary all` 16/16, CI 2 job |
| Milestone 8 "C++/Java tiers" trong cấu trúc bắt buộc | Trái SPEC Zig-only hiện hành (`AGENTS.md` §2, SPEC Phần I) — bị loại |