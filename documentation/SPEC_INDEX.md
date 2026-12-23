# SPEC_INDEX — Bản đồ interface giữa các file SPEC (.ko)

Tài liệu này là **lớp điều hướng** giữa `SPECIFICATION.md` (bản tổng quan chuẩn) và 22 file chi tiết trong `detail/vi/` (bản mirror tiếng Anh nằm ở `detail/en/` với cùng tên file). File này **không định nghĩa ngữ nghĩa mới**: nó chỉ phân quyền — mỗi khái niệm có đúng một file chủ, mọi file khác chỉ tham chiếu tới file chủ. Nhờ vậy SPEC không có hai nguồn sự thật cho cùng một khái niệm.

Các chú thích vùng `@…` được lập chỉ mục riêng ở `detail/vi/Region_Type.md` (mirror: `detail/en/Region_Type.md`).

## 1. Cách dùng

- Mới làm quen với một chủ đề: đọc phần tổng quan tương ứng trong `SPECIFICATION.md`, rồi mở file chi tiết là **chủ** của chủ đề đó (mục 4).
- Cần kiểm tra một khái niệm thuộc về file nào: tra Bảng bất biến ở mục 5 hoặc cột "Chủ" trong Bảng 2
- Trước khi sửa bất kỳ khái niệm nào: xác định file chủ, chỉ sửa định nghĩa ở file chủ rồi quét các file tham chiếu (mục 6).

## 2. Quy tắc phân quyền và giải quyết xung đột

1. **Một khái niệm — một file chủ.** File chủ là nơi duy nhất định nghĩa ngữ nghĩa của khái niệm đó. File khác chỉ được trích dẫn ngắn kèm tên file chủ, không diễn giải lại khác đi.
2. **Thứ tự thắng khi xung đột:** (a) file chủ của chủ đề thắng cho ngữ nghĩa chi tiết của chủ đề đó; (b) `SPECIFICATION.md` thắng cho bất biến toàn ngôn ngữ (ví dụ Phần II.5 về phạm vi toàn cục, Phần XVI về mô hình thực thi) khi file đang xét không phải chủ; (c) file này không thắng về ngữ nghĩa — nếu SPEC_INDEX mâu thuẫn với file chủ hoặc SPECIFICATION thì SPEC_INDEX sai và phải sửa trước.
3. **Tên lỗi phải có trong catalogue.** Mọi tên lỗi xuất hiện trong `<catch>` hoặc ví dụ phải tồn tại trong danh mục mã `E####` của `STDERR.md`; thêm lỗi mới luôn lấy số tiếp theo trong nhóm tương ứng.
4. **Tách bạch thiết kế đích và hiện trạng `src/`.** Quy tắc ở SPEC/detail là chuẩn thiết kế đích; hiện trạng mã nguồn hiện tại chỉ được ghi ở các mục "Hàm trong src" và Phần XI (Known Sync Notes) của SPECIFICATION, không lẫn vào thân quy tắc đích.
5. **Đồng bộ VI/EN.** Mọi sửa đổi áp dụng cho cả `detail/vi/` và `detail/en/` (kèm `SPECIFICATION.md`/`SPECIFICATION.en.md`); hai bản phải khớp số heading và khối mã (chỉ khác phần văn xuôi/chú thích đã dịch).
6. **Dạng đầy đủ trong ví dụ.** Ví dụ phải dùng dạng thẻ đầy đủ theo file chủ (ví dụ `@import($module)~var`, `<for.f.while>`); dạng rút gọn/truncated chỉ xuất hiện khi chính file chủ đang mô tả nó là lỗi.

## 3. Tầng phụ thuộc giữa các file

File ở tầng dưới là nền cho tầng trên tham chiếu; chiều ngược lại không được dùng để định nghĩa lại một khái niệm.

- **Tầng 0 — Nền tảng:** `TYPE.md` (kiểu, `null`/`none`, truthiness) · `MEMORY-ko.md` (ô nhớ, handle, vòng đời, `dete`) · `SCOPE.md` (phạm vi, quy tắc tạo biến trong/ngoài `main`)
- **Tầng 1 — Cấu trúc ngôn ngữ:** `FUNC.md` · `CLASS.md` · `LOOP.md` · `IFELSE.md` · `LIST.md` · `DIC.md` · `GENERICS.md`
- **Tầng 2 — Biên hệ thống:** `PRINT.md` · `INPUT.md` · `IMPORT.md` · `INSTALL.md` · `CATCH.md`
- **Tầng 3 — Hạ tầng biên dịch:** `IR.md` · `ABI.md` · `STANDALONE.md` · `file-organization.md`
- **Tầng 4 — Vận hành và chẩn đoán:** `CLI.md` · `STDERR.md`

## 4. Bản đồ file chi tiết

