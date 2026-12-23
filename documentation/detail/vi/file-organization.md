# Tổ chức File - Chi tiết

Tài liệu đi kèm chi tiết cho các Mục IV.7.5 và XVII.2 của `SPECIFICATION.md`. Các mục đó **chỉ là tổng quan**; file này là tổ chức chi tiết theo từng file: trách nhiệm, các interface chính, và vị trí chèn code mới (các điểm plug-in) cho mỗi file.

Lưu ý về trạng thái: đây là bố cục **mục tiêu** chỉ-dùng-Zig. Repository hiện tại vẫn dùng bố cục phẳng `src/` (xem bản đồ chuyển đổi dưới đây và Mục IV.7.5 của SPECIFICATION.md); không phải tất cả các file được nêu ở đây đã tồn tại. Đặc biệt, việc thực thi trong thiết kế đích là mã máy native trực tiếp: không có máy ảo và không có thực thi được thông dịch khi chạy (công cụ thực thi vẫn còn trong repository đã bị thay thế; xem SPECIFICATION.md Known Sync Notes).

## Bản đồ chuyển đổi (file `src/` phẳng hiện tại -> cây đích)

| File hiện tại | File đích |
|--------------|-------------|
| `src/main.zig` | `src/main.zig` (+ `src/cli.zig` đã được tách ra) |
| `src/lexer.zig` | `src/frontend/lexer.zig` (+ `src/frontend/tokens.zig`) |
| `src/parser.zig` | `src/frontend/parser.zig` |
| `src/ast.zig` | `src/frontend/ast.zig` |
| `src/vm.zig` | `src/backend/codegen.zig` (sinh code native), `src/semantic/symbol_table.zig` (chuỗi Scope), `src/runtime/dispatch.zig` (helper bắt lỗi native, định tuyến loop/import) |
| `src/value.zig` | `src/core/value.zig` |
| `src/compiler.zig`, `src/bytecode.zig` | `src/backend/codegen.zig` (sinh code native trực tiếp; thay thế cả hai) |
| `src/builtins.zig` | `src/runtime/builtins.zig` (nơi đăng ký handler) |
| `src/installer.zig` | `src/import_subsystem/installer.zig` (+ `module_store.zig`, `loader.zig`, `import.zig`) |
| `src/module/<Name>/` (các module native) | `src/modules/<Name>/<Name>.zig` |

## Các file ở thư mục gốc

| File | Trách nhiệm | Chèn vào đây khi |
|------|----------------|------------------|
| `build.zig` | Đồ thị build: file thực thi `ko`, các thư viện dùng chung cho module native, các binary test standalone/module, tất cả các test suite | thêm một module, một test suite, hoặc một artifact build |
| `build.zig.zon` | Metadata package và phiên bản Zig tối thiểu được ghim | thay đổi yêu cầu phiên bản |

## `src/main.zig`, `src/cli.zig`, `src/diagnostics.zig`

| File | Trách nhiệm | Các interface chính | Điểm plug-in |
|------|----------------|----------------|---------------|
| `main.zig` | Điểm vào tiến trình: thiết lập arena, chọn đường dẫn run/repl/build/install | điều phối kiểu `mainInner` | dispatch chế độ cấp cao mới |
| `cli.zig` | Phân tích đối số (`run`, `repl`, `build`, `module install`, `module list`, `module search`, `module plugins`, `--help`), mã thoát | struct tùy chọn đã phân tích được `main.zig` sử dụng | **lệnh CLI mới**: thêm phân tích flag ở đây, dispatch trong `main.zig` |
| `diagnostics.zig` | Các span nguồn và việc hiển thị lỗi dùng chung cho mọi tier | kiểu span + các hàm report được lexer/parser/semantic sử dụng | **loại diagnostic mới**: thêm ở đây, phát ra từ tier sở hữu |

## `src/core/` - các kiểu dùng chung

