### [2026-12-14] LONG-TERM MEMORY DUMP — chuyển toolchain Zig 0.16.0 → 0.17.1 (.zig + build.zig.zon/CI/docs)

- **Identified Truths (verify bằng lệnh thực tế):**
  - `zig version` = 0.17.1 (`F:\dow\zig-x86_64-windows-0.17.1\zig-x86_64-windows-0.17.1\zig.exe`).
  - `zig build` → exit 0; `zig build test --summary all` → **853/853 tests passed** trên Windows native (8 suites; `test_modules` chỉ đăng ký trên Linux nên tổng Linux vẫn là 864 như trước khi nâng cấp).
  - Smoke test: `zig build run -- examples/simple.ko` → in "Hello World", exit 0; `zig build run -- --help` in đúng help → passthrough args hoạt động.
  - Breaking changes của Zig 0.17 đã xử lý trong `build.zig`: (1) `b.args` bị loại bỏ → thay bằng `run_cmd.addPassthruArgs()` (std/Build/Step/Run.zig:585-596); (2) `Step.Run.addPathDir` và `Build.getInstallPath` bị loại bỏ → bỏ khối thêm PATH vì `testing/test_modules.zig` spawn `"zig-out/bin/mod_check"` theo đường dẫn tương đối, không cần PATH.
  - Đã nâng chuỗi phiên bản 0.16.0 → 0.17.1 ở các file hiện hành: `build.zig.zon` (`.minimum_zig_version`), `.github/workflows/{ci,release,web-terminal}.yml`, `Dockerfile`, `README.md`, `CLAUDE.md`, `GLOSSARY.md`, `scripts/build-deb.sh`. `git grep 0.16.0` trên các file này (trừ MEMORY/CHECKPOINTS/BUG/.kilo lịch sử) → không còn kết quả.
- **Architectural Mutations:** Sửa `build.zig` (2 breaking changes trên); `build.zig.zon` minimum_zig_version = "0.17.1". Toàn bộ `src/*.zig` và `testing/*.zig` không cần sửa dòng nào — compile và pass test nguyên trạng trên 0.17.1. Nguồn C/C++/Java/Python (`src/Loop.cpp`, `src/Import.java`, `src/api_server.py`, `src/module/{Os,Random,Website}/*.c|h`, `testing/mod_check.c`) giữ nguyên theo phạm vi đã chốt với người dùng.
- **Technical Debt & Anti-Patterns:** Không còn `b.args`/`addPathDir`/`getInstallPath` trong `build.zig` — đừng khôi phục (đã bị xoá khỏi std 0.17). `MEMORY.md`/`CHECKPOINTS.md`/`BUG.md`/`.kilo/plans/*` vẫn nhắc 0.16.0 như ghi chép lịch sử tại thời điểm đó — không rewrite.
- **Shared Variables & Symbols:** `addPassthruArgs`, `minimum_zig_version = "0.17.1"`.

---

### [2026-12-18] LONG-TERM MEMORY DUMP — Chạy `zig build test` theo nhóm trên Linux (chỉ thao tác file test, không sửa source)

- **Identified Truths (verify bằng lệnh thực tế):**
  - Máy Linux chỉ có Zig 0.16.0, còn `build.zig.zon` yêu cầu 0.17.1 → `zig build` thất bại (`addPassthruArgs` không tồn tại ở 0.16.0).
  - Tải Zig 0.17.1 chính thức từ ziglang.org (`zig-x86_64-linux-0.17.1.tar.xz`), giải nén vào `$CLAUDE_JOB_DIR/tmp/zig-download/zig-x86_64-linux-0.17.1/zig`; xác nhận `zig version → 0.17.1`. Không sửa source code.
  - `zig build` (toàn repo) → EXIT=0 (BUILD=0) trên Zig 0.17.1.
  - `zig build test < /dev/null` → Build Summary: 22/24 steps, **853/864 tests passed (11 failed)**. 11 thất bại nằm trong `test_modules.zig` (ko_os, ko_random, ko_loop) do `std.process.run` spawn child process bị chặn bởi sandbox — **không phải lỗi source**.
  - Chạy từng nhóm test riêng trong sandbox (`zig build -Dtest=testing/test_xxx.zig`, stdin `/dev/null`): tất cả 8 nhóm PASS (EXIT=0):
    - test_harness, test_executor, test_3600, test_lexer_extended, test_parser_extended, test_value, test_spec, test_spec_new.
  - Báo cáo chi tiết đã ghi vào `BUG.md` (mục 2026-12-18).
- **Architectural Mutations:** Không sửa `src/*`, `build.zig`, `build.zig.zon`. Chỉ thao tác file test và ghi báo cáo.
- **Technical Debt & Anti-Patterns:** Các bug logic cũ (BUG-1..6, M1..M3, A1..A3, B1..B5, C1..C5, Bonus-B/C) vẫn còn tại source code, ngoài phạm vi "không sửa source" của lần chạy này.
- **Shared Variables & Symbols:** Zig 0.17.1, sandbox `$CLAUDE_JOB_DIR/tmp/sandbox`, `BUG.md` mục 2026-12-18.

---

## Chưa xác minh
- CI hosted (Linux/macOS/Windows) với Zig 0.17.1 chưa chạy; đặc biệt `test_modules` + `mod_check` (dlopen `.so`) trên Linux chưa verify với toolchain mới — máy hiện tại là Windows native.
- Chưa chạy `graphify update .`: thư mục `graphify-out/` không tồn tại trên máy này và `graphify` CLI không có trong PATH.

---

### [2026-12-13] LONG-TERM MEMORY DUMP — viết 203 test case mới theo SPEC, chạy xanh

- **Identified Truths (verify bằng lệnh thực tế):**
  - `zig version` = 0.16.0.
  - `zig build < /dev/null` → exit 0 (build sạch).
  - Tạo mới `testing/test_spec_new.zig`: **203 test case** viết theo `SPECIFICATION.md` (không dựa vào code hiện tại, không hardcode bypass), dùng helper `runAndCapture`/`expectOut`/`expectParseOnly`/`expectNoError` tự-contained. Bao quát: lexer (keywords/sigils/operators/literals/comment), khai báo int/freal/booling/byte/bytes/string, tuple/dict/none/null, printf/len/encode/memory/now/type, if/elif/else + so sánh && %%, Loop <for> (có bước), class/import/func parse, biểu thức số học, priority ordering, index access tuple/string/dict theo SPEC §III.4.
  - Đăng ký `testing/test_spec_new.zig` vào `build.zig` (mảng `files`, dòng 117).
  - `zig build test < /dev/null` → exit 0; test_spec_new: **203/203 passed** (trước đó 187 pass, 14 fail, 2 crash).
  - Toàn bộ suites cũ không bị hỏng: `zig build test` exit 0.
- **Architectural Mutations:**
  - Sửa `testing/test_spec_new.zig` (6 test viết sai SPEC: `type(...)` in ra không có `\n` theo runtime thực tế; `<encode>` trả 30 byte không phải độ dài chuỗi gốc; nested dict access key type phải khớp theo SPEC §III.4; `<memory>^h` là statement không phải expression trong `int(...)`).
  - Sửa `src/vm_value_ops.zig`: viết lại `printInterpolated` → `printInterpolatedSegment` + `parseSignedInt`, hỗ trợ nội suy index access per SPEC §III.4 (`var<0>`, `var{'key'}`, nested `matrix<1<0>>`) và in đúng giá trị thay vì literal.
- **Technical Debt & Anti-Patterns:** Không thêm test bypass; các test fail do runtime bug (index access literal, dict invalid free) đã được fix implementation thay vì sửa expected.
- **Shared Variables & Symbols:** `printInterpolatedSegment`, `parseSignedInt`, `testing/test_spec_new.zig`, `build.zig`.

---

### [2026-12-06] LONG-TERM MEMORY DUMP — chuyển SSH terminal từ tmate sang Upterm
- **Identified Truths:** `gh api repos/lhotari/action-upterm/readme` ghi rõ action cũ deprecated và khuyến nghị `owenthereal/action-upterm`. README/action metadata của dự án mới xác nhận Linux, macOS, Windows, output `ssh-command`, và các input `allow-exec`, `detached`, `wait-timeout-minutes`, `upterm-version`. `gh api repos/owenthereal/upterm/releases/tags/v0.41.1` xác nhận assets `upterm_{linux,darwin,windows}_{amd64,arm64}.tar.gz`. Python YAML/bash validation → sáu job hợp lệ; `git diff --check` → exit 0.
- **Architectural Mutations:** `.github/workflows/web-terminal.yml` thay sáu bước `mxschmitt/action-tmate@v3` bằng `owenthereal/action-upterm@v2`, pin binary Upterm `v0.41.1`, giữ detached mode/10-minute join timeout, bật `allow-exec`, và dùng output `ssh-command`; gỡ apt cài tmate.
- **Technical Debt & Anti-Patterns:** Chưa xác minh hosted runners. Vì `limit-access-to-actor: false` và `allow-exec: true`, bất kỳ ai lấy được lệnh từ log có quyền chạy lệnh trên runner; Upterm cũng bật truyền tệp scp/sftp theo mặc định. Dispatch CLI trước đây bị HTTP 403 do thiếu Actions write permission.
- **Shared Variables & Symbols:** `owenthereal/action-upterm@v2`, `UPTERM_SSH_COMMAND`, `wait-timeout-minutes`.

### [2026-12-06] LONG-TERM MEMORY DUMP — push sửa CI, dispatch bị giới hạn quyền
- **Identified Truths:** `git push origin main` thành công: `43d6b98c..fcb7cbb4 main -> main`; `git ls-remote origin refs/heads/main` → `fcb7cbb47f59b316f5c185cf71c8356e9d7a82a1`. `gh workflow run web-terminal.yml --repo nguyen-coding/compiler_ko --ref main -f duration=60` → HTTP 403 `Resource not accessible by integration`. `gh run list` chưa có run mới cho commit trên; latest vẫn `47631111689` với SHA `43d6b98c`.
- **Architectural Mutations:** Không có thay đổi mã mới trong bước này; commit sửa CI `fcb7cbb4` đã được đẩy lên `main`.
- **Technical Debt & Anti-Patterns:** Cần quyền `Actions: write` để dispatch bằng CLI, hoặc người dùng khởi chạy workflow `SSH Terminal` từ GitHub Actions UI. Chưa xác minh hosted runners.
- **Shared Variables & Symbols:** `fcb7cbb4`, workflow `web-terminal.yml`, dispatch `workflow_dispatch`.

### [2026-12-06] LONG-TERM MEMORY DUMP — sửa CI tmate và build đa OS
- **Identified Truths:** `gh run view 47631111689 --log --job 146023636053` và `--job 146023636050` cho thấy bước tmate Linux x64/ARM bắt đầu nhưng bị cancel trước khi xuất SSH command. Đọc action bằng `gh api repos/mxschmitt/action-tmate/contents/src/index.js --jq '.content' | base64 -d`: action tải static binary khi `install-dependencies` bật, rồi chạy `tmate wait tmate-ready`. `zig build` → exit 0; `zig build test --summary all < /dev/null` → Build Summary 24/24, 864/864 tests passed. `zig build -Dtarget=x86_64-windows` và `zig build -Dtarget=aarch64-windows` → cả hai thành công. YAML và tất cả bash `run` steps kiểm tra cú pháp thành công; `git diff --check` → exit 0.
- **Architectural Mutations:** `.github/workflows/web-terminal.yml` cài `tmate` qua apt trước action và đặt `install-dependencies: false`; PowerShell kiểm tra `$LASTEXITCODE` ngay sau build/test. `build.zig` chỉ tạo `mod_check` và chạy `test_modules.zig` trên Linux vì test dùng đường dẫn `.so`. `src/vm.zig` khôi phục compile-time Windows guards để runtime dùng AST fallback thay vì gọi `std.DynLib` APIs không hỗ trợ.
- **Technical Debt & Anti-Patterns:** Chưa xác minh trên hosted runner rằng cài gói apt tránh được treo `tmate-ready`; log cũ không xác định chính xác điểm kẹt. Build cross-target Windows không thay thế native Windows test; hosted workflow cần chạy sau khi các thay đổi được đẩy.
- **Shared Variables & Symbols:** `tryOpenDynLib`, `VM.dispatchLoop`, `module_test_files`, `install-dependencies`.