| File chủ (`detail/vi/`) | SPECIFICATION | Chủ đề sở hữu (định nghĩa tại đây) | Đọc kèm khi cần |
|---|---|---|---|
| `TYPE.md` | Phần III, XVII.4.2 | Hệ thống kiểu; máy trạng thái `null`/`none`; truthiness | `NOW.md`, `MEMORY-ko.md` |
| `MEMORY-ko.md` | IV.5, IV.7.2, XVII.4.3 | Ô nhớ, handle, ba miền bộ nhớ, `<memory>`/`dete`, vòng đời ô | `TYPE.md`, `NOW.md`, `FUNC.md` |
| `NOW.md` | IV.6, III.3 | `<now>`: ghi thẳng ô đích, thứ tự xác định đích, kiểm tra kiểu đích | `TYPE.md`, `MEMORY-ko.md` |
| `SCOPE.md` | II.5, XVII.1, IV.7 | Quy tắc phạm vi tổng hợp: ngoài `main` chỉ khai báo import/hàm/class | `FUNC.md`, `CLASS.md`, `LOOP.md`, `IFELSE.md` |
| `FUNC.md` | Phần V, VIII, XV, XVI | Định nghĩa/gọi hàm; tham số typed (bản sao vào biến phụ) và tham số `$` (buộc ô gốc); `<return>` | `MEMORY-ko.md`, `CLASS.md`, `GENERICS.md` |
| `CLASS.md` | Phần VIII, II.2.1, XV | Lớp, instance, trường/phương thức, `@private`, hủy trường | `FUNC.md`, `TYPE.md`, `MEMORY-ko.md` |
| `LOOP.md` | VI.2, II.2.1, XVI | Vòng `<for>` và `<for.f.while>` trong vùng `@loop`; điều kiện chạy/dừng | `IFELSE.md`, `NOW.md`, `MEMORY-ko.md` |
| `IFELSE.md` | VI.1, II.4 | Chuỗi `<if>`/`<elif>`/`<else>`; short-circuit của `&&`/`%%` ở bản đích | `TYPE.md`, `FUNC.md`, `MEMORY-ko.md` |
| `LIST.md` | III.2, III.4 | Kiểu list/tuple, truy cập chỉ số, lát cắt, giải phóng phần tử | `TYPE.md`, `MEMORY-ko.md`, `NOW.md` |
| `DIC.md` | III.2, III.4, IV.7.1 | Kiểu dict, khóa hợp lệ, thứ tự chèn, thêm/ghi đè mục | `TYPE.md`, `MEMORY-ko.md`, `NOW.md` |
| `PRINT.md` | Phần IV.1–IV.3 | `<printf>`/`<print>`, nội suy, hậu tố `f"n"`/`f"r"`/`f"t"`/`f"u"` | `TYPE.md`, `CATCH.md` |
| `INPUT.md` | IV.4 | Các dạng `<input>`, phân tích dữ liệu theo kiểu đích, lỗi đọc | `TYPE.md`, `PRINT.md` |
| `IMPORT.md` | VII.1–VII.3, XVI | `@import($module)~var`, binding toàn cục, thư viện chuẩn tích hợp | `INSTALL.md`, `ABI.md`, `FUNC.md` |
| `INSTALL.md` | VII.4 | Quy trình `ko module install`, Module Store, kho cục bộ | `IMPORT.md`, `CLI.md`, `ABI.md` |
| `PROCESS.md` | XIII | Hiển thị tiến trình một dòng tại chỗ trong process manager/terminal (định dạng `file:main-function`, cập nhật khi vào/trả hàm, không in dòng ra stdout/stderr) | `CLI.md`, `STDERR.md` |
| `CATCH.md` | Phần IX | Ngữ nghĩa `<catch>`: khớp tên chính xác, không catch-all; biến `error` | `STDERR.md`, `FUNC.md`, `NOW.md` |
| `STDERR.md` | Phần IX, `CLI.md` | Mẫu khối chẩn đoán stderr; danh mục mã `E####` và tên lỗi chuẩn | `CATCH.md`, `CLI.md` |
| `CLI.md` | VII.4, XI, XIII | Các lệnh `ko …`, mã thoát tiến trình | `INSTALL.md`, `STDERR.md`, `INPUT.md` |
| `IR.md` | IV.7, XVI, XVII.2 | IR lai SSA + ô nhớ: giá trị SSA, `alloc_cell`/`load_cell`/`store_cell`, CFG/phi | `MEMORY-ko.md`, `ABI.md`, `LOOP.md` |
| `ABI.md` | XVI, XVII | Hợp đồng runtime/module native (KoValue, `KoStatus`, `KoRuntimeApi`); runtime là thư viện dịch vụ, không phải interpreter | `IR.md`, `MEMORY-ko.md` |
| `STANDALONE.md` | XVI, XVII.2 | Artifact `ko build`: binary native liên kết sẵn runtime kèm footer nguồn | `CLI.md`, `STDERR.md`, `IR.md`, `ABI.md` |
| `GENERICS.md` | Phần XV | Tham số kiểu `@girc(T)` cho hàm/phương thức (đặt trước cho tương lai, chưa triển khai) | `FUNC.md`, `CLASS.md`, `TYPE.md` |
| `file-organization.md` | IV.7.5, XVII.2 | Cây file đích chỉ-dùng-Zig: trách nhiệm từng file, điểm cắm mở rộng (Phần XVII.2 của SPEC chỉ là tổng quan) | `IR.md`, `ABI.md` |