| File | Trách nhiệm | Các interface chính |
|------|----------------|----------------|
| `value.zig` | `Value` tagged union và đại số giá trị thống nhất (số học, so sánh, bằng nhau, `clone`, `toBool`, `deinit`) | tất cả các tier đều phụ thuộc vào file này; typing nghiêm ngặt nằm ở đây |
| `source.zig` | Nơi giữ văn bản nguồn, tính toán span (offset/line/column) | được `diagnostics.zig` sử dụng |
| `arena.zig` | Các helper sở hữu Arena/GPA (các wrapper mỏng trên các pattern `std.mem.Allocator`) | tách arena giai đoạn parse + GPA lúc runtime |

## `src/frontend/` - tier frontend Zig

| File | Trách nhiệm | Các interface chính | Điểm plug-in |
|------|----------------|----------------|---------------|
| `tokens.zig` | Các loại token: sigil, system tag, từ khóa, literal | enum token được lexer/parser sử dụng | **token cú pháp/system tag mới**: khai báo ở đây trước |
| `lexer.zig` | Bộ quét DFA: văn bản nguồn -> dòng token | `tokenize` | quy tắc từ vựng mới (ví dụ: sigil mới) |
| `parser.zig` | Parser đệ quy xuống: token -> AST, xử lý câu lệnh ưu tiên | `parse`, phân tích biểu thức | dạng câu lệnh/biểu thức mới |
| `ast.zig` | Các kiểu node AST và chuỗi `deinit` | các kiểu node được semantic/ir/backend sử dụng | loại node AST mới (sau đó cập nhật mọi `switch` exhaustive) |

## `src/semantic/` - tier middleware Zig

| File | Trách nhiệm | Các interface chính | Điểm plug-in |
|------|----------------|----------------|---------------|
| `symbol_table.zig` | Chuỗi Scope (global/main/func/class), lưu trữ biến | `Scope`, tra cứu qua chuỗi parent | loại scope mới |
| `resolver.zig` | Phân giải tên và đăng ký (import, hàm, lớp) | các điểm vào đăng ký được `import.zig` sử dụng | loại khai báo có thể đăng ký mới |
| `type_checker.zig` | Kiểm tra tính tương thích kiểu nghiêm ngặt; kiểm tra generics (trong tương lai) | checker được gọi giữa bước parse và lowering | quy tắc kiểu mới |

## `src/ir/`

| File | Trách nhiệm | Các interface chính |
|------|----------------|----------------|
| `ir.zig` | Kiểu lõi IR: module/hàm/basic block, lệnh SSA, phi, terminator, lưới kiểu, builder API và dump text | Thiết kế đầy đủ ở `detail/vi/IR.md`; được lowering/pass manager/backend tiêu thụ |
| `lowering.zig` | Hạ AST -> IR theo bảng quy tắc trong IR.md (ô nhớ cho tên biến, phi cho ngắn mạch/tạm SSA, landing block cho catch) | Đầu ra cấp cho tối ưu loop và backend |
| `cfg.zig` | Tính predecessor/successor, tách cạnh tới hạn, nhận diện vòng tự nhiên |
| `dominance.zig` | Cây thống trị (idom) và ranh giới thống trị, analysis theo phiên bản hàm |
| `verify.zig` | Kiểm tra hợp lệ IR (cấu trúc, SSA/phi, kiểu, ô nhớ, lời gọi, handler) |
| `pass_manager.zig` | Đăng ký pass, khai báo analysis cần, chạy pipeline `-O0`/`-O1`, vô hiệu analysis và rollback khi verify sau pass thất bại |

