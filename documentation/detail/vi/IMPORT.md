# Import module (`@import`) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần VII.1–VII.3 (import và thư viện chuẩn) và XVI (dispatch). Đây là **thiết kế đích** cho import của `.ko` (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**). File liên quan: tải module về máy xem `INSTALL.md`; hợp đồng nạp module native xem `ABI.md`; tham chiếu `$` và biến phụ xem `MEMORY-ko.md`; các cơ chế gọi phân biệt với hàm thường/phương thức xem `FUNC.md`.

## Tổng quan

`@import` là một **khai báo toàn cục** gắn một module đã có sẵn trên máy với một biệt danh (alias): nó không tải gì từ mạng (việc tải về là của `ko module install`, xem INSTALL.md), mà nạp module tại thời điểm biên dịch chương trình và đăng ký các hàm xuất khẩu của nó dưới alias đó, để mọi lời gọi về sau đi qua dạng `<$<alias>>(<đối số>)`.

| Khía cạnh | Quy tắc |
|-----------|---------|
| Cú pháp | `@import($<Module>)~<alias>` - `$` trước tên module là **bắt buộc** |
| Vị trí | Chỉ ở SECTION A (các khai báo import) của file - **quyết định thiết kế** |
| Phạm vi binding | Toàn cục: alias nhìn thấy được từ main, mọi hàm và mọi lớp trong cùng file sau khai báo |
| Bản chất binding | Biến chứa module đặc biệt: không gán lại, không `dete`, không truyền như giá trị thường (xem Bản chất binding module) |
| Lời gọi | Chỉ qua đầu thẻ `<$<alias>>(<đối số>)` - dạng trần `<tên>(...)` không phải lời gọi module |

## Cú pháp

```ko
@import($Random)~random
@import($Os)~os
@import($Website)~web
```

- Tên module trong `$<Module>` là định danh viết hoa kiểu tên module (`Random`, `Os`, `Website` ở thư viện chuẩn); thiếu `$` trước tên module là lỗi cú pháp (**bắt buộc** theo SPEC VII.1) - tên trần `@import(Random)~random` không được chấp nhận.
- Phần `~<alias>` là tên binding mà chương trình dùng từ đó về sau; alias là định danh thường (`random`, `os`, `web`). Không có hậu tố phạm vi đi kèm - mọi binding import đều có phạm vi toàn cục như mục Phạm vi bên dưới.
- Một file có thể import nhiều module, và cùng một module có thể import dưới nhiều alias khác nhau (**quyết định thiết kế**: mỗi alias là một binding riêng cùng trỏ về một lần nạp module duy nhất, xem Nạp module); khai báo trùng một alias đã tồn tại là lỗi trùng binding (`TypeError` ở tầng semantic).

## Nạp module (thời điểm biên dịch)

`@import` được xử lý **lúc biên dịch chương trình**, bởi hệ thống con import của compiler - không phải lúc chạy từng câu lệnh (xem ABI.md mục Module native cho nửa còn lại của hợp đồng):

1. **Phân giải tên:** hệ thống tra tên module trong (a) thư viện chuẩn tích hợp sẵn của toolchain, hoặc (b) kho module cục bộ của workspace qua manifest `module.json` của module đó (các trường tối thiểu: tên, phiên bản, ngôn ngữ). Không tìm thấy cả hai -> `ImportError` lúc biên dịch chương trình, kèm gợi ý chạy `ko module install <tên>` (**quyết định thiết kế**: `@import` không tự tải từ URL khi biên dịch chương trình).
2. **Nạp thư viện:** mở thư viện dùng chung đã biên dịch sẵn của module, đọc bảng xuất khẩu qua `ko_module_info` và kiểm tra `KO_ABI_VERSION` khớp với phiên bản ABI được hỗ trợ - lệch phiên bản là `ImportError`.
3. **Khởi tạo:** gọi `ko_module_init` với bảng hàm runtime (`KoRuntimeApi`); module đăng ký các hàm xuất khẩu của nó cho alias này.
4. **Đăng ký:** alias trở thành binding module trong phạm vi toàn cục; các tên hàm xuất khẩu chỉ được gọi qua đầu thẻ `<$<alias>>`, không tràn ra thành hàm phạm vi toàn cục trần.

Cùng một module được import hai lần dưới hai alias: thư viện chỉ nạp một lần, hai alias dùng chung một lần nạp và một trạng thái nội bộ của module (**quyết định thiết kế**) - gọi qua alias nào cũng tới cùng các hàm xuất khẩu, trừ khi module tự phân biệt theo lần khởi tạo (nó không nhận alias làm đối số nên không có cách phân biệt).