## 5. Bất biến toàn hệ thống (mỗi bất biến một file chủ)

| Bất biến | File chủ | SPEC |
|---|---|---|
| Ngoài khối `main`/hàm chỉ được khai báo import, hàm, class; tạo biến thường hoặc object ngoài `main` là lỗi (ngoại lệ: binding do `@import` tạo) | `SCOPE.md` | II.5 |
| `@import($module)~var`: dấu `$` trước tên module là bắt buộc, binding có phạm vi toàn cục | `IMPORT.md` | VII.1–VII.2 |
| Chuyển sang `none` chỉ qua `<enone>^(var)`; `<now>(none)>var` luôn là `TypeError` và đích giữ nguyên trạng thái — kể cả khi đích đang `null` | `TYPE.md` (máy trạng thái), cơ chế lệnh ở `NOW.md` | III.3, IV.6 |
| `<memory>dete(<lvalue>)` hủy hoàn toàn biến/phần tử/trường: không còn giá trị nào (kể cả `null` hay `none`); truy cập lại là `NameError`/`MemberError`/`IndexError`/`KeyError` tùy đường dẫn | `MEMORY-ko.md` | IV.5 |
| `<now>` ghi thẳng vào ô đích đã tồn tại (địa chỉ không đổi), xác định đích trước khi chạy biểu thức giá trị; ô đã có kiểu chỉ nhận đúng kiểu đó | `NOW.md` | IV.6 |
| Thay biến (ô/địa chỉ mới) là `&=`, không phải `<now>`; `<now>` chỉ thay nội dung trong ô | `NOW.md`, `FUNC.md` | IV.6, V.1 |
| Tham số typed `int~v` là bản sao vào biến phụ ở địa chỉ khác (cần `<return>` + gán ở nơi gọi); tham số `$v` không kèm kiểu, buộc thẳng ô của đối số — đối số không phải lvalue là `TypeError` | `FUNC.md` | V.1 |
| Vòng while dùng đủ thẻ `<for.f.while>` bên trong vùng `@loop(<điều kiện>)`; thẻ cụt `<for.f>` là lỗi cú pháp compile-time | `LOOP.md` | VI.2, II.2.1 |
| Rẽ nhánh: chỉ nhánh thỏa mãn đầu tiên chạy, các điều kiện sau không được đánh giá; `&&`/`%%` short-circuit ở bản đích | `IFELSE.md` | VI.1 |
| `<catch>` khớp theo tên chính xác, không phân cấp, không catch-all; tên lỗi phải có trong danh mục của `STDERR.md` | `CATCH.md` (cơ chế), `STDERR.md` (danh mục) | IX |
| Ba miền bộ nhớ (compiler / chương trình đang chạy / native module) không dùng chung allocator mặc định; object sống trong kho ô runtime dưới đúng một ô sở hữu | `MEMORY-ko.md`, `ABI.md` | XVII.4.3 |
| Thiết kế đích (native AOT, không VM/interpreter) là chuẩn trong SPEC/detail; hiện trạng `src/` chỉ ghi ở mục "Hàm trong src" và Phần XI | `SPECIFICATION.md`, `file-organization.md` | XI, XVI, XVII |

## 6. Checklist khi sửa SPEC

1. Xác định file chủ của khái niệm (mục 4 và 5); sửa định nghĩa ở đó trước, các file còn lại chỉ cập nhật chỗ tham chiếu.
2. Quét toàn bộ `documentation/` (cả VI lẫn EN) theo thuật ngữ/cú pháp cũ — kết quả phải về 0, trừ chỗ file chủ đang mô tả dạng cũ là lỗi.
3. Tên lỗi mới: đăng ký mã trong `STDERR.md` trước, rồi mới dùng trong ví dụ `<catch>`.
4. Kiểm tra liên kết chéo: số phần SPEC được trích có thật, file detail được nhắc có tồn tại; giữ parity heading/khối mã giữa VI và EN.
5. Ví dụ mới phải dùng dạng thẻ đầy đủ và nhất quán với file chủ; logic ví dụ (ví dụ thay biến bằng `&=`) phải đúng ý đồ, không chỉ đúng cú pháp.
6. Cập nhật file này nếu có thêm file chủ, chuyển quyền sở hữu, hoặc thêm bất biến toàn hệ thống; không thêm ngữ nghĩa mới vào đây.

---