## `src/backend/` - tier backend Zig
| Tệp | Vai trò | Interface chính | Điểm plug-in |
|------|----------------|----------------|---------------|
| `codegen.zig` | Bộ điều phối backend (facade): duyệt IR cuối cùng, phát lệnh máy trực tiếp hoặc lời gọi runtime/module theo KO-ABI | Entry kiểu `emitNative` do build dùng (`ko run` biên dịch rồi chạy binary; `ko build` ghi ra file) | **target mới**: thêm `emit_<target>.zig` và đăng ký facade này |
| `abi.zig` | Mô tả đích theo ABI C của target và khuôn lời gọi KO-ABI v1 (out/args, căn lề, shadow space, kiểm tra trạng thái) | Hợp đồng ở `detail/vi/ABI.md` | target C ABI mới: thêm mô tả đích |
| `regalloc.zig` | Cấp phát thanh ghi từ giá trị SSA, tôn trọng thanh ghi caller-saved quanh lời gọi runtime | Tiêu thụ analysis từ pass manager | chính sách cấp phát dùng chung giữa các target khi được |
| `stacklayout.zig` | Bố trí khung ngăn xếp: ô `KoValue` cục bộ/biến phụ, vùng đối số lời gọi, spill slot, shadow space | - | thay đổi bố cục frame |
| `emit_x86_64.zig` | Phát lệnh máy x86_64 từ IR qua `abi.zig` (**điểm chèn theo target**) | Được facade gọi theo target đã chọn | target x86_64: chỉ sửa file này |
| `emit_aarch64.zig` | Phát lệnh máy AArch64 từ IR qua `abi.zig` (**điểm chèn theo target**) | Được facade gọi theo target đã chọn | target AArch64: chỉ sửa file này |
| `standalone.zig` | Đầu ra của `ko build`: ghi executable native đã tạo | được dùng bởi đường build trong `cli.zig` | thay đổi định dạng đầu ra |

## `src/runtime/`

| Tệp | Vai trò | Interface chính | Điểm plug-in |
|------|----------------|----------------|---------------|
| `memory.zig` (**file mới đề xuất**) | Kho ô nhớ runtime: ô `KoValue`, cấp phát/giải phóng nội dung, phân giải đường `$`/chỉ mục thành con trỏ ô (ba miền bộ nhớ ở MEMORY-ko.md) | `MemoryStore` được mọi handler gọi | thay đổi chính sách ô/slot |
| `format.zig` (**file mới đề xuất**) | Định dạng mọi giá trị theo spec in (PRINT.md) | `formatValue(...)` cho builtins | chuyển đổi định dạng mới |
| `output.zig` (**file mới đề xuất**) | Đệm stdout 4096 byte + ghi nguyên tử theo câu lệnh (PRINT.md) | `writeStaged`, `flushOutput` | chính sách xả đệm |
| `input.zig` (**file mới đề xuất**) | Reader stdin dùng chung + phân tích dòng theo kiểu đích (INPUT.md) | `readLine` + parser kiểu cho builtins | kiểu đích đọc mới |
| `builtins.zig` | Các cài đặt runtime native của các system tag (`<printf>`, `<input>`, `<len>`, `<encode>`, `<memory>`, `<now>`, `<enone>`), được link vào các binary đã tạo (**điểm plug-in**) | các hàm thư viện native được gọi trực tiếp từ mã đã tạo | **builtin/system tag mới**: đăng ký handler tại đây (+ token trong `frontend/tokens.zig`) |
| `interpolation.zig` | Thay thế `{var}` kiểu `printf` và in truy cập theo index (`<idx>`, `{key}`) | được handler `<printf>` sử dụng | dạng interpolation mới |
| `dispatch.zig` | Hỗ trợ runtime native được link vào các binary đã tạo: helper `<catch>` giữ ngữ nghĩa theo scope; các helper gọi trực tiếp cho kết quả loop/import | được gọi từ mã máy đã tạo (catch landing pads, các lệnh gọi module) | quy tắc runtime-helper mới |

## `src/import_subsystem/` - điểm plug-in: nạp module

| Tệp | Vai trò | Interface chính | Điểm plug-in |
|------|----------------|----------------|---------------|
| `import.zig` | Xử lý `@import($<module>)~<var>`: bind biến, kích hoạt việc nạp, đăng ký vào global scope | được gọi bởi `runtime/dispatch.zig` | thay đổi ngữ nghĩa import-binding |
| `installer.zig` | Pipeline `ko module install`/`ko module list`/`ko module search`: clone, kiểm tra zip, kiểm tra ngôn ngữ/package, dọn dẹp khi lỗi | entry CLI từ `cli.zig` | các bước của install-pipeline |
| `module_store.zig` | Client REST API cho Module Store (liệt kê/nạp metadata thư viện) | HTTP client được `installer.zig` sử dụng | **store/source mới**: implement list/load tại đây, pipeline không thay đổi |
| `loader.zig` | Biên dịch/nạp một shared library module Zig native; tra cứu các export của nó theo tên | export-lookup dùng để đăng ký các identifier | **native module mới**: không cần thay đổi tại đây nếu các export tuân theo quy ước đặt tên |