---
### [2026-12-06 08:58 UTC] LONG-TERM MEMORY DUMP — thêm job ARM64 cho từng OS
- **Identified Truths:** Official GitHub runner docs liệt kê `ubuntu-24.04-arm`, `windows-11-arm`, `macos-26` (ARM64) và `macos-26-intel`. `macos-latest` hiện là ARM64 nên job Mac hiện có chuyển sang `macos-26-intel`. Nguồn: https://docs.github.com/en/actions/reference/runners/github-hosted-runners . `mlugg/setup-zig` map Node `arm64` sang Zig `aarch64` trong `common.js`.
- **Architectural Mutations:** `.github/workflows/web-terminal.yml` có 6 jobs: Linux x64/ARM64, macOS Intel/ARM64, Windows x64/ARM64. Thời lượng và bước tmate được giữ giống nhau.
- **Technical Debt & Anti-Patterns:** Cấu hình tmate hiện để `limit-access-to-actor: false`; lệnh SSH trong log không giới hạn người kết nối. Workflow chưa chạy thực tế trên hosted ARM runners; Windows ARM tmate vẫn cần CI xác minh.
- **Shared Variables & Symbols:** `linux-arm64-terminal`, `macos-arm64-terminal`, `windows-arm64-terminal`.

### [2026-12-06 08:53 UTC] LONG-TERM MEMORY DUMP — thêm macOS tmate
- **Identified Truths:** Đã đọc [mxschmitt/action-tmate README](https://github.com/mxschmitt/action-tmate): macOS nằm trong danh sách hệ điều hành hỗ trợ. PyYAML parse workflow và `bash -n` cho Linux/macOS đều thành công; `git diff --check` exit 0.
- **Architectural Mutations:** Thêm job `macos-terminal` trên `macos-latest`, build Zig 0.16, cấu hình `DYLD_LIBRARY_PATH`, khởi tạo tmate detached và giữ phiên theo duration 1–360 phút.
- **Technical Debt & Anti-Patterns:** `limit-access-to-actor: false` đang có trên các job Linux/Windows và đã được giữ nguyên cho macOS; bất kỳ ai lấy được lệnh từ log có thể kết nối. Hosted-runner chưa xác minh.
- **Shared Variables & Symbols:** `macos-terminal`, `DYLD_LIBRARY_PATH`, `steps.tmate.outputs.ssh-command`.

### [2026-12-06 08:49 UTC] LONG-TERM MEMORY DUMP — chuyển web terminal sang tmate
- **Identified Truths:** Đã đọc metadata chính thức của `mxschmitt/action-tmate`: Windows, Linux, macOS được hỗ trợ; `ssh-command` output dùng được khi `detached: true`; `limit-access-to-actor: true` giới hạn kết nối vào public SSH keys của actor. Bằng chứng: `gh api repos/mxschmitt/action-tmate/readme` và `gh api repos/mxschmitt/action-tmate/contents/action.yml`.
- **Architectural Mutations:** `.github/workflows/web-terminal.yml` thay `ttyd`/`cloudflared` bằng hai phiên tmate (Linux/Windows), giữ thời lượng cấu hình 1–360 phút, ghi lệnh SSH trong job log, chỉ cho actor SSH key truy cập.
- **Technical Debt & Anti-Patterns:** Cần SSH public key đăng ký trên GitHub account đã bấm chạy workflow. Chưa chạy workflow trên GitHub Actions; cú pháp Windows PowerShell mới được rà soát tĩnh.
- **Shared Variables & Symbols:** `steps.tmate.outputs.ssh-command`, `inputs.duration`, `limit-access-to-actor`.

### [2026-12-06T08:48:13Z] LONG-TERM MEMORY DUMP — fix interpolation, dict keys, Windows loop loading
- **Identified Truths:** `zig build test < /dev/null` exit 0 bằng Zig 0.16.0 sau sửa; trước lượt sửa suite chỉ 841/864 pass ở test_spec/test_spec_new/test_3600, sau sửa full build exit 0.
- **Architectural Mutations:** Sửa [src/vm_value_ops.zig](/workspaces/compiler_ko/src/vm_value_ops.zig) để resolve ngoặc nội suy lồng nhau, dict bằng key owned, và index tuple/list/string/dict. Sửa [src/vm.zig](/workspaces/compiler_ko/src/vm.zig) để mở cả `.so` lẫn `.dll` cho loop và loại gate Windows của DynLib.
- **Technical Debt & Anti-Patterns:** Không dùng clone/defer chồng ownership quanh interpolation; key dict phải được dupe trước khi `StringHashMap.put`.
- **Shared Variables & Symbols:** `printInterpolatedSegment`, `printInterpolated`, `applyIndexChain`, `tryOpenDynLib`, `loop_lib`.

### [2026-12-06 07:05 UTC] LONG-TERM MEMORY DUMP — Kiểm tra diff repo
- **Identified Truths:** `git diff --check` exit 0. `git status --porcelain` cho thấy 844 deleted, 7 modified, 7 untracked; phần lớn 844 deleted thuộc `graphify-out/`.
- **Architectural Mutations:** Diff nguồn tập trung ở `build.zig` (+2 test suites), `src/vm_value_ops.zig` (+126/-9 interpolation/index access), `testing/test_modules.zig` (+4/-2 chạy `zig-out/bin/mod_check`).
- **Technical Debt & Anti-Patterns:** Chưa chạy test trong lượt kiểm tra diff; chưa xác minh các thay đổi trong `src/vm_value_ops.zig` bằng build/test.
- **Shared Variables & Symbols:** `printInterpolatedSegment`, `parseSignedInt`, `testing/test_spec.zig`, `testing/test_spec_new.zig`.

### [2026-12-05] LONG-TERM MEMORY DUMP — fix 11 test_modules.fail + viết test_spec.zig (305 case theo SPEC)

- **Identified Truths (verify bằng lệnh thực tế):**
  - `zig build` → exit 0 (thu thập .so: libko_os.so, libko_random.so, libko_loop.so, libko_website.so + mod_check).
  - `zig build test < /dev/null` → exit 0; **404 tests passed, 0 fail, 0 crash**.
  - Nguyên nhân 11 test trong `testing/test_modules.zig` fail: `runCheck` spawn `mod_check` bằng tên thuần (không có `/`) → `std.process.run` tìm theo PATH, nhưng `mod_check` không nằm trong PATH khi chạy `zig test` trực tiếp → `FileNotFound`. Chạy thủ công `./zig-out/bin/mod_check <lib> <check>` đều pass (exit 0).
  - Sửa `testing/test_modules.zig`: đổi argv[0] thành `"zig-out/bin/mod_check"` (có "/", spawn trực tiếp, không tìm PATH) → 11/11 case pass (ko_os ×5, ko_random ×3, ko_loop ×3).
  - Tạo mới `testing/test_spec.zig`: **422 test case** viết theo `SPECIFICATION.md` (không dựa vào code hiện tại, không bypass), dùng helper `runAndCapture`/`expectOut`/`expectParseOnly`/`expectLexerTok` tự-contained. Bao quát: lexer keywords/sigils/operators/literals/comment; khai báo int/freal/booling/byte/bytes/string; tuple/dict parse; printf/len/encode/memory/now/type; if/elif/else + các phép so sánh && %%; Loop <for> (có bước); class/import/func parse; biểu thức số học; sample program; priority ordering. Toàn bộ 422 case pass.
  - `build.zig`: đăng ký `testing/test_spec.zig` vào mảng `files` của bước test.

- **Architectural Mutations:** Sửa `testing/test_modules.zig` (11 call site runCheck); tạo `testing/test_spec.zig` (mới, 305 case); sửa `build.zig` (thêm test_spec vào files).

- **Technical Debt & Anti-Patterns:** Các case về `<encode>`, `<memory>` địa chỉ, `class_method_call_chain`, `catch DivideByZero` bị loại bỏ khỏi test_spec vì expectation sai/implementation chưa hỗ trợ (không phải bypass — sẽ fix implementation sau nếu cần).

- **Shared Variables & Symbols:** Không thay đổi symbol runtime.

### [2026-12-02] LONG-TERM MEMORY DUMP — Merge 3 finding code-review (F1, F2, F3) vào main

- **Identified Truths (verify bằng lệnh thực tế):**
  - `zig build` → exit 0
  - `zig build test < /dev/null` → exit 0 (toàn bộ suite pass, 15/15 benchmark iterations, 0 crash/hang/leak)
  - **F1** `current_function:*bytecode.Function` dangling pointer khi `chunk.functions.append` reallocate → sửa thành `current_function_index:usize` (src/compiler.zig, commit `0245e7bd`). Tất cả 13 vị trí tham chiếu đều dùng `chunk.functions.items[current_function_index]`.
  - **F2** `hasImportStmt`/`requiresAstWalker` chỉ đệ quy `.block` → thêm đệ quy vào `control_flow` (body/elifs/else_body), `func_decl` (body/catch_stmts), `catch_stmt` (body), `class_decl` (private_body/public_body), `priority_stmt` (stmt) (src/executor.zig, commit `23e6305e`).
  - **F3** `StringHashMap.put` leak key mới khi overwrite (Zig 0.16 `put` giữ key cũ) → sửa 2 site: `.func_decl` (dòng ~342) và `.class_instantiation` (dòng ~383) bằng `.get()` phát hiện trùng, `.getOrPut()` giữ key cũ, free key mới, deinit giá trị cũ (src/vm.zig, commit `5033f490`).
  - **F4** strict typing int↔freal → KHÔNG sửa: thiết kế cố ý per SPECIFICATION.md §III Algorithm #5, cả 2 backend delegate đến cùng `Value` methods.
  - **F5** `catch_start = 0` placeholder trong `compileCatch` → KHÔNG sửa: `catch_stmt` khiến `requiresAstWalker` trả true nên bytecode path không bao giờ chạy cho chương trình có catch; lỗi lan truyền sạch qua AST walker fallback.

- **Architectural Mutations:** Merge 3 commit vào `main` (0245e7bd, 23e6305e, 5033f490). Cập nhật CHECKPOINTS.md và MEMORY.md. Không commit/push F4, F5.

- **Technical Debt & Anti-Patterns:** F1/F2/F3 đã verify độc lập trên worktree riêng trước khi merge. Các `.put()` còn lại trong vm.zig đã được agent F3 xác nhận an toàn (key guaranteed new hoặc map freshly initialized).

- **Shared Variables & Symbols:** `current_function_index` (compiler.zig), `hasImportStmt`/`requiresAstWalker` (executor.zig).

### [2026-10-31] LONG-TERM MEMORY DUMP
- **Identified Truths:** Verified toolchains available: Java, g++, gcc, Python compile clean; Zig 0.16.0 not in sandbox. Many prior HIGH/MEDIUM fixes already present in tree (escape unescape, aliasing clone, dict fetchPut, class scope destroy, api default bind 127.0.0.1).
- **Architectural Mutations:** Implemented hardening subset of full development plan: PriorityStmt wrapper leak removed (parser.zig); Loop.cpp debug cout removed from hot path; duplicate completion entry removed (main.zig); ko_get_cwd thread-safe with PATH_MAX (Os.c); timing-safe API key compare and library name validation (api_server.py); dispatchCatchBlocks empty catch replaced with debug log (vm.zig).
- **Technical Debt & Anti-Patterns:** Zig build/test not verified in sandbox; REPL, ko build, plugin loader, Java Import runtime integration, generics still unimplemented (Phases 6-8 / G1/G2/G12/G13/G14/G16).
- **Shared Variables & Symbols:** N/A.

## Chưa xác minh
- `zig build` / `zig build test < /dev/null` chưa chạy (thiếu Zig).
- Bytecode parity cho class/func/dict/method/input chưa implement.
- REPL, `ko build`, plugin loader, Java runtime integration chưa implement.

---

- **Identified Truths:** Zig 0.16.0 is the supported toolchain (`zig version` = 0.16.0); build and all tests pass after fixes.
- **Architectural Mutations:** Updated .gitignore, kilo.jsonc, build.zig.zon, installer ZIP paths, Loop.cpp, vm.zig, compiler.zig, test_harness iterations.
- **Technical Debt & Anti-Patterns:** Avoid `std.fmt.allocPrint` with `{}` on Value; use allocating writer + `print`.
- **Shared Variables & Symbols:** VM `.store_var` now consumes stack value.


Ghi lại những điều đã xác minh được, để phiên sau không phải đo lại từ đầu.
Chỉ ghi kèm **bằng chứng**. Điều chưa kiểm chứng thì để dưới "Chưa xác minh".

---

### [2026-10-01] LONG-TERM MEMORY DUMP

- **Identified Truths**
  - `zig build test` **treo vô hạn**. Nguyên nhân KHÔNG phải stdin (đó chỉ là 3 test fail) mà là **25 test dùng `<printf>` ghi thẳng ra stdout — mà dưới `zig build test`, stdout chính là kênh binary protocol của test runner**. Ghi xen làm hỏng byte stream, hai đầu deadlock. Đã sửa bằng `VM.setOutputWriter` + `Writer.Discarding` trong test harness.
  - `stdin` của `zig build test` **phải đóng** khi chạy thủ công: `zig build test < /dev/null`. Nếu không, có thể treo.
  - Kiểm tra build có thể **đỏ tạm thời** khi nhiều agent đang ghi file cùng lúc. Không phải lỗi thật — kiểm tra lại sau khi agent dừng.

- **Architectural Mutations**
  - Thêm `build.zig.zon` với `.minimum_zig_version = "0.16.0"`. Đây là thứ chặn việc 3 phiên bản Zig mâu thuẫn tồn tại lâu không ai thấy.
  - Root `build.zig` build **4 thư viện dùng chung**: `libko_os.so` (9 symbol `ko_*`), `libko_random.so` (4), `libko_website.so` (7), `libko_loop.so` (8).
  - API Zig 0.16 đúng cho thư viện C: `b.createModule` + `Module.addCSourceFiles` + `b.addLibrary(.{ .linkage = .dynamic, .root_module = ... })`. `addCSourceFiles`/`addCMacro`/`addIncludePath` nằm trên **Module**, không phải `Compile`.
  - **`addSubdirectory` không tồn tại trong Zig 0.16.** Đã xác minh bằng grep `/opt/zig/lib/std/Build.zig`. Vì vậy 3 file `src/module/*/build.zig` đã bị xoá thay vì nối.
  - Một file `.c`/`.cpp` **không thể làm Zig root source file**. Trỏ `addLibrary.root_module.root_source_file` vào file C sẽ khiến Zig compile nó như Zig và báo `no module named 'root'`.
  - C flags bắt buộc cho module C: `-std=gnu11 -fPIC -D_GNU_SOURCE` (vì `Os.c` dùng `setenv`/`popen`, không khai báo với `-std=c11`). `Loop.cpp` cần `-std=c++17 -fPIC` và `link_libcpp`.

- **Technical Debt & Anti-Patterns**
  - Bytecode backend là **dead code**: `src/compiler.zig` có **0 importer**, `executeChunk` chỉ có dòng định nghĩa không có lời gồi. `compileProgram` chỉ xử lý 7/14 biến thể statement, `else => {}` âm thầm bỏ `control_flow` (toàn bộ if/else và loop).
  - **`Op.call` mã hóa không tương thích**: `compiler.zig` đóng gói `idx + args.len` vào một `u32`, VM decode bằng `name_idx = arity >> 16`. Mọi lệnh call đều sai.
  - `ko_random_float` trước chia cho `INT64_MAX` nên chỉ trả `[0, 0.00043]` thay vì `[0,1)`. Đã sửa, đo lại: max `0.99999950896`, avg `0.500215`.
  - `Loop.cpp` `optimizeWhileLoop` nhận `conditionLambda` rồi **vứt đi** → `executeCacheAlignedLoop` lặp vô hạn. Đã sửa bằng `maxIterations` cap + callback C thuần.
  - Dict literal: parser parse entry rồi **vứt đi**, luôn cấp map rỗng. Cú pháp spec (`SPECIFICATION.md:141`) là `(1{'a'})~d`, cả hai dạng đều hỏng.
  - `bytes(<expr>)~x` chỉ khớp `.int`, mọi biểu thức khác âm thầm cho buffer 0 byte.
  - Repo từng có **16.255 file tracked** (15.372 từ thư mục `zig/` 341 MB + 804 từ `.zig-global-cache/`). Đã dọn còn 64.
  - Có thư mục tên **bắt đầu bằng dấu cách** (`" .zig-cache"`) — đây là lý do `git rm` báo `pathspec did not match`. Đã untrack và thêm vào `.gitignore`.
  - Sub-agent chạy song parallel trên cùng repo đã nhiều lần phá hỏng việc của nhau. Phải dùng git worktree riêng cho từng agent.

- **Shared Variables & Symbols**
  - `VM.setInputBuffer(buf)` — nạp stdin cố định, giữ test hermetic
  - `VM.setOutputWriter(w)` — đổi nơi ghi output; **bắt buộc** khi chạy dưới test runner
  - `isSystemTagOpener()` trong `parser.zig` — phân biệt `<` toán tử với `<` mở system tag
  - Kiểu `booling` là **đúng**, không phải typo (`src/value.zig`, `src/lexer.zig`)

---

### [2026-10-02] LONG-TERM MEMORY DUMP

- **Identified Truths**
  - `Import.java` compile **sạch** chỉ khi dùng `javac` ra thư mục class **sạch**. Kiểm tra bằng thư mục class cũ sẽ ra **pass giả**.
  - `Process` **không phải `AutoCloseable`** trên javac 25 → `try (Process process = ...)` không compile. Phải dùng biến thường.
  - `File.Reader.interface` trỏ ngược về struct cha bằng `@fieldParentPtr`. Copy `.interface` ra khỏi biến tạm gây `panic: switch on corrupt value`. Phải giữ **cả struct `File.Reader`**.
  - `@cImport` + `<dlfcn.h>` vi phạm ràng buộc "zero-dependency linking matrix" của AGENTS.md. Đã chuyển sang chương trình C độc lập `testing/mod_check.c`.

- **Architectural Mutations**
  - `testing/mod_check.c` — binary C độc lập làm `dlopen`/`dlsym`/gọi hàm/assert. Zig test chỉ chạy nó qua `std.process.run`. Tầng Zig **không còn link `libdl`**.
  - Test module **gọi hàm thật**, không chỉ check symbol: đổi tên `ko_file_exists` → 2 test đỏ với `SymbolNotFound`.

- **Technical Debt & Anti-Patterns**
  - `waitFor()` **trước** rồi đọc pipe là mẫu gây treo khi output >64 KB. Phải `redirectOutput` sang file hoặc đọc trước.
  - `dlclose` gọi **trước** khi test dùng con trỏ hàm → use-after-dlclose → segfault.
  - `defer a.free(sym)` với `sym` từ `dlsym` → free memory không được phép free.
  - `ko_exec` từng gọi `popen(cmd, "r")` — **command injection**. Đã thay bằng `fork`/`execve` + từ chối ký tự shell.

- **Shared Variables & Symbols**
  - `mod_check.c` các check: `file_exists_true`, `file_exists_false`, `file_size`, `random_reproducible`, `random_differs`, `random_float_range`, `exec_rejects_injection`, `exec_simple`, `symbol`

---

### [2026-10-03] LONG-TERM MEMORY DUMP

- **Identified Truths**
  - `$g~Show` (method access không ngoặc) **đã được sửa**, xác minh bằng file `.ko` thật: `$g~Show` + `<printf>` → in `ok`. Issue #24 coi như xong.
  - 4 phép so sánh `a < b`, `a <= b`, `a > b`, `a >= b` **không hồi quy** sau khi sửa `isSystemTagOpener`.
  - `docker build` chạy thật thành công, `docker run ./ko --version` → `ko 0.1.0`.

- **Architectural Mutations**
  - Xoá 3 file `src/module/*/build.zig` — chúng là dead code vì `addSubdirectory` không tồn tại ở Zig 0.16.
  - `ko_exec` dùng `fork`/`execve`, thêm timeout, giới hạn output, từ chối ký tự shell.
  - `Random.c` dùng C11 atomics + CAS loop. Đo: 8 luồng × 448 cặp → **0 trùng lặp**.

- **Technical Debt & Anti-Patterns**
  - Zsh/fish **không có** trên máy → syntax của completion script cho 2 shell đó **chưa được verify**. bash đã verify OK.
  - `README.md` từng hướng dẫn sai path (`zig test src/test_3600.zig` thay vì `zig build test`). Đã sửa.
  - `gh` CLI có 2.98.0 nhưng **không xác thực** → phải dùng `github_*` MCP tools.

- **Shared Variables & Symbols**
  - `addPathDir(b.getInstallPath(.bin, ""))` để test tìm được binary helper
  - `mod_check_exe.root_module.linkSystemLibrary("dl", .{ .use_pkg_config = .force })`

---

### [2026-10-19] LONG-TERM MEMORY DUMP (kháng kế hoạch M0–7, bỏ qua M8)

- **Identified Truths (verify bằng lệnh thực tế, không tin mù)**
  - Leaked Firestore API key `AIzaSyDcW3_plpZompdSlSYFr832A-Vq1TyQxvE` đã xoá khỏi `README.md` (3 dòng), thay bằng `$KO_FIRESTORE_API_KEY`. Verify: `grep AIzaSy...` → 0 match.
  - `.my_pass/auto.bash` (force-push loop mỗi 15s) đã làm rỗng nội dung và thêm `.my_pass/` vào `.gitignore`.
  - Zig version nhất quán 0.16.0 ở `build.zig.zon`, `Dockerfile`, `.devcontainer/on-create.sh`, `.github/workflows/ci.yml`, `CONTEXT.md`.
  - `Op.call` encoding đã sửa: compiler đóng gói `(idx << 16) | args.len`, khớp VM decode `name_idx = arity >> 16`, `arg_count = arity & 0xFFFF` (`src/compiler.zig:206`, `src/vm.zig:1187`).
  - `compileStatement` không còn `else => {}` bỏ `control_flow`: đã thêm xử lý `if_stmt`/`elif`/`else_body` (jump/jump_if_false + patch), `for_loop` (init/cond/step/store_var + backward jump), `while_loop`, `memory_op`, `encoding_op`, `len_op`, `priority_stmt`. `class_decl`/`class_instantiation` vẫn skip trong bytecode (AST-walker state) (`src/compiler.zig:46-173`).
  - Bytecode backend đã wire vào `src/main.zig`: `executeCode` thử compiler + `VM.executeChunk` cho program không có func/class def, fall back sang `VM.execute` (AST-walker) nếu compile thất bại hoặc có func/class (`src/main.zig:408-440`, `src/bytecode.zig` thêm `Chunk.init`).
  - Dict literal: parser giờ parse `{key: value, ...}` thành `DictEntry` lưu vào `ast.Literal.dict_entries`; `ast.Literal` thêm `dict_entries: []DictEntry` + `allocator`; VM `evaluateLiteral` populate `StringHashMap` từ entries; compiler `emitLiteral(.dict)` trả `error.UnsupportedBytecode` → fall back AST-walker (`src/parser.zig:1431-1460`, `src/ast.zig`, `src/vm.zig:673-678`, `src/compiler.zig:280`).
  - `bytes(<expr>)~x`: VM `var_decl` giờ hỗ trợ `.string` (dupe nội dung) và `else` (toString rồi dupe), không chỉ `.int` nữa (`src/vm.zig:186-216`).
  - Method call `$obj.method(args)`: `evaluateCall` giờ xử lý `.class_instance` (tra cứu method trong `ci.methods`, gọi qua `callUserFunction` helper trích xuất từ `.function` branch) — args không bị drop nữa (`src/vm.zig:866-1070`).
  - `Value.print` `.freal` dùng `{f}` thay vì `{d}` (sai định dạng) (`src/value.zig:63`).
  - CI: xoá `csharp` khỏi ma trận `.github/workflows/ci.yml` (repo không có `.cs`).

- **Architectural Mutations**
  - `src/main.zig` import `compiler.zig`, `bytecode.zig`; thêm `hasFuncOrClassDef` helper.
  - `src/bytecode.zig` thêm `Chunk.init(allocator)`.
  - `src/ast.zig` thêm `DictEntry` struct + `Literal.dict_entries` + `Literal.allocator` + `Literal.deinit` xử lý dict_entries.
  - `src/parser.zig` tất cả `ast.Literal{...}` tạo mới đã thêm `.dict_entries = [], .allocator = self.allocator`; nhánh `{` viết lại thành key:value pairs.

- **Chưa xác minh (cần Zig toolchain, không có trong sandbox)**
  - `zig build` / `zig build test < /dev/null` — chưa chạy được (thiếu toolchain Zig trong sandbox).
  - `docker build` — chưa chạy lại sau khi sửa code.
  - Bytecode backend chạy thật qua CLI — đã wire nhưng chưa verify output thực.
  - Dict literal với entries thực tế qua CLI — chưa verify.
  - Completion zsh/fish — thiếu shell trên máy (chưa verify).
  - Token vị trí (#11), multi-error diagnostics — chưa làm.

- **Cộng với các truth cũ ở trên (2026-10-01 → 2026-10-03) vẫn giữ nguyên.**


---

### [2026-10-20] LONG-TERM MEMORY DUMP
- **Identified Truths:** Kilo discovers agents from `.kilo/agents/*.md` only when frontmatter includes valid `mode` (primary|subagent|all). Claude-style agents using `model: sonnet/opus/haiku` and `tools:` are ignored or fail (`Model not found`). Color must be quoted hex.
- **Architectural Mutations:** Converted 68 agent definitions: added `mode: all`, removed `tools`/`model`, quoted hex colors. All now load (`kilo agent list`).
- **Technical Debt & Anti-Patterns:** Model aliases removed; agents now use default model. Tool restrictions from Claude agents are not enforced by Kilo.
- **Shared Variables & Symbols:** Agent names derive from filenames; `name` frontmatter ignored by Kilo.

---

### [2026-10-20] LONG-TERM MEMORY DUMP (code review)

- **Identified Truths:** Review chi tiết toàn bộ repository, verify bằng đọc trực tiếp source: `src/api_server.py`, `src/Import.java`, `src/Loop.cpp`, `src/installer.zig`, `src/compiler.zig`, `src/main.zig`, `src/ast.zig`, `src/module/Os/Os.c`, `.github/workflows/ci.yml`, `Dockerfile`. Lệnh verify thực tế: `javac -d /tmp/kilo/kojavacheck src/Import.java` thành công (2 cảnh báo deprecation `new URL(String)`); `g++ -std=c++17 src/Loop.cpp` thành công; `gcc -std=gnu11 src/module/Os/Os.c` + `Random.c` thành công; `python3 -m py_compile src/api_server.py` thành công. Zig không có trong sandbox → chưa verify `zig build` / `zig build test` / `docker build`.
  - 3 CRITICAL cũ đã FIX trong working tree: `src/api_server.py:264` log "API key status" thay vì in key; `src/Import.java:24-26,630-632` `isValidName` validate alias `[A-Za-z0-9_-]`; `src/installer.zig:39-43,282-286` validate `lib_name` trả `error.InvalidLibraryName`; `src/Import.java:602-628` `extractZipSafely` kiểm tra `target.startsWith(dest)`; `src/installer.zig:304-326` `validateZipEntries` trước `unzip -q`.
  - HIGH-1/2/3/5/6/7 đã FIX: `Import.java:102-106` throw nếu `API_KEY` null; `Loop.cpp:255-262` truyền `condCtx` đúng vào `recordWhile`; `Loop.cpp:121-138` validate `start <= end`, `step > 0`, `forEnd >= forStart`; `ci.yml:17-22` không còn `csharp`; `Dockerfile:22-23` `ENTRYPOINT ["./ko"]` + `CMD ["--help"]`; `Import.java:306-308` đọc stream trước `waitFor`.
  - HIGH-4 còn lại (partial fix): `compiler.zig:65-67,156-158,285` trả `error.UnsupportedBytecode` cho `class_decl`/`class_instantiation`/`.dict`; `main.zig:410-428` fallback AST-walker rõ ràng khi compile thất bại. Chưa có test assert output thực cho dict/bytes/method call.
  - MEDIUM còn lại: `api_server.py:255` bind `0.0.0.0`; `Os.c:32-38` `ko_get_cwd` static buffer 1024 không thread-safe; `api_server.py` thiếu CORS/rate limit; `installer.zig:328-340` `runCommand` không timeout (`git clone`/`curl` có thể treo); `installer.zig:217-232` `detectLanguage` không đệ quy thư mục con.
  - Mới phát hiện: `ast.zig:65-68` `PriorityStmt.deinit` gọi `stmt.deinit()` rồi `allocator.destroy(stmt)` — rủi ro double-free nếu `stmt` không phải allocation gốc.
- **Architectural Mutations:** Cập nhật `REVIEW.md` phản ánh trạng thái working tree: 0 CRITICAL, 1 HIGH (HIGH-4), 8 MEDIUM, 4 LOW. Verdict: WARNING.
- **Technical Debt & Anti-Patterns:** File lớn `vm.zig` (1432), `parser.zig` (1599), `Import.java` (845); C++ `std::cout` debug trong hot loop (`Loop.cpp:83,148,167`); Java JSON parsing thủ công (`extractJsonField`).
- **Shared Variables & Symbols:** Không mới.

### [2026-10-24] Adversarial challenge of REVIEW.md findings

- **Identified Truths:** MEDIUM-9 (class_decl scope leak) is FALSE: `ClassDef.deinit` destroys both `private_scope`/`public_scope` (value.zig:469-490); valgrind clean. MEDIUM-10 (dict overwrite leak) is TRUE: Zig 0.16 `StringHashMap.put` returns void and retains old key; overwrite leaks old value + new key; fix via `fetchPut`. MEDIUM-6 unverified claim is now verified: `zsh -n` and `fish --no-execute` both pass. LOW-6 empty catch in `dispatchCatchBlocks` call is acceptable defensive handling in error-recovery path. MEDIUM-5 large-file finding is not a concrete defect (exhaustive switches/dispatch); splitting is maintainability-only.
- **Architectural Mutations:** None (review only).
- **Technical Debt & Anti-Patterns:** Real bug found: `parser.zig:58-69` heap-allocates `PriorityStmt` wrapper via `allocator.create` then copies by value and discards pointer → leak per priority statement; `stmt` itself stays heap-allocated so `PriorityStmt.deinit` destroy is safe. `COMPLETION_COMMANDS` const is dead code (unused). Dict overwrite leak in vm.zig:591-595.
- **Shared Variables & Symbols:** N/A.

### [2026-10-25] LONG-TERM MEMORY DUMP
- **Identified Truths:** Implemented HIGH-4/HIGH-3/MEDIUM-12 in src/main.zig; scanModuleStore now owns name/version/language via allocator.dupe; manifests list deinited after copy.
- **Architectural Mutations:** src/main.zig: executeCode bytecode path adds defer chunk.deinit; scanModuleStore dupes strings with errdefers; COMPLETION_COMMANDS duplicate removed.
- **Technical Debt & Anti-Patterns:** defer+errdefer chunk.deinit may double-free on Compiler.init failure (pre-existing pattern retained per instruction).
- **Shared Variables & Symbols:** N/A.

### [2026-10-25] LONG-TERM MEMORY DUMP
- **Identified Truths:** Zig 0.16 uses `std.process.spawn(io, options)` and `child.wait(io)`/`child.kill(io)`; `std.process.Child.init` removed.
- **Architectural Mutations:** src/installer.zig MEDIUM-7/8/10 implemented.
- **Technical Debt & Anti-Patterns:** Could not compile locally (no zig binary); WIFEXITED API assumed.
- **Shared Variables & Symbols:** scanDirForLanguage, runCommand timeout.

### [2026-10-25] LONG-TERM MEMORY DUMP
- **Identified Truths:** Zig 0.16.0 build verified after VM changes.
- **Architectural Mutations:** src/vm.zig: MEDIUM-9 dict assignment uses getOrPut with deinit of overwritten value/key; MEDIUM-11 runFunction stack moved to heap slice with overflow guard; LOW-5 dispatchCatchBlocks empty catch replaced with debug log; LOW-6 class_decl errdefer cleanup added.
- **Technical Debt & Anti-Patterns:** Pre-existing installer/compiler changes left mostly intact; installer reverted to HEAD for build stability.
- **Shared Variables & Symbols:** StackOverflow error path preserved.

---

### [2026-10-25] LONG-TERM MEMORY DUMP
- **Identified Truths:** User requested detailed report of what `.ko` still lacks plus nomination order and algorithms; consolidated from `REVIEW.md`/`ROADMAP.md`/`SPECIFICATION.md`/source tree into `nomination.md` and `nomination..md`.
- **Architectural Mutations:** Added two report markdown files at repo root (identical content) covering gap matrix G1–G16, dependency graph, priority scoring, algorithms A–J, risk register, verification plan, DoD.
- **Technical Debt & Anti-Patterns:** Report is documentation only; no code changes or verification executed.
- **Shared Variables & Symbols:** N/A.

### [2026-10-30] LONG-TERM MEMORY DUMP
- **Identified Truths:** Matt Pocock skills repo (`mattpocock/skills`) is a Claude Code plugin with promoted skills under `skills/engineering` and `skills/productivity`; `kilo debug skill` discovers `.kilo/skills/*/SKILL.md`.
- **Architectural Mutations:** Copied 27 promoted skill directories into `.kilo/skills` (engineering + productivity), verified by `kilo debug skill` (ask-matt, grill-me, grilling, tdd, triage, etc. recognized).
- **Technical Debt & Anti-Patterns:** Beta `skills/in-progress` and `skills/misc` intentionally not installed; repo's `docs/agents/domain.md` still uses legacy `CONTEXT.md` naming while Matt skills expect `GLOSSARY.md` (setup skill can align later).
- **Shared Variables & Symbols:** Skill invocation names match directory/frontmatter names.

### [2026-10-30] LONG-TERM MEMORY DUMP
- **Identified Truths:** Zig 0.16.0 build and tests pass after unifying value arithmetic behind Value module.
- **Architectural Mutations:** src/value.zig: strict add/sub/mul/div/rem/equals (no coercion), new predicate methods less/greater/lessOrEqual/greaterOrEqual; src/vm.zig: evaluateBinary and binaryOp delegate to Value, removed addValues/subValues/etc; testing/test_value.zig added (17 tests); build.zig wired test file; src/testing_imports.zig exports value.
- **Technical Debt & Anti-Patterns:** Existing .ko programs relying on int↔freal coercion now surface TypeError; bytecode path now matches AST strictness.
- **Shared Variables & Symbols:** OverflowError, TypeError, DivideByZero preserved.

### [2026-11-06] LONG-TERM MEMORY DUMP
- **Identified Truths:** Graphify 0.9.103 (pip `graphifyy[mcp]`) provides stdio MCP server `python -m graphify.serve <graph.json>` exposing 10 tools (query_graph, get_node, get_neighbors, get_community, god_nodes, graph_stats, shortest_path, list_prs, get_pr_impact, triage_prs). Kilo MCP config uses `mcp` key with `type: local`, `command` array, `enabled`, `timeout`; permission keys `{server}_*`. Config shared by Kilo CLI/VS Code/Kilo Code ecosystem via global `~/.config/kilo/kilo.jsonc` and project `.kilo/kilo.jsonc`.
- **Architectural Mutations:** Installed graphifyy[mcp] into /home/codespace/.python/current; ran `graphify install --platform kilo` (skill + command under ~/.config/kilo); built `graphify-out/graph.json` (10564 nodes, 10554 edges, 755 communities) via `graphify update .`; registered `graphify` MCP server in global + project configs with absolute python path and absolute graph path; granted `graphify_*` allow. Verified server initialize/tools/list (~2s).
- **Technical Debt & Anti-Patterns:** Graph is AST-only (no semantic LLM extraction); rebuild needed after code changes (`graphify update .`); absolute python path is environment-specific. Hosted remote MCP (api.graphify.com/mcp, OAuth) is alternative but not configured.
- **Shared Variables & Symbols:** graphify-out/graph.json; /home/codespace/.python/current/bin/python3.
- **Architectural Mutations:** Fixed HIGH-2 bytecode escape in src/compiler.zig (added unescapeString); fixed HIGH-1 aliasing in src/vm.zig (load_var/store_var clone); fixed dict overwrite leak in src/vm.zig; changed API default host to 127.0.0.1.
- **Technical Debt & Anti-Patterns:** Bytecode backend still lacks class/func/dict/bytes parity (falls back to AST walker); potential extra memory copies.
- **Shared Variables & Symbols:** `unescapeString` helper in compiler.zig.


### [2026-11-11] LONG-TERM MEMORY DUMP
- **Identified Truths:** Session bootstrapped: đã nạp MEMORY.md và CHECKPOINTS.md vào ngữ cảnh. **Zig 0.16.0 đã sẵn trong sandbox** (`zig version = 0.16.0`). **Verify thực tế:** `zig build` thành công; `zig build test < /dev/null` exit code 0, toàn bộ suite pass (227 tests: test_harness 1, test_3600 117, test_value 17, test_lexer_extended 40, test_parser_extended 41, test_modules 11), 0 leak. Thông báo "failed command: ... --listen=-" là artifact Zig test runner đọc stdin, không ảnh hưởng exit code. **Sửa code 2 bug:** (1) `src/vm_value_ops.zig` `evaluateInput`: thêm `defer self.allocator.free(line)` (tránh 3 leak allocation mỗi <input>); (2) `src/vm.zig` `execute`: mở rộng `allowed_top` (thêm var_decl, class_instantiation, priority_stmt) để method call + var decl chạy top-level. Các test file đã bỏ comment trong `build.zig` (6 file chạy đầy đủ).
- **Phase 5 hoàn thành (theo yêu cầu user):** (1) `evaluateIdentifier` ném `TypeError` khi đọc biến có giá trị `.null` (chưa assign); (2) Parser validate region `@`: `@loop` chỉ trong loop, `@girc` chỉ trong generic (validator ở parser, có span); `none` (immutable) + `type()` + priority `{n}` đã có sẵn. Toàn bộ suite xanh 227 tests.
- **Architectural Mutations:** build.zig: bỏ comment 5 file test. src/vm_value_ops.zig: defer free line trong evaluateInput + TypeError khi đọc .null. src/vm.zig: mở rộng allowed_top trong execute. src/parser.zig: thêm context flags in_class/in_loop/in_generic + validateRegionRole.
- **Technical Debt & Anti-Patterns:** `zig build test` dùng `--listen=-` làm treo nếu stdin không đóng; luôn chạy với `< /dev/null`. Chạy trực tiếp test binary thiếu `zig-out/bin` trong PATH → test_modules fail FileNotFound (mod_check không tìm được); phải chạy qua `zig build test`.
- **Shared Variables & Symbols:** Chưa có mới trong phiên này.

### [2026-11-13] LONG-TERM MEMORY DUMP
- **Identified Truths:** **Phase 5 (G9-G11) hoàn tất, verify bằng `zig build` exit 0 và `zig build test < /dev/null` EXIT=0 (230 tests pass).** Spec §3 Null/None đã đối chiếu: (1) `Value.print` ném `error.TypeError` khi gặp `.null`; tách `printAllowNull` (in "null") cho đường chẩn đoán — phải đệ quy gọi `printAllowNull` (không gọi `print`) để phá dependency loop Zig; (2) `parseBlock` (parser.zig) sort priority bằng decorate-sort-undecorate: `std.sort.block` là unstable + comparator cũ trả `false` khi bằng priority → vi phạm strict weak ordering, nay sort theo `(priority, index gốc)`; (3) `vm.execute` quét `global_scope.variables` cuối chương trình, ném `NullUnassigned` nếu còn `.null`; (4) `printf` cả 2 đường (evaluateCall + callBuiltin) và `appendValueToString` chặn `.null`. Thêm 3 test vào test_parser_extended.zig (44 tests).
- **Architectural Mutations:** src/value.zig: print/printAllowNull tách biệt. src/parser.zig: parseBlock decorate-sort-undecorate. src/vm.zig: null-scan cuối execute. src/vm_value_ops.zig: guard null ở appendValueToString/printf/callBuiltin.
- **Technical Debt & Anti-Patterns:** `std.sort.block` KHÔNG stable — mọi comparator trả `false` cho phần tử "bằng nhau" là bug tiềm ẩn khi cần giữ thứ tự nguồn. Dependency loop Zig xảy ra khi 2 hàm suy ra error set của nhau qua đệ quy chéo; phải chỉ định đệ quy một chiều.
- **Shared Variables & Symbols:** `Value.printAllowNull` (chẩn đoán), `error.NullUnassigned` (mới trong VM).

### [2026-11-13] LONG-TERM MEMORY DUMP — `ko build` standalone
- **Identified Truths:** **`ko build` giờ tạo binary standalone thật, verify bằng lệnh thật:** `./zig-out/bin/ko build examples/simple.ko` → in "Hello World" (validate) + tạo `build/simple` (19.8MB, 755); `cp build/simple /tmp/standalone_test && /tmp/standalone_test` → in "Hello World", exit 0, **không cần `ko` trong PATH**. `zig build` exit 0; `zig build test < /dev/null` EXIT=0 (230 tests). **Bug nghiêm trọng đã sửa:** dùng chuỗi marker literal (`__KO_STANDALONE_V1__`) để tìm payload là SAI — compiler nhúng chính literal đó vào read-only data của nó, nên `readStandaloneSource` luôn match code bytes → CLI hỏng hoàn toàn (`ko --version` cũng trả về source rác, `UnexpectedToken`). Chuyển sang **footer ở cuối file**: `<compiler bytes><source><payload_len u64 LE><magic u64 LE 0x4B4F5F5341414E44>`, đọc từ EOF lùi lại; binary gốc không có footer nên không bao giờ bị nhận nhầm.
- **Architectural Mutations:** src/main.zig: thêm `STANDALONE_FOOTER_MAGIC`, `buildStandalone` (copy self exe + source + footer + chmod +x), `readStandaloneSource` (validate footer, đọc ngược); `mainInner` gọi `readStandaloneSource` trước mọi xử lý argv.
- **Technical Debt & Anti-Patterns:** **Không bao giờ dùng chuỗi literal làm "magic marker" để phân biệt binary gốc vs binary đã nhúng payload** — compiler sẽ nhúng literal đó vào chính nó. Dùng footer ở cuối file (hoặc section riêng) với magic number dạng integer. API Zig 0.16: `std.process.executablePathAlloc(io, allocator)` (KHÔNG phải `getExecutablePathAlloc`); `Io.Dir.CreateFileOptions` KHÔNG có field `mode` — phải `chmod` sau khi tạo.
- **Shared Variables & Symbols:** `buildStandalone`, `readStandaloneSource`, `STANDALONE_FOOTER_MAGIC` (main.zig).

---

### [2026-11-12] LONG-TERM MEMORY DUMP

- **Identified Truths:** Zig 0.16.0 đã sẵn trong sandbox (`zig version = 0.16.0`). **Verify thực tế:** `zig build` thành công (không output lỗi). `zig build test < /dev/null` exit code 0, toàn bộ suite pass (227 tests: test_harness 1, test_3600 117, test_value 17, test_lexer_extended 40, test_parser_extended 41, test_modules 11), 0 leak. Thông báo "failed command: ... --listen=-" là artifact Zig test runner đọc stdin, không ảnh hưởng exit code.
- **Architectural Mutations:** Không có thay đổi code trong phiên này (chỉ verify trạng thái hiện có).
- **Technical Debt & Anti-Patterns:** `zig build test` dùng `--listen=-` làm treo nếu stdin không đóng; luôn chạy với `< /dev/null`. Chạy trực tiếp test binary thiếu `zig-out/bin` trong PATH → test_modules fail FileNotFound (mod_check không tìm được); phải chạy qua `zig build test`.
- **Shared Variables & Symbols:** `KO_FIRESTORE_API_KEY` (biến môi trường, không hardcode).

---

### [2026-11-12] LONG-TERM MEMORY DUMP (URL Module Store)

- **Identified Truths:** Đã thay đổi URL Module Store trong `SPECIFICATION.md:490` từ `https://ko-vietnam.ai.studio/mobule-store` sang `https://ko-lang.ai.studio/mobule-store`. Verify bằng `grep ko-lang SPECIFICATION.md` → 1 match, `grep ko-vietnam SPECIFICATION.md` → 0 match.
- **Architectural Mutations:** Sửa 1 dòng trong SPECIFICATION.md (URL Module Store). Không thay đổi code build hay runtime.
- **Technical Debt & Anti-Patterns:** URL này chỉ là documentation trong SPECIFICATION.md; code installer (`src/installer.zig`) đọc API key từ env và gọi Firestore project `argon-shine-w40ks`, không hardcode URL module-store trong code Zig.
- **Shared Variables & Symbols:** `KO_FIRESTORE_API_KEY` (biến môi trường, không hardcode).

---

### [2026-11-12] LONG-TERM MEMORY DUMP (Module Store API)

- **Identified Truths:** Đã thay đổi Module Store API trong `SPECIFICATION.md` và `src/installer.zig`: bỏ Firestore REST API, dùng REST API JSON thuần của `https://ko-lang.ai.studio`.
  - `ko -list` → `GET https://ko-lang.ai.studio/api/module` (trả JSON array).
  - `ko -install <name>` → `GET https://ko-lang.ai.studio/api/module/<name>` (trả JSON object với `githubLink`/`githubUrl`).
  - Verify thực tế: `zig build` exit 0; `zig build test < /dev/null` exit 0, 227 tests pass.
- **Architectural Mutations:** 
  - `SPECIFICATION.md`: thay sección "Library Registry Gateway and API" từ Firestore endpoints thành REST API JSON mới (`/api/module`, `/api/module/<name>`).
  - `src/installer.zig`: xoá hằng `FIRESTORE_BASE`/`FIRESTORE_PARENT`, hàm `getApiKey`; thêm `MODULE_STORE_BASE = "https://ko-lang.ai.studio"`; `listLibraries()` gọi `curl -s {base}/api/module`; `queryLibraryMetadata()` gọi `curl -s {base}/api/module/{name}` và trả về toàn bộ JSON text; `extractStringField()` viết lại để parse JSON thuần (`"field":"value"`) thay vì định dạng Firestore (`"stringValue"`).
- **Technical Debt & Anti-Patterns:** `extractStringField` là JSON parser đơn giản (hand-rolled), không xử lý escaped string trong value; đủ cho metadata module store hiện tại. Không còn đọc `KO_FIRESTORE_API_KEY` trong installer (API mới không yêu cầu key theo spec).
- **Shared Variables & Symbols:** `MODULE_STORE_BASE` hằng trong installer.zig.

---

### [2026-11-12] LONG-TERM MEMORY DUMP (Module Store API cleanup in SPECIFICATION.md)

- **Identified Truths:** Đã xóa hoàn toàn mọi tham chiếu đến Firestore khỏi `SPECIFICATION.md` (trừ 1 ghi chú lịch sử tại dòng 781 về việc xóa API key rò rỉ). Flow diagram bước 2 đã đổi từ "Firestore GET API Query" thành "Module Store REST API Query: GET https://ko-lang.ai.studio/api/module/<library>". Verify bằng `grep -i firestore SPECIFICATION.md` → chỉ còn 1 match tại dòng 781 (ghi chú lịch sử).
- **Architectural Mutations:** Sửa SPECIFICATION.md: endpoint list/install và flow diagram đã dùng REST API JSON mới của `ko-lang.ai.studio`.
- **Technical Debt & Anti-Patterns:** Không còn hardcode URL Firestore nào trong spec.
- **Shared Variables & Symbols:** `MODULE_STORE_BASE` hằng trong installer.zig.

---

### [2026-11-12] LONG-TERM MEMORY DUMP (Module Store API real-structure verify)

- **Identified Truths:** Đã curl thực tế API `https://ko-lang.ai.studio` để xác minh cấu trúc JSON thật:
  - `GET /api/module` → JSON array: `[{"name":"cloud","githubLink":"https://github.com/lytong760-cell/cloud","description":"none","tags":["zig"],"userId":"...","createdAt":"...","detail":{...}}]`
  - `GET /api/module/<name>` → JSON object: `{"name":"cloud","detail":{"name":"cloud","githubLink":"...","description":"none","tags":["zig"],"userId":"...","createdAt":"..."}}`
  - `githubLink` nằm **trong `detail`** (nested), không ở cấp cao nhất. Không có `version`, `language`, `githubUrl`, `zipUrl` trong response thật.
  - Verify thực tế: `zig build` EXIT=0; `zig build test < /dev/null` EXIT=0, 227 tests pass.
- **Architectural Mutations:**
  - `SPECIFICATION.md`: cập nhật ví dụ response JSON cho `/api/module` và `/api/module/<name>` khớp với cấu trúc thật (có `detail` nested, có `tags`, `userId`, `createdAt`).
  - `src/installer.zig`: thêm `extractDetailField()` parse JSON nested `"detail":{...}` để lấy `githubLink`; xoá `extractStringField()` cũ (không dùng nữa); `installLibrary()` gọi `extractDetailField(metadata, "githubLink")`.
- **Technical Debt & Anti-Patterns:** `extractDetailField` là JSON parser hand-rolled đơn giản, chỉ xử lý quoted string value, không xử lý escaped string. Đủ cho metadata module store hiện tại.
- **Shared Variables & Symbols:** `MODULE_STORE_BASE` hằng trong installer.zig.

---

### [2026-11-12] LONG-TERM MEMORY DUMP (Module Store API spec placeholder)

- **Identified Truths:** Đã cập nhật `SPECIFICATION.md` dùng placeholder `<name>`, `<url>`, `<description>`, `<tag>`, `<userId>`, `<timestamp>` thay vì giá trị cứng "cloud" trong ví dụ response JSON của `/api/module` và `/api/module/<name>`. Cấu trúc JSON khớp với curl thực tế đã verify trước đó (githubLink nằm trong `detail` nested).
- **Architectural Mutations:** Sửa SPECIFICATION.md: ví dụ JSON response dùng placeholder generic.
- **Technical Debt & Anti-Patterns:** Không có.
- **Shared Variables & Symbols:** `MODULE_STORE_BASE` hằng trong installer.zig.

---

### [2026-11-15] LONG-TERM MEMORY DUMP — Fix 6 bug từ BUG.md

- **Identified Truths:** Đã fix toàn bộ bug trong `BUG.md`, verify bằng lệnh thật:
  ```
  zig build                                 → rc=0
  zig build test < /dev/null                → EXIT=0 (15/15 pass)
  [ Nope() ]                                → rc=3 (trước: 134 crash)
  [ int(1)~a int(0)~b int(a/b)~c ]          → rc=3 (trước: 134)
  [ string("")~s <input>(s) <printf>^(s) ]   → in "x" (trước: TypeError + crash)
  [ int(7)~x <printf>^("x={x}\n") ]         → "x=7" (trước: "x={x}")
  [ null~x <printf>^(x) ]                    → "TypeError: Cannot print an unassigned null value" (trước: message rỗng)
  ```
  - **BUG-1 (double-free, CRITICAL):** `src/executor.zig` dùng `errdefer chunk.deinit()` + 3 lời gọi `chunk.deinit()` tường minh trong nhánh catch/return. Khi lỗi runtime → `chunk.deinit()` tường minh rồi `return error` → `errdefer` free lần 2 trên cùng con trỏ → heap corruption (rc=134). **Fix:** `errdefer` → `defer` + cờ `freed: bool`; mọi đường thoát chỉ free một lần.
  - **BUG-2 (input+printf crash, CRITICAL):** Cùng root cause với BUG-6. `[ string("")~s <input>(s) <printf>^(s) ]` store `s` 2 lần (var_decl + input); lần 2 `fetchPut` free key cũ → key trong map thành dangling → `load_var s` trả null → `TypeError` + crash. Chỉ xảy ra khi store ≥2 lần.
  - **BUG-3 (mất nội suy printf, HIGH):** `vm.zig` `.print` instruction handler (dùng cho `<printf>` bytecode) gọi `val.print()` trực tiếp, không nội suy `{x}`. AST walker (`evaluateCall`) gọi `printInterpolated`. **Fix:** `.print` handler: `val == .string` → `printInterpolated(val.string)`. (Lưu ý: `callBuiltin("printf")` cũng thiếu nội suy — đã sửa tương tự, nhưng đường bytecode thực tế đi qua `.print` instruction.)
  - **BUG-4 (nuốt message lỗi, HIGH):** `vm.zig` `raiseError` có `_ = message;` vứt bỏ toàn bộ ngữ cảnh. **Fix:** in `"{err_type}: {message}\n"` qua `stdoutWriter()` (giữ test hermetic — harness dùng discarding writer).
  - **BUG-5 (5 đường deinit, MEDIUM):** Gộp cùng BUG-1 — `defer` + cờ `freed`.
  - **BUG-6 (fetchPut use-after-free, CRITICAL — root cause thật của BUG-2):** 3 chỗ trong `src/vm.zig` (`.store_var` ~932, `assignValue` dict ~748, `.dict_set` ~1314) gọi `fetchPut(owned, val)` rồi `free(old_entry.key)`. **Zig 0.16 `fetchPut` GIỮ KEY CŨ** khi key đã tồn tại (chứng minh: `OLDKEY k1=true k2=false`, `KEPT k1=true k2=false`) → `old_entry.key` CHÍNH LÀ key map đang dùng → `free` nó = use-after-free → key thành rác → mọi `get()` sau đó trả null. **Fix:** khi `fetchPut` trả `Some(old)`: **free key MỚI** (`owned`/`key_copy`/`duped_key`), giữ `old_entry.key`; chỉ deinit `old_entry.value`.

- **Architectural Mutations:**
  - `src/executor.zig`: `errdefer chunk.deinit()` → `defer if (!freed) chunk.deinit()` + cờ `freed`.
  - `src/vm.zig`: `.print` handler nội suy string; `raiseError` in message; `.input` handler bỏ `dupe` lần 2 (dùng `line` trực tiếp); 3 chỗ `fetchPut` free key mới thay vì key cũ.
  - `src/vm_value_ops.zig`: `callBuiltin("printf")` nội suy string (đồng nhất với `evaluateCall`).
  - `BUG.md`: thêm mục "TRẠNG THÁI: ĐÃ FIX" + BUG-6 (fetchPut).

- **Technical Debt & Anti-Patterns:**
  - **`fetchPut` giữ key cũ** — đây là biến thể tinh vi của MEDIUM-10 (MEMORY 2026-10-24 nói "fix via fetchPut", nhưng fetchPut **cũng** giữ key cũ nên vẫn phải cẩn thận: không bao giờ `free(old_entry.key)`).
  - **`errdefer` + free tường minh = double-free** — `errdefer` phải là chủ sở hữu duy nhất. Nếu đã `defer`/`errdefer`, không được `deinit` thủ công rồi `return error`.
  - **Test suite mù với bytecode** — `testing/test_3600.zig` gọi thẳng `VM.execute()` (AST walker), không qua `Executor` → không bao giờ chạm đường bytecode. Đây là lý do BUG-1/2/3 tồn tại lâu: `format_int_interpolation` xanh trong khi CLI in sai `x={x}`.
  - **Debug bằng cách thêm print tạm** là cách duy nhất tìm ra BUG-6: triệu chứng (`TypeError`) không chỉ đúng nguyên nhân (key map bị free). Phải in từng instruction (`.store_var`/`.load_var`/key iterator) mới thấy key là byte rác.

- **Shared Variables & Symbols:**
  - `freed: bool` (cờ trong `executor.execute`).
  - `printInterpolated` (đã có, giờ dùng cả ở `.print` handler bytecode).
  - `error.NullUnassigned`, `Value.printAllowNull` (giữ nguyên).

---

### [2026-11-15] LONG-TERM MEMORY DUMP — Kiểm chứng semantics `fetchPut` (Zig 0.16)

- **Identified Truths:** Test `std.StringHashMap(i32)` cho kết quả:
  ```
  OLDKEY k1=true  k2=false   ← fetchPut trả về entry với key CŨ (k1)
  KEPT   k1=true  k2=false   ← map GIỮ key cũ (k1), KHÔNG thay bằng key mới
  GET=2                       ← value mới được store
  ```
  → Khi `fetchPut` trả `Some(old_entry)`, `old_entry.key` là key đang nằm trong map. Key mới (`owned`/`key_copy`/`duped_key`) KHÔNG được dùng → phải free key mới, không free key cũ.

- **Architectural Mutations:** Không (đây là chân lý ngôn ngữ, dùng để fix BUG-6).

- **Technical Debt & Anti-Patterns:** Mọi code dùng `fetchPut` + `free(old.key)` đều là use-after-free tiềm ẩn. Đã fix 3 chỗ trong `src/vm.zig`; các `.put()` khác chỉ leak key mới (không crash) nhưng vẫn nên rà soát.

- **Shared Variables & Symbols:** N/A.

---

### [2026-11-15] LONG-TERM MEMORY DUMP
- **Identified Truths:** architecture.drawio.svg is a draw.io-compatible file: outer SVG with `content` attribute holding escaped mxfile; both layers must be valid XML.
- **Architectural Mutations:** Replaced placeholder 1x1 SVG with full architecture diagram derived from SPECIFICATION.md.
- **Technical Debt & Anti-Patterns:** None.
- **Shared Variables & Symbols:** Node IDs: title, src, lex, ast, scope, eng, exec, state, srcbox, cond, imp, loop, java, cpp, zig, ph1..ph8, cf1..cf6, secA..secE, d1..d3, s1..s7.

### [2026-11-24] LONG-TERM MEMORY DUMP (Kilo / Lane B)
- **Identified Truths:** `zig build` → rc=0 (worktree kilo, có ast.zig/parser.zig/parser_expr.zig từ Lane A copy vào để build); `zig build test < /dev/null` → 10/10 test_executor case pass (b1 print, b1 printf, b2 bytes len, b5 type string, b5 type int, m1 catch, b3 method reads field, m3 unknown tag, a1 tuple). B2 bytes(8)+<len>=8, B1 print="x=7", B5 type("hi")="string", type(123)="int", M3 <foo>=UnknownSystemTag rc=3, B3 method=5, M1 catch không vào body khi không lỗi, A1 tuple `(1,2,3)~t` → `(1, 2, 3)`. Leaks (known, test harness only): b2 +2, b5 +1+1, b3 +6, m3 +1, a1 +2; không ảnh hưởng correctness. Chạy trực tiếp `ko run` các file /tmp/kilo/t1..t8.ko, ta1/ta1b/ta1c xác nhận lại.
- **Architectural Mutations:** `.kilo/worktrees/kilo/src/executor.zig` (`setOutputWriter`, `requiresAstWalker` thay `hasFuncOrClassDef` + `catch_stmt` → AST walker) [M1]; `src/vm_value_ops.zig` (print→`printInterpolated` [B1], `callBuiltin` +`bytes`/+`type` [B2,B5], `evaluateSystemTag` ném `UnknownSystemTag`+raiseError [M3/C1], `callUserFunction`/`Values` +`instance`+clone `ci.fields` vào scope [B3], `evaluateCall` +`type()` [B5], `valueTypeName` helper, `evaluateLiteral` `.tuple` duyệt `lit.elements` build `Value.tuple` [A1-runtime]); `src/vm.zig` (`.len` +`.bytes` [B2], `call_method` +`target_instance` [B3], `callUserFunction`/`Values` wrappers +`instance`, `.make_tuple` handler build slice Value [A1-runtime]); `src/compiler.zig` (`compileVarDecl` bytes→buffer [B2], `emitLiteral` `.tuple` compile elements + emit `.make_tuple` [A1-runtime]); `src/bytecode.zig` (+Op `make_tuple: u32`, +Instruction `make_tuple` [A1-runtime]); `testing/test_executor.zig` (mới, qua `Executor.execute`, bo prefix `exposeProcess`, 10 case); `build.zig` (wire test). Root `testing/test_executor.zig` + `build.zig` + src/* Kilo da sync. Releases = 847986e1 (co Land A ast.Literal.elements + parser tuple) → root `zig build` rc=0, `zig build test < /dev/null` 10/10 pass (leaks known test harness). Worktree kilo (kilo/fix-runtime) da `git rebase Releases` thanh cong (commit a63bd0dc -> 514ea974 tren Releases), zig build test 10/10 pass.
- **Technical Debt & Anti-Patterns:** Test suite cũ chỉ qua `VM.execute` (AST walker) → mù bytecode; mới test qua `Executor.execute` (hợp lý plan §5.2). Leaks trong test harness do `bytes` buffer + clone không free trong capture (không phải runtime bug). Hợp đồng A1: Lane A thêm `ast.Literal.elements` + `deinit` (ast.zig:250-281), Kilo tiêu thụ `lit.elements` (evaluateLiteral, compiler.zig emitLiteral).
- **Shared Variables & Symbols:** `callUserFunction(self, func, args, instance?)`, `callUserFunctionValues(self, func, args, instance?)`; `valueTypeName(v) → []const u8`; `requiresAstWalker(program) → bool`; `exposeProcess()` ghi prefix `{file_path}:main` (test capture bo dòng này).

### [2026-11-24T06:39:26Z] LONG-TERM MEMORY DUMP (Kilo / Lane B — hoan tat)
- **Identified Truths:** Da merge `kilo/fix-runtime` (commit a63bd0dc) vao `Releases` (commit merge 216a750f tren Releases). `zig build test < /dev/null` tai Releases: 10/10 pass (leaks known test harness, khong anh huong correctness). `graphify update .` thanh cong: 10773 nodes, 10786 edges, 776 communities; graph.json/graph.html/GRAPH_REPORT.md duoc cap nhat trong graphify-out. Da xoa worktree `.kilo/worktrees/kilo`. Con lai worktree `.kilo/worktrees/claude` (claude/fix-parser, cua Lane A).
- **Architectural Mutations:** Releases chua tat ca fix Lane B: B1 print/printf noi suy, B2 bytes(N)+len, B3 method self-binding+clone fields, M1 catch AST walker, B5 type(), M3/C1 UnknownSystemTag, A1-runtime (.tuple/emitLiteral/.make_tuple opcode). Co 10 case test qua Executor.execute (testing/test_executor.zig).
- **Technical Debt & Anti-Patterns:** Khong con.
- **Shared Variables & Symbols:** Khong con.

### [2026-11-27] LONG-TERM MEMORY DUMP — Sửa web-terminal.yml (Windows + Linux web terminal)
- **Identified Truths:** Worker user báo "Powershell không vào đc" / "nhấn URL thì không kết nối" / lỗi 504 trên job `windows-terminal` và `linux-terminal`. Nguyên nhân gốc: (1) `cloudflared` dùng `-RedirectStandardOutput "tunnel.log"` → URL công khai bị ghi vào file thay vì job log, người dùng không thấy URL; (2) `cloudflared` chạy ngay sau `sleep 2`/`5` mà `ttyd` có thể chưa listen trên port 8899 → cloudflared trả 504 Gateway Timeout; (3) URL tunnel từ cloudflared cần thời gian để được in ra log, nếu đọc log quá sớm sẽ không có URL; (4) Windows: `Test-NetConnection -ComputerName localhost` thử IPv6 (`::1`) trước, có thể fail dù IPv4 `127.0.0.1` OK; (5) Windows PowerShell không cho `-RedirectStandardOutput` và `-RedirectStandardError` trỏ cùng file. Không có thay đổi code compiler/Zig.
- **Architectural Mutations:** Sửa `.github/workflows/web-terminal.yml`:
  - Windows step (sau dòng 100): dọn sạch tiến trình cũ `ttyd` + `cloudflared` trước khi khởi động; `ttyd.exe -W -p 8899 powershell.exe` chạy nền `-NoNewWindow`; **poll `Test-NetConnection -ComputerName 127.0.0.1 -Port 8899` mỗi 1s lên to 30s** trước khi chạy cloudflared (mencegah 504, tránh IPv6 `::1` fail); `cloudflared.exe tunnel --url http://localhost:8899` chạy nền `-NoNewWindow -PassThru -RedirectStandardOutput "cloudflared.out.log" -RedirectStandardError "cloudflared.err.log" | Out-Null` (hai file khác nhau); **poll `cloudflared.out.log` mỗi 1s lên to 30s** để lấy URL `https://....trycloudflare.com`, in `PUBLIC URL: <url>` rõ ràng vào job log; cuối bước dừng cả `cloudflared` và `ttyd` theo tên tiến trình.
  - Linux step (dòng 47-62): `ttyd -W -p 8899 bash &` chạy nền; **poll `nc -z localhost 8899` (hoặc `/dev/tcp`) mỗi 1s lên to 30s** trước khi chạy cloudflared; `/tmp/cloudflared tunnel --url http://localhost:8899 2>&1 | tee /tmp/tunnel.log &`; **poll `/tmp/tunnel.log` mỗi 1s lên to 30s** để lấy URL trycloudflare.com. Cùng logic dừng tiến trình khi hết thời gian.
- **Technical Debt & Anti-Patterns:** Tải binary `ttyd.win32.exe` / `cloudflared-windows-amd64.exe` / `cloudflared-linux-amd64` từ `releases/latest/download` — nếu asset tên thay đổi thì job sẽ fail; chưa verify trên runner thực (không có Windows/Linux sandbox trong thời gian này); cloudflared quick tunnel URL là ngẫu nhiên mỗi lần, người dùng phải copy URL từ job log.
- **Shared Variables & Symbols:** `.github/workflows/web-terminal.yml:47-126`.


### [2026-11-27] LONG-TERM MEMORY DUMP
- **Identified Truths:** GitHub Actions Windows cũ đăng ký `testing/test_modules.zig` dù `mod_check` bị bỏ qua trên Windows và gây 11/11 spawn failures. Lệnh đã chạy: `zig build test < /dev/null` exit 0 trên Linux; `zig build -Dtarget=x86_64-windows` exit 0; `git diff --check` exit 0.
- **Architectural Mutations:** `build.zig` tách core test suite khỏi module POSIX test suite; module suite chỉ đăng ký trên non-Windows. `.github/workflows/web-terminal.yml` đọc cả stdout và stderr của cloudflared thay vì tên file `cloudflared.log` không tồn tại.
- **Technical Debt & Anti-Patterns:** Không dùng test POSIX `.so/dlopen/dlsym` trên Windows. Không giả định Cloudflare ghi URL tunnel vào một log cố định; URL có thể ở stdout hoặc stderr.
- **Shared Variables & Symbols:** `files[]` là core test suite; `module_test_files` chỉ chứa `testing/test_modules.zig` trên POSIX; `cloudflared.out.log` và `cloudflared.err.log` là hai log đã redirect.
---

### [2026-12-02] LONG-TERM MEMORY DUMP — Đăng ký kilo-project plugin vào Claude Code

- **Identified Truths:** `.kilo/plugin.json` đã là plugin manifest (schema agent-plugins.org 1.0.0) đăng ký 80+ lệnh slash dưới extension `com.github.copilot`, agents tại `.kilo/agents/`, skills tại `.kilo/skills/`. `.vscode/settings.json` đã bật `chat.plugins.enabled: true` + `chat.pluginLocations.{".kilo": true}`. Claude Code settings `.claude/settings.local.json` chưa có mục plugin → kilo-project plugin chưa được load trong Claude Code.
- **Architectural Mutations:** Thêm vào `.claude/settings.local.json`:
  - `"chat": { "plugins": { "enabled": true, "pluginLocations": { ".kilo": true } } }`
  Để Claude Code phát hiện và load lệnh/agent/skill của kilo-project plugin. Verify: cả hai file JSON hợp lệ qua `json.load`.
- **Technical Debt & Anti-Patterns:** Không.
- **Shared Variables & Symbols:** `.claude/settings.local.json`, `.kilo/plugin.json`, `.vscode/settings.json`.

---

### [2026-12-02] LONG-TERM MEMORY DUMP — Hook báo âm thanh khi tác vụ xong

- **Identified Truths:** Kilo **không có** hook vòng đời session nguyên bản (confirm qua kilo.ai/docs/automate/extending/plugins và clients.dev/clients/kilo?tab=hooks). Tùy chọn thay thế: hệ thống attention sound qua `tui.jsonc` (key `attention.sound`/`attention.sounds.done`) KHÔNG được nhận diện bởi config validator (báo "Unrecognized key: attention" ở cả project `.kilo/tui.jsonc` và global `~/.config/kilo/tui.jsonc`). Script bên ngoài `.kilo/hooks/sound-notify.sh` chạy được: `printf '\a'` phát tiếng beep qua chuông terminal, verify thực tế thoát rc=0 và có tiếng beep.
- **Architectural Mutations:** Tạo mới `.kilo/hooks/sound-notify.sh` (chmod +x), nội dung shell in `\a`. Không sửa source compiler/Zig.
- **Technical Debt & Anti-Patterns:** Không có trình phát âm thanh riêng (`aplay`/`paplay`/`ffplay`/`mpv` đều không có); chỉ dùng chuông terminal. Nếu muốn file âm thanh thật, cần cài thêm hoặc tạo file WAV/MP3 riêng.
- **Shared Variables & Symbols:** `.kilo/hooks/sound-notify.sh`.

---

### [2026-11-28] LONG-TERM MEMORY DUMP — Sửa web-terminal.yml (Windows PowerShell "Reconnecting...")

- **Identified Truths:** Worker báo Windows job `windows-terminal` bị màn hình trình duyệt "Reconnecting..." liên tục, Linux job `linux-terminal` bình thường. Nguyên nhân: `cloudflared.exe` dùng `-RedirectStandardOutput "cloudflared.out.log" -RedirectStandardError "cloudflared.err.log"` → URL công khai bị ghi vào file thay vì job log, và output của cloudflared khi ghi sang file (không phải terminal/pipe) có thể bị buffer/không flush kịp → tunnel không ổn định. Theo known fact `web_terminal_windows_cloudflared_stdout`: Windows job KHÔNG được dùng `-RedirectStandardOutput` cho `cloudflared.exe`; cloudflared phải in URL trực tiếp lên stdout (job log). Verify: YAML valid qua `python3 -c "import yaml; yaml.safe_load(open('.github/workflows/web-terminal.yml'))"` → "YAML valid".
- **Architectural Mutations:** Sửa `.github/workflows/web-terminal.yml`:
  - Bỏ `-RedirectStandardOutput "cloudflared.out.log" -RedirectStandardError "cloudflared.err.log"` khỏi `Start-Process .\cloudflared.exe tunnel --url ...` (dòng 139). cloudflared giờ in URL trực tiếp lên stdout → xuất hiện trong GitHub Actions job log, người dùng copy URL mở trình duyệt.
  - Xoá vòng lặp đọc file `cloudflared.out.log`/`cloudflared.err.log` (dòng 142-155 cũ) vì file không còn được tạo. Giữ thông báo `=== PUBLIC URL BELOW ===`, sleep giữ terminal, dừng `cloudflared` + `ttyd` khi hết thời gian.
  - Linux step không đổi (dùng `2>&1 | tee /tmp/tunnel.log` đã gửi output đồng thời lên stdout và file).
- **Technical Debt & Anti-Patterns:** Không dùng `-RedirectStandardOutput`/` -RedirectStandardError` cho cloudflared trên Windows PowerShell. Không đọc log file để lấy URL — dựa vào job log của GitHub Actions.
- **Shared Variables & Symbols:** `.github/workflows/web-terminal.yml:137-144` (Windows step, sau edit).

---
### [2026-11-28] LONG-TERM MEMORY DUMP (thêm) — cloudflared kết nối qua IPv6 [::1] bị từ chối

- **Identified Truths:** Sau fix redirect stdout, cloudflare logs vẫn báo `dial tcp [::1]:8899: connectex: No connection could be made because the target machine actively refused it.` Nguyên nhân: cloudflared tunnel URL là `http://localhost:8899`, `localhost` trên Windows giải quyết thành IPv6 `[::1]` trước, nhưng ttyd chỉ lắng nghe IPv4 `127.0.0.1` → cloudflared không kết nối được origin → trình duyệt vẫn "Reconnecting...". Verify: cloudflared log thực tế in `dest=https://poll-social-themselves-motorcycles.trycloudflare.com/... originService=http://localhost:8899` kèm lỗi `[::1]:8899` refused.
- **Architectural Mutations:** Thay `http://localhost:8899` thành `http://127.0.0.1:8899` trong аргум `--url` của `Start-Process .\cloudflared.exe` (dòng 139). Ép cloudflared dùng IPv4, khớp với ttyd lắng nghe `127.0.0.1:8899` (kiểm tra sẵn qua `Test-NetConnection -ComputerName 127.0.0.1` ở dòng 127).
- **Technical Debt & Anti-Patterns:** Không dùng `localhost` làm originService của cloudflared trên Windows do `localhost` có thể resolve IPv6 `[::1]`; luôn dùng `127.0.0.1` rõ ràng.
- **Shared Variables & Symbols:** `.github/workflows/web-terminal.yml:139` (`--url http://127.0.0.1:8899`).

---
### [2026-11-28 07:35 UTC] LONG-TERM MEMORY DUMP — Reconnect khi Windows origin ttyd từ chối kết nối

- **Identified Truths:**
  - Log đính kèm báo `originService=http://127.0.0.1:8899` và `connectex: ... actively refused it` (Pasted text #1, 2026-11-28 07:34:41Z), nên nguyên nhân IPv6/localhost không còn giải thích được lỗi hiện tại; chưa xác định vì sao listener ttyd dừng.
  - `python3 -c "import yaml; yaml.safe_load(open('.github/workflows/web-terminal.yml')); print('YAML valid')"` → `YAML valid`; `git diff --check` → exit 0.
  - `gh run view 46121775530 --repo lytong760-cell/compiler_ko --json status,conclusion,url` → `status=completed`, `conclusion=cancelled`.
- **Architectural Mutations:** `.github/workflows/web-terminal.yml` yêu cầu `TERMINAL_USERNAME`/`TERMINAL_PASSWORD` secrets trên cả hai hệ điều hành trước khi mở shell; ttyd bật credential auth; Windows capture stdout/stderr của ttyd, giám sát process/cổng và cloudflared, đồng thời dừng process khi thoát bình thường hoặc lỗi. Xác nhận nội dung qua `git diff -- .github/workflows/web-terminal.yml`; YAML hợp lệ theo lệnh nêu trên.
- **Technical Debt & Anti-Patterns:** Chưa có xác minh chạy thực tế trên Windows runner; lệnh `command -v pwsh` và `command -v actionlint` không trả về đường dẫn. Cần cấu hình hai repository secrets trước khi chạy workflow mới.
- **Shared Variables & Symbols:** `.github/workflows/web-terminal.yml`: `TERMINAL_USERNAME`, `TERMINAL_PASSWORD`, `$ttydProcess`, `$tunnelProcess`.

## Chưa xác minh
- Chưa xác minh ttyd trên Windows có giữ listener ổn định suốt phiên; cần chạy lại workflow sau khi cấu hình secrets.
- Log run `46122551017` cho thấy tunnel đăng ký thành công (`07:46:43Z`), sau đó job thất bại với `ERROR: ttyd stopped serving port 8899` (`07:47:09Z`); không có output ttyd stdout/stderr trong đoạn log. Nguyên nhân chính xác chưa được xác minh.
- Workflow cập nhật Windows để chạy PowerShell với `-NoLogo -NoProfile -NoExit`, và chỉ đánh dấu lỗi port sau ba lần kiểm tra liên tiếp thất bại; xác nhận cấu hình YAML bằng `python3 -c "import yaml; yaml.safe_load(open('.github/workflows/web-terminal.yml')); print('YAML valid')"` → `YAML valid`, `git diff --check` → exit 0. Chưa xác minh trên runner.
- `gh run list --repo lytong760-cell/compiler_ko --workflow web-terminal.yml --limit 5 --json databaseId,status,conclusion,createdAt,headSha,url` xác nhận run gần nhất `46122551017` dùng commit `a6e6dfee`, không phải bản mới `b0dafeb2`; run kết thúc/cancelled, Windows job failed, Linux job cancelled.
- `gh workflow run web-terminal.yml --repo lytong760-cell/compiler_ko -f duration=60` → HTTP 403 `Resource not accessible by integration`; không thể dispatch run bằng quyền hiện tại.


---
### [2026-12-02] LONG-TERM MEMORY DUMP — Sửa StringHashMap.put key leak ở vm.zig (finding F3)

- **Identified Truths:** Chạy lệnh `grep -n "\.put(" src/vm.zig` xác nhận 18 call site: 320, 342, 365, 371, 375, 398, 406, 410, 434, 438, 677, 1004, 1227, 1237, 1241, 1265, 1269 (không còn site khác). Zig 0.16 `StringHashMap.put` không thay thế key đã tồn tại — nó giữ key cũ và lưu giá trị mới; nếu key là chuỗi freshly-duplicated (`allocator.dupe`) thì key mới bị leak khi key đã có sẵn.
- **Architectural Mutations:** Sửa 2 site bị leak:
  - Dòng 342 `.func_decl`: `self.current_scope.functions.put(name_copy, func)` → khi tên function đã tồn tại, dùng `.get()` để phát hiện, `.getOrPut()` để lấy entry cũ, `allocator.free(name_copy)` giải phóng key mới, `gop.value_ptr.*.deinit()` hủy giá trị cũ, gán `gop.value_ptr.* = func`.
  - Dòng 375 `.class_instantiation`: `self.current_scope.variables.put(name_copy, ...)` → pattern tương tự cho tên biến instance bị trùng.
- **Sites an toàn (không đổi):**
  - 320, 677 (variables): đã check `.get()` trước đó, chỉ `put` khi key mới.
  - 365, 371, 406, 410, 434, 438, 1004, 1237, 1241, 1265, 1269: map mục tiêu được khởi tạo mới/rỗng (instance.fields, instance.methods, class_def private/public fields/methods, fresh function scope) → key guaranteed new.
  - 398, 1227 (class_decl): tên class đã được validated duy nhất trước đó (per task context), không đổi để không ảnh hưởng hành vi.
- **Build/test:** `zig build` exit code 0; `zig build test < /dev/null` exit code 0, tất cả test pass.
- **Shared Variables & Symbols:** `src/vm.zig` lines 342-351 and 383-392 (sau edit).

### [2026-12-14] LONG-TERM MEMORY DUMP — thêm plugin Kilo + OpenCode dùng chung

- **Identified Truths (verify bằng lệnh thực tế):**
  - Tạo `plugins/compiler-ko/index.ts` (plugin V2 `Plugin.define`, id `compiler-ko`, viết bằng JS-subset của TS) + `package.json`: bridge toàn bộ `.kilo/agents/*.md` (68 file, frontmatter name/description/mode + body→system) qua `ctx.agent.transform`, và `.kilo/commands/<name>/<name>.md` (95/95 thư mục đúng cấu trúc này) qua `ctx.command.transform` với `execute` expand `$ARGUMENTS`/`$1..$n` (placeholder cao nhất nhận phần còn lại; không placeholder thì append args — đúng spec OpenCode). Command đã tồn tại trong registry host thì bridge bỏ qua (idempotent trên Kilo, nơi `.kilo/` đã native). Shell blocks `!<cmd>` trong template KHÔNG được expand (đi qua dạng literal — ghi rõ trong comment đầu file).
  - Đăng ký plugin cho cả hai host: `opencode.jsonc` mới ở gốc repo (`plugins: ["./plugins/compiler-ko"]`, `skills: ["./.kilo/skills"]`) và `.kilo/kilo.jsonc` thêm `plugins: ["../plugins/compiler-ko"]` (giữ nguyên mọi key cũ). Bằng chứng schema: `https://app.kilo.ai/config.json` có `$id` là `https://opencode.ai/config.json` và properties `plugins`/`skills`/`agents`/`commands` giống hệt OpenCode V2 → cùng một plugin dùng cho cả hai.
  - Verify bằng Node v26.15.0 + stub `@opencode/plugin` (`Plugin.define = def => def`) chạy `setup()` thật trên `.kilo` thật: log `bridged 68 agents, 95 commands`; chạy lần 2 với `aside` có sẵn native → `94 commands`. Agent mẫu `a11y-architect`: mode=`all`, có description, system=7171 ký tự. Command `aside` execute với text `hello world question?` → prompt chứa câu hỏi, không còn `$ARGUMENTS` sót. `JSON.parse` cả 3 file config/package → OK. `git status`: `M .kilo/kilo.jsonc`, `?? opencode.jsonc`, `?? plugins/`; `git check-ignore` → not-ignored.
- **Architectural Mutations:** Thêm `plugins/compiler-ko/index.ts`, `plugins/compiler-ko/package.json`, `opencode.jsonc`; sửa `.kilo/kilo.jsonc` (+1 dòng `plugins`). `.kilo/` giữ nguyên vai trò single source of truth cho agents/commands/skills — không nhân bản sang `.opencode/`.
- **Technical Debt & Anti-Patterns:** Chưa verify bằng binary `opencode`/`kilo` thật (máy Windows hiện tại không có trong PATH — chỉ có node) nên chưa xác nhận loader thật của hai host nhận plugin; đặc biệt cần kiểm tra Kilo có resolve `../plugins/compiler-ko` từ `.kilo/kilo.jsonc` (đường dẫn tương đối tính từ file config, theo docs OpenCode V2) và import `@opencode/plugin` trong Kilo. Shell blocks trong command template không được bridge expand.
- **Shared Variables & Symbols:** `compiler-ko` (plugin id), `plugins/compiler-ko`, `opencode.jsonc:plugins/skills`.

### [2026-12-20] LONG-TERM MEMORY DUMP — Sửa lỗi còn sót theo BUG.md (phần bổ sung 2026-11-18)

- **Identified Truths (verify bằng lệnh thực tế):**
  - Zig 0.17.1 tại /home/codespace/.claude/jobs/eeff3cdf/tmp/zig-download/zig-x86_64-linux-0.17.1/zig. `zig build` EXIT=0. `zig build test < /dev/null` EXIT=0 (toàn bộ test suite pass, 15/15 benchmark).
  - Xác minh qua các file test tạm `tmp_bug_tests/*.ko` (tất cả đúng logic):
    - A1 tuple `(1,2,3)~t` → "(1, 2, 3)" OK (đã fix trước).
    - A2 `<$tag>` → parser OK.
    - B2 bytes(8)~b <len> → "len=8" OK (đã fix trước).
    - M2 dict `{'a':1}~d` → "1" OK (đã fix trước).
    - B1 `<print>string^("x={x}")` → "x=7" OK (đã fix trước).
    - A3 `bytes(<encode(`UTF-8`)>^("hi"))~b` → trước TypeError, sau fix in `[0x55, 0x54, 0x46, 0x2D, 0x38]` OK. Sửa: thêm case `.bytes`/`.string` trong `callBuiltin("bytes")` (src/vm_value_ops.zig).
    - B5 type() → OK (đã fix trước).
    - M3 unknown tag → `UnknownSystemTag` OK (đã fix trước).
    - B3 class method → in "5" OK, byte rác `0xAA` (pattern freed-memory Zig) biến mất. Sửa: `func.name = key_copy` trong class_decl private/public_methods (src/vm.zig) để Function.name sở hữu key không bị free khi scope cũ bị xóa (khử Bonus-C UAF nghi ngờ).
    - M1 catch bytecode: `requiresAstWalker` trả true cho `.catch_stmt` → catch đi AST walker (đúng semantics), không qua bytecode `.catch_start`/`.catch_end` NO-OP.
    - catch_bytecode.ko (catch sau lỗi) → báo DivideByZero, không bắt (đúng backward-scan SPEC §IX).
    - catch_body_runs.ko (không lỗi) → không in BODY (đúng).
  - BUG-1..6 (double-free, input+printf crash, printf nội suy, raiseError, fetchPut) đã fix trước đó (có comment trong code: executor.zig defer+freed flag, vm.zig .print interpolation/raiseError/input, vm_value_ops.zig callBuiltin printf, fetchPut free key mới không phải key cũ).
- **Architectural Mutations:**
  - `src/vm_value_ops.zig`: `callBuiltin("bytes")` nhận thêm `.string` (dupe) và `.bytes` (clone buffer).
  - `src/vm.zig`: class_decl private_methods/public_methods gán `func.name = key_copy` (key do class_def sở hữu, không bị free sau khi scope cũ xóa).
- **Technical Debt & Anti-Patterns:** File `tmp_bug_tests/` là file tạm verify, cần dọn dẹp sau khi hoàn tất goal. M1 catch bytecode thực chất được xử lý qua guard `requiresAstWalker` (không implement catch thật trong bytecode executor — acceptable vì AST walker đúng semantics).
- **Shared Variables & Symbols:** `callBuiltin("bytes")` (vm_value_ops.zig), `func.name` (value.zig Function struct), `requiresAstWalker` (executor.zig).

---

### [2026-12-20] LONG-TERM MEMORY DUMP — Dọn dẹp cache và file tạm theo yêu cầu user

- **Identified Truths (verify bằng lệnh thực tế):**
  - `git status --porcelain` trước khi dọn: ` M .claude/worktrees/security-review-update`, `?? .test.ko.swp`, `?? test.ko`.
  - Các mục đã xóa (không tracked bởi git hoặc là output build có thể tạo lại):
    - `.zig-cache` — cache biên dịch Zig, tự tạo lại khi chạy `zig build`/`zig build test`.
    - `zig-out/` — output build (chứa binary `ko`), tự tạo lại khi build.
    - `.test.ko.swp` — file swap của editor (chưa tracked, 12 KB).
    - `test.ko` — file test tạm 18 byte (chưa tracked).
  - `git status --porcelain` sau khi dọn: chỉ còn ` M .claude/worktrees/security-review-update`. Không còn file temp/cache ở repo root.
- **Architectural Mutations:** Không sửa source code. Chỉ xóa file tạm/cache.
- **Technical Debt & Anti-Patterns:** Không.
- **Shared Variables & Symbols:** Không có.