## Bản chất binding module

Alias từ `@import` là binding đặc biệt, không phải biến thường:

- **Không gán lại được:** `<now>(...)>random`, gán bằng `&=` lên alias, hay truyền alias làm đối số thường (`f(random)`) đều là `TypeError`. Module binding không có nội dung `KoValue` nào để đọc như giá trị - nó chỉ tồn tại để mở đầu thẻ gọi `<$random>(...)`.
- **Không giải phóng được:** `<memory>dete(random)` là `TypeError` - module đã nạp sống tới hết tiến trình (ABI.md: không unload động ở v1); không có phép nào đóng module giữa chừng.
- **Không bị che bởi biến thường cùng tên một cách nguy hiểm:** lời gọi module luôn viết đầu thẻ `<$<alias>>` nên một biến thường trùng tên alias ở scope trong không tạo nhầm lẫn cú pháp - `<$random>(...)` luôn là module, còn `random` trần là biến thường gần nhất nhìn thấy được.

## Gọi hàm module

```ko
int(<$random>(1, 100))~rand_val
<$os>("data.txt")~file_var
<$web>("https://api.example.com")
```

- Cú pháp: `<$<alias>>(` rồi các đối số rồi `)`. `$` ngay sau `<` là bắt buộc và là dấu hiệu phân biệt với system tag thường (`<printf>`, `<len>`...) cũng như với lời gọi hàm người dùng `~tên(...)` và phương thức `$obj~method(...)`.
- Đối số được đánh giá tại điểm gọi trong scope gọi, trái sang phải, như mọi lời gọi khác; sau đó đi qua biên ABI theo các quy tắc truyền tham số/quyền sở hữu ở ABI.md (mỗi đối số là một `KoValue` do caller dựng, hàm module mượn trong lúc gọi). Số đối số sai so với hàm xuất khẩu là `ArgumentError`.
- Giá trị trả về là một giá trị `.ko` bình thường do module cấp phát qua runtime (quyền sở hữu chuyển cho caller): dùng được ngay trong khai báo, phép toán, làm đối số cho lời gọi khác. Lỗi module phát sinh trong lúc chạy được ánh xạ theo tên từ `KoStatus` và lan truyền như mọi lỗi runtime khác, bắt được bằng `<catch>` theo scope bao quanh điểm gọi.
- Gọi một alias chưa từng import (`<$chua_co>(...)`) là `NameError` ở tầng đặt tên; gọi alias đã import nhưng tên hàm xuất khẩu không đúng ngữ cảnh (đầu thẻ luôn theo alias, không có chọn hàm theo tên bên trong thẻ ở cú pháp này) thì chính alias đó là đơn vị gọi - module tự quyết định hàm được gọi qua các đối số của nó theo hợp đồng xuất khẩu của module.

## Phạm vi của binding đã import

- **Toàn cục và duy trì:** sau khi khai báo chạy ở giai đoạn biên dịch, alias nhìn thấy được từ main block, thân mọi hàm và mọi phương thức trong cùng file. Không có dạng import cục bộ trong hàm/lớp (**quyết định thiết kế**, theo bố cục SECTION A ở SPEC XVII.1): `@import` đặt trong thân hàm, thân lớp hay một nhánh là lỗi cú pháp.
- Thứ tự các khai báo import so với hàm/class không ảnh hưởng khả năng gọi: việc nạp và đăng ký xảy ra trước khi mã của chương trình được phát, nên một hàm khai báo trước import vẫn gọi được module qua alias của nó.
- Binding import không bị `<now>`/`<memory>dete` của biến thường cùng tên đụng tới (xem Bản chất binding module).

## Thư viện chuẩn tích hợp sẵn

Ba module chuẩn đi kèm toolchain, import bằng đúng cú pháp trên; bảng dưới đây chỉ liệt kê các lời gọi minh họa trong SPEC VII.3, không định nghĩa toàn bộ API của chúng:

| Module | Alias mẫu | Lời gọi minh họa | Vai trò |
|--------|-----------|------------------|---------|
| `$Random` | `~random` | `int(<$random>(1, 100))~rand_val` | Sinh số ngẫu nhiên (gọi với khoảng min/max cho số nguyên) |
| `$Os` | `~os` | `<$os>("data.txt")~file_var` | Thao tác hệ thống/hệ điều hành (đường dẫn file trong ví dụ) |
| `$Website` | `~web` | `<$web>("https://api.example.com")` | Truy cập web/HTTP tới URL đã cho |