## `src/loop_engine/` - điểm plug-in: vòng lặp

| Tệp | Vai trò | Interface chính | Điểm plug-in |
|------|----------------|----------------|---------------|
| `loop.zig` | Các pass tối ưu vòng lặp trên IR (unrolling, gợi ý register/cache) (**điểm plug-in**) | interface pass trên các block của `ir/ir.zig` | **optimization pass mới**: thêm pass tại đây, đăng ký vào danh sách pass |
| `loop_codegen.zig` | Phát mã native cho vòng lặp đã tối ưu vào binary đã tạo | được gọi bởi `backend/codegen.zig` trong quá trình emission | thay đổi chiến lược phát mã vòng lặp |

## `src/modules/<Name>/` - các module Zig native (điểm plug-in)

Mỗi native module là một thư mục chứa một file mã nguồn Zig (ví dụ `src/modules/Os/Os.zig`) mà các hàm được export của nó sẽ được `import_subsystem/loader.zig` tra cứu và đăng ký vào bảng scope. Để thêm một module: tạo thư mục/file, đăng ký build của nó trong `build.zig`, tuân theo quy ước đặt tên export, và thêm coverage trong `testing/test_modules.zig`.

## `testing/`

| Tệp | Vai trò |
|------|----------------|
| `test_harness.zig` | Smoke test: các chương trình cơ bản end-to-end |
| `test_lexer_extended.zig` | Test phân tách token của lexer |
| `test_parser_extended.zig` | Test parser bao gồm cả các trường hợp lỗi/span |
| `test_value.zig` | Test đại số và strict-typing của `core/value.zig` |
| `test_spec_new.zig` | Test tuân thủ suy ra từ `SPECIFICATION.md` |
| `test_modules.zig` | Test ABI cho native module: build các module, chạy binary kiểm tra module, assert hành vi của các export |

Các test luôn hermetic bằng cách biên dịch các đoạn `.ko` thành binary native và chạy chúng với stdin được pipe và stdout được capture; stdin phải được đóng khi chạy `zig build test` thủ công.

## Checklist plug-in (tra cứu nhanh)

1. **Builtin/system tag:** token trong `frontend/tokens.zig` -> hỗ trợ parse trong `frontend/parser.zig` -> handler trong `runtime/builtins.zig` -> test trong `testing/`.
2. **Native module:** đăng ký `src/modules/<Name>/<Name>.zig` + `build.zig` -> loader sẽ tự nhận -> `@import($<Name>)~<alias>` trong mã `.ko` -> test ABI trong `testing/test_modules.zig`.
3. **Import source:** implement list/load trong `import_subsystem/module_store.zig`; `installer.zig` và `import.zig` không thay đổi.
4. **Tối ưu vòng lặp:** thêm pass trong `loop_engine/loop.zig` trên `ir/ir.zig`; emission của `loop_codegen.zig` không thay đổi.
5. **Backend/target:** thêm `backend/emit_<target>.zig` và đăng ký trong facade `backend/codegen.zig` (dùng chung `abi.zig`/`regalloc.zig`/`stacklayout.zig`); frontend/semantic/IR/runtime không thay đổi, hợp đồng nằm ở `detail/vi/ABI.md`.
6. **Lệnh CLI:** parse trong `cli.zig`, dispatch trong `main.zig`, ghi tài liệu các exit code.
7. **Node AST/IR mới:** thêm type trong `frontend/ast.zig` / `ir/ir.zig`, sau đó cập nhật mọi `switch` exhaustive (compiler sẽ báo các vị trí bị sót).

---

> **Lưu ý:** Nội dung trên chỉ là Tổng quan, chi tiết từng phần xem trong các file còn lại.