## Lỗi có thể xảy ra

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| Lỗi cú pháp | Thiếu `$` trước tên module; thiếu `~<alias>`; `@import` đặt trong thân hàm/lớp/nhánh thay vì SECTION A | Biên dịch |
| `ImportError` | Module không có trong thư viện chuẩn lẫn kho cục bộ; thư viện dùng chung không mở được; lệch `KO_ABI_VERSION`; `ko_module_init` thất bại | Biên dịch (nạp module), mang tên lỗi `.ko` để hiển thị nhất quán |
| `TypeError` | Trùng alias; gán lại/đọc như giá trị thường/`dete` lên binding module; đối số sai kiểu ở biên ABI phía module phát hiện | Biên dịch cho trùng alias, runtime cho các trường hợp còn lại |
| `NameError` | Gọi `<$<alias>>` chưa từng import | Tầng đặt tên lúc biên dịch/chạy |
| `ArgumentError` | Sai số đối số so với hàm xuất khẩu được gọi qua alias | Runtime tại điểm gọi |
| Lỗi do module phát sinh | Hàm module trả trạng thái lỗi (`KoStatus`) lúc chạy | Runtime, bắt bằng `<catch>` theo scope bao quanh điểm gọi |

## Hàm/file chịu trách nhiệm (thiết kế đích)

| File đích | Trách nhiệm | Hàm/entrypoint thiết kế |
|-----------|-------------|-------------------------|
| `src/frontend/parser.zig` | Phân tích `@import($<Module>)~<alias>` và lời gọi `<$<alias>>(<đối số>)` | `parseImportStmt` |
| `src/semantic/resolver.zig` | Đăng ký binding module toàn cục, kiểm tra trùng alias và vị trí SECTION A | `registerImport` |
| `src/import_subsystem/import.zig` | Xử lý khai báo `@import(...)~<alias>` khi biên dịch: phân giải tên module, kích hoạt nạp, đăng ký alias | `resolveImport` |
| `src/import_subsystem/loader.zig` | Mở thư viện dùng chung, kiểm tra phiên bản ABI, gọi init, giữ bảng xuất khẩu cho từng lần nạp | `loadModule`, `ko_module_info`/`ko_module_init` phía nạp |
| `src/import_subsystem/module_store.zig` | Tra manifest trong kho cục bộ (và thư viện chuẩn tích hợp) theo tên module | `findModuleManifest` |
| `src/backend/codegen.zig` | Phát lời gọi trực tiếp tới con trỏ hàm xuất khẩu đã nạp cho mỗi `<$<alias>>(...>` | `emitModuleCall` |

Ghi chú hiện trạng (không phải chuẩn đích): parser đã có `parseImportStmt` (`src/parser.zig:457`); việc nạp/chạy module hiện tại đi qua `callBuiltin` trong `src/vm_value_ops.zig` với các đường cũ của hệ Java còn sót (chuỗi lỗi `javac failed`/`java failed` ở các dòng 1220/1229 và `Import failed` ở 1238) - đường loader Zig qua `import_subsystem/loader.zig` với hợp đồng ABI ở ABI.md là phần phải thay thế các đường đó. Việc quét manifest kho cục bộ hiện nằm ở `scanModuleStore` trong `src/main.zig`, đọc `src/module/<tên>/module.json` của thư mục làm việc hiện tại.

## Checklist kiểm thử import

1. Cú pháp: thiếu `$` trước tên module là lỗi; `@import` trong thân hàm/lớp/nhánh là lỗi; thiếu `~alias` là lỗi.
2. Nạp: module chuẩn (`$Random`, `$Os`, `$Website`) nạp được; module trong kho cục bộ nạp được; module vắng mặt cho `ImportError` kèm gợi ý cài đặt; lệch phiên bản ABI bị từ chối trước mọi lời gọi.
3. Binding: alias nhìn thấy được từ main, hàm thường và phương thức; trùng alias là lỗi; gán lại/đọc như giá trị/`dete` lên alias là `TypeError`; cùng module hai alias dùng chung một lần nạp.
4. Lời gọi: `<$alias>(...)` đánh giá đối số tại điểm gọi và trả giá trị dùng được ngay; sai số đối số là `ArgumentError`; lỗi module phát sinh lan truyền và bắt được bằng `<catch>` bao quanh.
5. Phân biệt cú pháp: `<$random>(...)` (module) khác `<printf>^...` (system tag), `~hàm(...)` (hàm người dùng) và `$obj~method(...)` (phương thức) trên cùng một tập kiểm thử.