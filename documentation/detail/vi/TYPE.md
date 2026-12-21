# Kiểu dữ liệu - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần III (Hệ thống kiểu dữ liệu) và Phần XVII.4.2 (biểu diễn runtime). Mỗi kiểu dưới đây được mô tả theo cùng một mẫu: **Cú pháp cụ thể - Ví dụ - Logic toán học - Hàm trong src chịu trách nhiệm - Lỗi có thể xảy ra**. Tên hàm dẫn theo `src/` hiện tại trong repository; đường dẫn đích theo cây dự án ở `file-organization.md` (cột trong ngoặc). Tổ chức file chi tiết xem `file-organization.md`; riêng file này chỉ nói về kiểu dữ liệu.

## Sự tường minh của SPEC về kiểu

Các điểm mà SPEC chưa nêu rõ (giới hạn độ dài của chuỗi/bytes, thứ tự lặp qua dict, các phép toán riêng cho byte/bytes/thể hiện của lớp) được quyết định tường minh ngay trong mục của từng kiểu trong tệp này, vì đây là tài liệu thiết kế cho phần mềm chưa được cài đặt; mỗi điểm như vậy đều bắt đầu bằng nhãn đậm **Quyết định thiết kế**, để việc cài đặt và kiểm thử có thể đối chiếu theo đó.

## Kiểu `int`

### Cú pháp

- Khai báo: `int(<biểu thức số nguyên>)~<tên>` - phần trong ngoặc là biểu thức, không phải chỉ literal số.
- Gán lại: `<now>(<biểu thức>)~` không dùng; gán lại dùng `<now>(<biểu thức>)><tên>` như mọi biến.
- Số âm viết bằng toán tử một ngôi `-` phía trước (ví dụ `-5` trong biểu thức).
- Dùng làm chỉ số list/tuple/string (`<phần tử><1>`) và khóa dict nguyên (`dic{1}`).

### Ví dụ

```ko
int(100)~hp
int(7 / 2)~q              | q = 3 (chia cắt về không)
int(-7 / 2)~nq            | nq = -3
<now>(hp - 10)>hp         | hp = 90
```

### Logic toán học

- Miền giá trị: số nguyên có dấu 64 byte thực chất 64-bit, `-2^63 .. 2^63-1` (SPEC III.1).
- Phép toán hai ngôi cùng kiểu: `+`, `-`, `*` kiểm tra tràn (checked overflow); `/` là chia cắt về không (`@divTrunc`): `7/2=3`, `-7/2=-3`; `%` là phần dư theo dấu của số bị chia (`@rem`): `-7%2=-1`, `7%-2=1`.
- Thứ tự: `==`, `!=`, `<`, `>`, `<=`, `>=` chỉ so với `int` khác (strict typing, không ép sang `freal`).
- Truthiness (dùng trong điều kiện): đúng khi khác 0.
- Biểu diễn Zig: `i64`.

### Hàm trong src chịu trách nhiệm

- `src/value.zig`: `Value.add` (dòng 181, nhánh `.int` dùng `@addWithOverflow`), `Value.sub` (212), `Value.mul` (230), `Value.div` (248, `@divTrunc`), `Value.rem` (265, `@rem`), `Value.less` (278), `Value.greater` (296), `Value.lessOrEqual` (314), `Value.greaterOrEqual` (332), `Value.equals` (129), `Value.toBool` (113, nhánh `.int`), `Value.clone` (350), `Value.deinit` (20) -> đích: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateBinary` (128) và `binaryOp` (1147) điều phối mọi phép toán hai ngôi xuống các hàm trên -> đích: `src/backend/codegen.zig` (phát mã máy tương đương).
- `src/lexer.zig`: `tokenize` (373) phân loại literal số nguyên; `src/parser.zig`: `parseVarDecl` (433), `parsePrimaryExpr` (1258), `parseAdditiveExpr` (1246), `parseMultiplicativeExpr` (1250) -> đích: `src/frontend/`.

### Lỗi có thể xảy ra

- `OverflowError`: `+`, `-`, `*` tràn khỏi miền 64-bit (các nhánh `@addWithOverflow`/`@subWithOverflow`/`@mulWithOverflow` trong `value.zig`).
- `DivideByZero` (bắt ở `.ko` bằng `<catch>(`DivideByZeroError`)` - ánh xạ tên lỗi qua `zigErrorToKoType` ở `src/vm_value_ops.zig:1246`): chia hoặc dư cho 0.
- `TypeError`: toán/so sánh/trộn với kiểu khác (mọi nhánh `else` trong các hàm trên), gồm cả trộn `freal` và dùng `int` chưa gán (`null`).

## Kiểu `freal`

### Cú pháp

- Khai báo: `freal(<biểu thức số thực>)~<tên>`; literal thập phân có dấu chấm (ví dụ `3.14159`).
- Gán lại qua `<now>(<biểu thức>)><tên>` như mọi biến.

### Ví dụ

```ko
freal(3.14159)~pi
freal(7.0 / 2)~half       | half = 3.5
freal(1.5 + 2.25)~sum     | sum = 3.75
```

### Logic toán học

- Miền giá trị: số thực dấu phẩy động chính xác kép (SPEC III.1), biểu diễn Zig `f64` (gần đúng nhị phân của số thực toán học, không phải số thực chính xác vô hạn).
- `+`, `-`, `*`, `/` trên hai `freal`: kết quả `freal`; riêng `/` là chia thật (`a / b` trong code) nên chia cho 0.0 tạo vô cực/NaN theo IEEE, **không** phát `DivideByZero`.
- `%` **không** áp dụng cho `freal`: `Value.rem` chỉ có nhánh `.int`, nhánh còn lại trả `TypeError`.
- So sánh `==`, `!=`, `<`, `>`, `<=`, `>=` chỉ với `freal` khác, so sánh dấu phẩy động trực tiếp (không dung sai).
- Truthiness: đúng khi khác `0.0`.

### Hàm trong src chịu trách nhiệm

- `src/value.zig`: các nhánh `.freal` trong `Value.add` (181), `Value.sub` (212), `Value.mul` (230), `Value.div` (248), `Value.equals` (129), `Value.less` (278), `Value.greater` (296), `Value.lessOrEqual` (314), `Value.greaterOrEqual` (332), `Value.toBool` (113, nhánh `.freal`) -> đích: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateBinary` (128), `binaryOp` (1147) -> đích: `src/backend/codegen.zig`.
- `src/lexer.zig`: `tokenize` (373) phân loại literal thập phân; `src/parser.zig`: `parseVarDecl` (433), `parsePrimaryExpr` (1258) -> đích: `src/frontend/`.

### Lỗi có thể xảy ra

- `TypeError`: trộn với `int` hoặc kiểu khác trong phép toán/so sánh; dùng `%` với toán hạng `freal`.
- Không có `OverflowError`/`DivideByZero` cho `freal` (kết quả tràn/chia-không tạo giá trị IEEE đặc biệt thay vì lỗi).

## Kiểu `string`

### Cú pháp

- Khai báo: `string("<literal>")~<tên>` (literal trong ngoặc kép; escape xuống dòng viết `\n`).
- Nối chuỗi: `<chuỗi> + <chuỗi>` cho kết quả chuỗi mới.
- Truy cập ký tự: `<chuỗi><<chỉ số>>` (theo SPEC III.4, thuộc nhóm list/tuple/string).
- Tạo từ mã hóa: `bytes(<encode(\`UTF-8\`)>^("<text>"))~<tên>` (đây là `bytes`, xem mục `bytes`).

### Ví dụ

```ko
string("Phong\n")~name
string("Xin chào ")~greet
<now>(greet + name)>greet      | nối chuỗi bằng +
string(name<0>)~first          | first = "P" (phần tử tại chỉ số 0)
int(<len>^(name))~n            | độ dài chuỗi
```

### Logic toán học

- Miền giá trị: chuỗi ký tự UTF-8 - thực chất là dãy byte; nối chuỗi là phép cộng dãy (`a + b` thành dãy mới), có thứ tự trái-phải.
- `==`/`!=`: bằng nhau theo từng byte (`std.mem.eql`). **Quyết định thiết kế:** thứ tự `<`, `>`, `<=`, `>=` trên chuỗi so sánh theo từng byte không dấu từ trái sang phải (lexicographic); chuỗi ngắn hơn đứng trước nếu là tiền tố của chuỗi kia.
- Độ dài: `<len>` trên `string` trả về số **byte**.
- Truy cập `<i>`: phần tử tại vị trí byte `i` (0-based) trả về chuỗi 1 byte tại vị trí đó (nhánh `.string` của `evaluateIndexAccess` sao chép đúng 1 byte `s[i..i+1]`) - hệ quả là chỉ số đếm theo byte, ký tự UTF-8 nhiều byte bị cắt theo byte. SPEC chỉ nói "phần tử tại chỉ số i"; chi tiết theo byte là hành vi hiện tại trong code.
- Truthiness: đúng khi độ dài > 0 (chuỗi rỗng là falsy).
- Biểu diễn Zig: `[]const u8` có sở hữu (owned) qua allocator; `clone` sao chép nội dung, `deinit` giải phóng.

### Hàm trong src chịu trách nhiệm

- `src/value.zig`: `Value.add` (181, nhánh `.string` nối bằng `allocPrint "{s}{s}"`), `Value.equals` (129, nhánh `.string`), `Value.toBool` (113, nhánh `.string`), `Value.clone` (350), `Value.deinit` (20), `Value.print` (63) và `Value.format` (54) -> đích: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `unescape` (39, xử lý escape như `\n` trong literal), `evaluateLiteral` (68, dựng giá trị chuỗi), `evaluateIndexAccess` (971, nhánh `.string`), `applyIndexChain` (342, truy cập lồng nhau), `printInterpolated` (469) và `printInterpolatedSegment` (154) cho nội suy trong `<printf>`, `evaluateSystemTag` (1050) xử lý `<encode>`/`<len>` -> đích: `src/runtime/interpolation.zig`, `src/runtime/builtins.zig`, `src/backend/codegen.zig`.
- `src/lexer.zig`: `tokenize` (373) phân loại literal chuỗi; `src/parser.zig`: `parseVarDecl` (433), `parsePrimaryExpr` (1258), `parseEncodingOpStmt` (857), `parseLenOpStmt` (870) -> đích: `src/frontend/`.

### Lỗi có thể xảy ra

- `IndexError`: truy cập `<i>` với `i` ngoài phạm vi (nhánh `.string` của `evaluateIndexAccess` raise `IndexError`).
- `TypeError`: chỉ số không phải `int`; nối `string` với kiểu khác; truy cập chỉ mục trên giá trị không thuộc list/tuple/string/dict; dùng chuỗi chưa gán (`null`).

## Kiểu `booling`

### Cú pháp

- Khai báo: `booling(\True\)~<tên>` hoặc `booling(\False\)~<tên>` (literal đúng/sai bọc trong dấu gạch chéo ngược).
- Logic: `&&` là AND, `%%` là OR (SPEC II.4); không có toán tử NOT riêng trong bảng toán tử của SPEC.
- Dùng trực tiếp trong điều kiện `<if>`/`<elif>` và qua truthiness của các kiểu khác.

### Ví dụ

```ko
booling(\True\)~active
booling(\False\)~done
<if>(active && hp > 0) [ <printf>^("active\n") ]
```

### Logic toán học

- Miền giá trị: đúng hai phần tử {True, False} (SPEC III.1); biểu diễn Zig `bool`.
- `&&` là AND logic, `%%` là OR logic trên hai toán hạng đưa về bool; `==`/`!=` so sánh đúng/sai cùng kiểu.
- Truthiness của `booling` là chính nó; của các kiểu khác theo `toBool`: `int` khác 0, `freal` khác 0.0, `string`/`bytes`/`list` không rỗng, `dict` count > 0, `byte` khác 0, `null`/`none` là false.

### Hàm trong src chịu trách nhiệm

- `src/value.zig`: `Value.toBool` (113, nhánh `.booling` trả trực tiếp), `Value.equals` (129, nhánh `.booling`) -> đích: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateBinary` (128) xử lý `&&`/`%%` cho điều kiện -> đích: `src/backend/codegen.zig`.
- `src/lexer.zig`: `tokenize` (373) nhận literal `\True\`/`\False\` thành token booling; `src/parser.zig`: `parseAndExpr` (1207), `parseOrExpr` (1203), `parseVarDecl` (433) -> đích: `src/frontend/`.

### Lỗi có thể xảy ra

- `TypeError`: phép số học (`+`, `-`, `*`, `/`, `%`) trên `booling` (không có nhánh `.booling` trong `add`/`sub`/`mul`/`div`/`rem`); so sánh khác kiểu; truthiness của giá trị không có nhánh trong `toBool` (hàm/class instance).

## Kiểu `byte`

### Cú pháp

- Khai báo: `byte("<k)>"\u2026)~<tên>` theo dạng mẫu `byte("A")~b_val` trong SPEC III.1 (một đơn vị dữ liệu nhị phân).
- **Quyết định thiết kế:** ngoài `byte("<ký tự>")`, dạng `byte(<int>)` cũng hợp lệ khi giá trị nằm trong 0..255; ngoài khoảng này là `OverflowError`. Chuyển đổi giữa `byte` và `int` chỉ qua khai báo tường minh `int(<byte>)~x` / `byte(<int>)~x` - không ép ngầm.

### Ví dụ

```ko
byte("A")~b_val        | một byte, giá trị của ký tự 'A' là 65
booling(b_val != 0)~nz   | byte khác 0
```

### Logic toán học

- Miền giá trị: một byte, tức số nguyên không dấu 0..255; biểu diễn Zig `u8` (SPEC XVII.4.2).
- `==`/`!=` với `byte` khác: bằng nhau theo giá trị. **Quyết định thiết kế:** thứ tự `<`, `>`, `<=`, `>=` giữa hai `byte` so theo giá trị 0..255. Truthiness: đúng khi khác 0.
- Phép số học trên `byte`: **Quyết định thiết kế** - `byte` là số nguyên không dấu 8-bit: `+`, `-`, `*`, `/`, `%` giữa hai `byte` cho kết quả `byte`, kiểm tra kết quả phải nằm trong 0..255 (ngoài khoảng gây `OverflowError`); `/` cắt về không, `%` là phần dư, chia/dư cho `byte(0)` gây `DivideByZero`. Code hiện tại chưa có nhánh `.byte` trong các hàm này - phải bổ sung khi cài đặt.

### Hàm trong src chịu trách nhiệm

- `src/value.zig`: nhánh `.byte` trong `Value.equals` (129) và `Value.toBool` (113); `Value.clone` (350)/`Value.deinit` (20) xử lý sao chép/giải phóng -> đích: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateLiteral` (68) dựng giá trị `byte` từ literal -> đích: `src/backend/codegen.zig`.
- `src/lexer.zig`: `tokenize` (373); `src/parser.zig`: `parseVarDecl` (433), `parsePrimaryExpr` (1258) -> đích: `src/frontend/`.

### Lỗi có thể xảy ra

- `TypeError`: phép số học trên `byte`; so sánh/trộn với kiểu khác (kể cả `int` - strict typing, không ép ngầm dù cùng bản chất số).
- `OverflowError`: `byte(<int>)` với int ngoài 0..255, hoặc phép số học trên `byte` cho kết quả ngoài 0..255.
- `DivideByZero` (bắt bằng `<catch>(`DivideByZeroError`)`): chia/dư cho `byte(0)`.

## Kiểu `bytes`

### Cú pháp

- Cấp phát theo kích thước: `bytes(<n>)~<tên>` trong đó n là số byte muốn cấp (ví dụ `bytes(16)~empty_buf`).
- Tạo từ chuỗi đã mã hóa: `bytes(<encode(\`UTF-8\`)>^("<text>"))~<tên>`.
- Độ dài lấy bằng `int(<len>^(<bytes>))~<tên>`; giải phóng ô nhớ bằng `<memory>dete(<tên>)` trên biến giữ `bytes` theo SPEC IV.5.

### Ví dụ

```ko
bytes(16)~empty_buf
bytes(<encode(`UTF-8`)>^("Xin chào .ko\n"))~encoded_data
int(<len>^(encoded_data))~n
bytes(<encode(`ASCII`)>^("Hello"))~asc_bytes
```

### Logic toán học

- Miền giá trị: dãy byte có thứ tự độ dài n; `bytes(n)` tạo vùng đệm n byte trống, `bytes(<encode(...)>)` tạo vùng đệm chứa đúng các byte đã mã hóa của chuỗi nguồn.
- Truthiness: đúng khi độ dài > 0.
- **Quyết định thiết kế** phép toán trên `bytes`: `==`/`!=` so sánh từng byte (độ dài khác nhau thì không bằng); `+` nối hai `bytes` thành `bytes` mới; truy cập `buf<i>` (0-based theo byte) cho kết quả `byte` tại vị trí i. `-`/`*`/`/`/`%` và so sánh thứ tự trên `bytes` không hỗ trợ (`TypeError`). Code hiện tại chưa có các nhánh này trong `value.zig`/`evaluateIndexAccess` - phải bổ sung khi cài đặt.
- Biểu diễn Zig: `[]u8` có sở hữu qua allocator.

### Hàm trong src chịu trách nhiệm

- `src/value.zig`: `Value.toBool` (113, nhánh `.bytes`), `Value.clone` (350) và `Value.deinit` (20) cho sao chép/giải phóng vùng đệm -> đích: `src/core/value.zig`, `src/core/arena.zig`.
- `src/vm.zig`: nhánh khai báo `bytes(...)` khi xử lý var_decl (cấp phát n byte cho biểu thức `int`, sao chép nội dung cho chuỗi/mã hóa) -> đích: `src/backend/codegen.zig`, `src/runtime/builtins.zig`.
- `src/vm_value_ops.zig`: `evaluateSystemTag` (1050) xử lý `<encode>` sinh dữ liệu cho `bytes(...)` và `<len>` đo độ dài; `evaluateLiteral` (68) -> đích: `src/runtime/builtins.zig`.
- `src/parser.zig`: `parseVarDecl` (433), `parseEncodingOpStmt` (857), `parseLenOpStmt` (870), `parseMemoryOpStmt` (818) -> đích: `src/frontend/`.

### Lỗi có thể xảy ra

- `TypeError`: `-`/`*`/`/`/`%` và so sánh thứ tự trên `bytes`; trộn `bytes` với kiểu khác trong phép toán; `<len>` trên kiểu không hỗ trợ; chỉ số truy cập không phải `int`.
- `IndexError`: truy cập `buf<i>` với i ngoài phạm vi 0..len-1.
- Lưu ý hiện trạng code: `equals` và `evaluateIndexAccess` hiện tại chưa có nhánh `.bytes` nên đang trả `TypeError` cho cả `==` và truy cập chỉ mục - phải bổ sung theo quyết định ở trên khi cài đặt.
- `RangeError` (**lỗi mới định nghĩa trong tài liệu này**, bắt bằng `<catch>(`RangeError`)`): `bytes(n)` khi n là `int` âm. n không phải `int` gây `TypeError`. Hết bộ nhớ khi cấp phát là lỗi runtime `OutOfMemory` (ánh xạ qua `zigErrorToKoType` ở `src/vm_value_ops.zig:1246`). `string`/`bytes` không có giới hạn độ dài tối đa trong ngôn ngữ ngoài giới hạn bộ nhớ vật lý.

## Kiểu Tuple / List

### Cú pháp

- Khai báo tuple/danh sách: `(<phần tử>, <phần tử>, ... )~<tên>`; phần tử là biểu thức, có thể lồng danh sách con: `(1('a', 'b'))~list`.
- Truy cập phần tử: `<biến><<chỉ số nguyên>>`, lồng nhau viết chuỗi chỉ số: `matrix<1<0>>`. Chỉ số là biểu thức `int` (được biến động, SPEC III.4).
- Nối hai dãy: `<a> + <b>` cho dãy mới. Độ dài: `int(<len>^(<biến>))~n`.
- Lát cắt: `<biến><<start>:<end>:<step>>` cho view dùng chung backing với dãy gốc, khai báo `int(<biến><start:end:step>)~<tên>` (chi tiết ở `LIST.md`).
- Không có cú pháp gán từng phần tử (`a<0> = ...` không tồn tại) - thay đổi cả biến bằng `<now>(<giá trị mới>)><tên>`.

### Ví dụ

```ko
(1, 2, 3)~a
int(a<0>)~first                 | first = 1
((1, 2), (3, 4))~matrix
int(matrix<1<0>>)~cell          | cell = 3
()~merged
<now>((1, 2) + (3, 4))>merged   | merged = [1, 2, 3, 4] (nối dãy bằng +)
int(<len>^(merged))~mlen        | mlen = 4
int(<len>^(a))~count            | count = 3
```

### Logic toán học

- Miền giá trị: dãy hữu hạn có thứ tự các giá trị `.ko` bất kỳ (kể cả lồng nhau); độ dài `len` là số phần tử trực tiếp.
- Truy cập `<i>`: hàm chỉ số `i` thuộc `[0, len)`; ngoài khoảng (kể cả âm) là `IndexError`. Kết quả là **bản sao (clone)** của phần tử, không phải tham chiếu tới phần tử gốc. **Quyết định thiết kế:** lát cắt là ngoại lệ view duy nhất - kết quả dùng chung các ô phần tử với dãy gốc nên ghi qua lát cắt sửa dãy gốc (quy tắc đầy đủ ở `LIST.md`).
- Bằng nhau: hai dãy bằng nhau khi độ dài bằng nhau và mọi phần tử bằng nhau theo từng cặp (đệ quy). **Quyết định thiết kế:** tuple và list là cùng một miền dãy - `(1, 2) == (1, 2)` đúng dù một bên viết tuple một bên viết list, vì `equals` gộp nhánh `.tuple, .list`.
- Nối `+`: kết quả là dãy mới gồm toàn bộ phần tử của toán hạng trái rồi tới toán hạng phải; theo code hiện tại kết quả luôn gắn thẻ `.list`.
- Truthiness: đúng khi `len > 0` (dãy rỗng là falsy).

### Hàm trong src chịu trách nhiệm

- `src/value.zig`: `Value.add` (181, nhánh `.tuple, .list` nối dãy), `Value.equals` (129, nhánh `.tuple, .list` so sánh từng phần tử đệ quy), `Value.toBool` (113, nhánh `.tuple, .list`), `Value.clone` (350, sao chép sâu từng phần tử), `Value.deinit` (20) -> đích: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateLiteral` (68, dựng tuple/list từ literal), `evaluateIndexAccess` (971, nhánh `.tuple, .list`: clone phần tử hoặc raise `IndexError`), `applyIndexChain` (342, truy cập lồng `matrix<1<0>>`), `printInterpolatedSegment` (154, in truy cập chỉ mục trong `<printf>`) -> đích: `src/backend/codegen.zig`, `src/runtime/interpolation.zig`.
- `src/parser.zig`: `parsePrimaryExpr` (1258, literal tuple/list), `parseIndexAccessSuffix` (1266, hậu tố truy cập chỉ mục) -> đích: `src/frontend/parser.zig`, `src/frontend/ast.zig`.

### Lỗi có thể xảy ra

- `IndexError`: chỉ số ngoài `[0, len)` (kể cả âm theo SPEC III.4); biên lát cắt ngoài `[0, len]` hoặc `end < start`.
- `RangeError`: `step` của lát cắt nhỏ hơn 1.
- `TypeError`: chỉ số không phải `int`; nối/so sánh dãy với kiểu khác; so sánh hai dãy có phần tử khác kiểu ở cùng vị trí (lỗi lan truyền từ `equals` đệ quy); truy cập chỉ mục trên giá trị không phải list/tuple/string/dict.

## Kiểu Dict

### Cú pháp

- Khai báo: `(<khóa>{<giá trị>}, <khóa>{<giá trị>}, ... )~<tên>` - mỗi mục là khóa trong ngoặc nhọn theo sau là giá trị trong ngoặc nhọn của mục, ví dụ `(1{'a'}, 2{'b'})~dic`.
- Truy cập: `<biến>{<khóa>}`; khóa là biểu thức chuỗi hoặc nguyên. Truy cập lồng: `table{'users'}{'name'}`, `records<0>{'id'}`.
- Dạng rút gọn `dic{1{'a'}}` là legacy; dạng chuẩn là `dic{1}` (SPEC III.4).

### Ví dụ

```ko
(1{'a'}, 2{'b'})~dic
string(dic{1})~va               | va = "a"
dic{3}                          | KeyError (khóa 3 không tồn tại)
('hp'{100})~stats
int(stats{'hp'})~hp             | hp = 100
```

### Logic toán học

- Miền giá trị: ánh xạ hữu hạn từ khóa sang giá trị (hàm từng phần - khóa không có trong dict thì không có giá trị, truy cập là `KeyError`).
- Khóa hợp lệ: **Quyết định thiết kế:** chỉ `string` và `int` (khớp nhánh `.dict` của `evaluateIndexAccess` hiện tại); khóa kiểu khác là `TypeError`. Kiểu khóa phải khớp kiểu khóa đã khai báo của dict (SPEC III.4).
- Khóa trùng khi khai báo: **Quyết định thiết kế:** mục xuất hiện sau ghi đè giá trị của khóa, giữ nguyên vị trí của lần xuất hiện đầu.
- Thứ tự duyệt/in: **Quyết định thiết kế:** theo thứ tự chèn (insertion order). Hiện tại dict lưu bằng `StringHashMap` nên thứ tự in theo hash - khi cài đặt đích cần ghi kèm thứ tự chèn để in/duyệt ổn định.
- Bằng nhau: hai dict bằng nhau khi cùng số khóa và mỗi khóa có giá trị bằng nhau (không phụ thuộc thứ tự chèn) - nhánh `.dict` của `equals`.
- Truthiness: đúng khi `count > 0`. Phép số học/`+` trên dict: không hỗ trợ (`TypeError`).

### Hàm trong src chịu trách nhiệm

- `src/value.zig`: `Value.equals` (129, nhánh `.dict`), `Value.toBool` (113, nhánh `.dict`: `count() > 0`), `Value.clone` (350), `Value.deinit` (20), `Value.print` (63; nhánh dict in từng khóa-giá trị bằng `printAllowNull`) -> đích: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateLiteral` (68, nạp các mục `DictEntry` vào `StringHashMap`), `evaluateIndexAccess` (971, nhánh `.dict`: chuyển khóa `int` thành chuỗi thập phân để tra, clone giá trị hoặc raise `KeyError`), `applyIndexChain` (342, truy cập lồng) -> đích: `src/backend/codegen.zig`.
- `src/parser.zig`: `parsePrimaryExpr` (1258, literal dict), `parseIndexAccessSuffix` (1266) -> đích: `src/frontend/parser.zig`, `src/frontend/ast.zig` (kiểu `DictEntry`).

### Lỗi có thể xảy ra

- `KeyError`: truy cập khóa không tồn tại.
- `TypeError`: khóa không phải `string`/`int`; khóa sai kiểu so với dict đã khai báo; phép số học trên dict; so sánh dict với kiểu khác.

## Kiểu `null`

### Cú pháp

- Khai báo chưa gán: `()~<tên>` (không có biểu thức trong ngoặc).
- Gán giá trị lần đầu: `<now>(<giá trị>)><tên>`; chuyển thành `none`: `<enone>^(<tên>)` - `<now>(none)><tên>` là đường sai trong mọi trường hợp, kể cả khi biến đang là `null` (xem dưới đây).

### Ví dụ

```ko
()~var
<now>(100)>var        | var = 100 (int)
()~maybe
<enone>^(maybe)     | maybe trở thành none (bất biến từ đây)
```

### Logic toán học

- `null` là trạng thái **chưa định trị** (bottom), không phải một giá trị dùng được: nó không tham gia được phép toán nào - không so sánh (`==`, `!=`, `<`, `>`), không số học, không in như giá trị, không truyền vào hàm (SPEC III.3).
- Chuyển đổi trạng thái (máy trạng thái): `null --<now>(value)--> giá trị có kiểu`; `null --<enone>^(var)--> none`; từ một giá trị đã có, `<enone>^(var)` cũng chuyển thẳng thành `none`. Không có đường quay lại `null`.
- **Đường sai:** `<now>(none)>var` phát sinh `TypeError` và để biến ở trạng thái `null` - kể cả khi biến đang là `null`, đường này vẫn lỗi, không dùng để chuyển sang `none`.
- Nếu biến còn `null` tới cuối chương trình: lỗi `Null Unassigned`.
- Biểu diễn Zig: optional rỗng. Ngoại lệ nội bộ: `toBool` của `null` là false khi rẽ nhánh điều khiển, nhưng đọc biến `null` chưa gán đã phát lỗi trước khi tới được `toBool` (xem hàm trách nhiệm).

### Hàm trong src chịu trách nhiệm

- `src/vm_value_ops.zig`: `evaluateIdentifier` (100, đọc biến đang `null` thì ném `TypeError`), `evaluateNow` (1140, thực thi `<now>` gán giá trị), `evaluateExpression` (22) -> đích: `src/backend/codegen.zig` (phát kiểm tra khi dùng biến), `src/runtime/builtins.zig` (gồm handler `<enone>` mới).
- `src/value.zig`: `Value.format` (54, in `null` trả `error.TypeError` ở dòng 64), `Value.print` (63), `Value.printAllowNull` (70, chỉ dùng khi in phần tử bên trong container), `Value.toBool` (113, nhánh `.null` = false), `Value.equals` (129, `null` rơi vào nhánh `else` -> `TypeError` kể cả `null == null`) -> đích: `src/core/value.zig`.
- `src/parser.zig`: `parseVarDecl` (433, dạng `()~<tên>`), `parseNowStmt` (807) -> đích: `src/frontend/parser.zig`.

### Lỗi có thể xảy ra

- `TypeError` (hoặc `UnassignedError`): dùng biến `null` chưa gán trong bất kỳ thao tác nào - đọc biến, in, truyền hàm, so sánh, tính toán.
- `Null Unassigned`: biến vẫn `null` khi chương trình kết thúc. **Quyết định thiết kế:** bản đích phát kiểm tra này tại điểm rời khỏi khối chứa khai báo (và tại điểm kết thúc main) cho mọi biến còn `null`.

## Kiểu `none`

### Cú pháp

- Khai báo trực tiếp: `none~<tên>`.
- Chuyển thành `none`: `<enone>^(<tên>)` - áp dụng trên biến đang `null` hoặc đang giữ giá trị.

### Ví dụ

```ko
none~a
<if>(a == none) [ <printf>^("a is none\n") ]   | đúng
()~b
<enone>^(b)                                    | b trở thành none
```

### Logic toán học

- `none` là đơn tử bất biến: miền giá trị chỉ có đúng một phần tử (Zig `void`/sentinel).
- Bằng nhau: `none == none` là đúng; `none == <giá trị khác>` là sai - **không** phát lỗi (nhánh `.none` riêng trong `equals`). `none == null` theo nhánh này cũng là sai, nhưng đọc biến `null` để so sánh đã phát `TypeError` trước (xem mục `null`).
- Không có phép số học, không có so sánh thứ tự trên `none`. Truthiness: false.
- Bất biến: **Quyết định thiết kế:** chuyển thành `none` chỉ qua `<enone>^(<tên>)`; sau khi đã là `none`, mọi phép gán thêm (kể cả `<enone>` lần nữa) đều là `TypeError`.

### Hàm trong src chịu trách nhiệm

- `src/value.zig`: `Value.equals` (129, nhánh `.none`), `Value.toBool` (113, nhánh `.none` = false), `Value.clone` (350), `Value.deinit` (20) -> đích: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateNow` (1140, thực thi `<now>` gán giá trị), `evaluateIdentifier` (100); `<enone>` là system tag mới chưa có handler trong `src/` hiện tại - thêm nhánh xử lý trong `evaluateSystemTag` (1050) -> đích: `src/runtime/builtins.zig`.
- `src/semantic/type_checker.zig` (đích): kiểm tra tĩnh tính bất biến của `none` - bản hiện tại chưa có file này, quy tắc nằm rải trong `evaluateNow`.
- `src/parser.zig`: `parseVarDecl` (433), `parsePrimaryExpr` (1258) -> đích: `src/frontend/parser.zig`.

### Lỗi có thể xảy ra

- `TypeError`: gán lại vào biến `none`; phép số học hoặc so sánh thứ tự trên `none`; dùng `<now>(none)>var` để chuyển đổi - kể cả khi biến đang là `null` đường này vẫn phát `TypeError` và để biến ở trạng thái `null`.
- So sánh bằng nhau không bao giờ lỗi: kết quả luôn là đúng/sai theo bảng ở trên.

## Class instance (đối tượng lớp)

### Cú pháp

- Khai báo lớp: `<Tên> !class [ @private [ <thành viên> ] ]` (SPEC Phần VIII); thành viên gồm trường dữ liệu khai báo như biến thường và phương thức khai báo như hàm.
- Khởi tạo: `~<TênLớp>~<tên instance>` (ví dụ `~Monster~m1`) hoặc khai báo kèm ép kiểu như `~Hero~p1` trong chương trình mẫu.
- Truy cập trường/phương thức: `$<instance>~<tên>`; gọi phương thức: `$<instance>~<tên>(<đối số>)`; kết quả thường ép kiểu khi gán: `int($m1~take_damage())~remaining_hp`.

### Ví dụ

```ko
Monster !class [
    @private [
        string("Dragon")~name
        int(100)~hp
        take_damage() [
            int(15)~damage
            <now>(hp - damage)>hp
            <return>(hp)
        ]
    ]
]
~Monster~m1
int($m1~take_damage())~remaining_hp   | 85
```

### Logic toán học

- Instance là cặp gồm định nghĩa lớp + một scope riêng chứa giá trị trường hiện tại; phương thức chạy trong scope đó (đọc/ghi trường qua `<now>`) và nhấn chìm biến ngoài qua chuỗi scope cha.
- Bằng nhau: **Quyết định thiết kế:** `$a == $b` so theo danh tính đối tượng (cùng một instance vừa tạo hoặc cùng một biến) - bản sao do `clone` tạo ra là instance khác nên không bằng; so sánh thứ tự trên instance là `TypeError`. (Hiện tại `equals` chưa có nhánh `.class_instance` nên trả `TypeError` - phải bổ sung nhánh danh tính khi cài đặt đích.)
- Truthiness: **Quyết định thiết kế:** instance tồn tại là true (hiện tại `toBool` chưa có nhánh này, trả `TypeError` - bổ sung khi cài đặt).

### Hàm trong src chịu trách nhiệm

- `src/value.zig`: `ClassInstance.deinit` (449), `Value.clone` (350, sao chép sâu instance gồm trường), `Value.print` (63, in dạng `<{tên lớp} instance>`), `ClassDef.deinit` (522), `Scope` (478-488) -> đích: `src/core/value.zig`, `src/semantic/symbol_table.zig`.
- `src/vm_value_ops.zig`: `instantiateClassByName` (519, tạo instance), `evaluateCall` (691, nhánh class instance: gọi phương thức), `callUserFunction` (543) và `callUserFunctionValues` (617) thực thi thân phương thức với instance làm ngữ cảnh, `evaluateMemberAccess` (935, truy cập trường/phương thức không gọi như `$g~Show`) -> đích: `src/backend/codegen.zig`, `src/runtime/dispatch.zig`.
- `src/parser.zig`: `parseClassDecl` (729), `parseClassInstantiation` (375), `parseBlock` (395) -> đích: `src/frontend/parser.zig`, `src/semantic/resolver.zig`.

### Lỗi có thể xảy ra

- `MemberError`: truy cập trường hoặc gọi phương thức không tồn tại trên instance ("Member not found" ở `evaluateMemberAccess`, "Method not found" ở `evaluateCall` trong `src/vm_value_ops.zig`); bắt bằng `<catch>(`MemberError`)`.
- `CallError`: gọi một giá trị không phải hàm/phương thức ("Cannot call non-function", "Cannot call method on non-object" trong `evaluateCall`).
- `ArgumentError`: sai số lượng đối số so với khai báo (kể cả gọi phương thức).

## Kiểm tra kiểu `type()` (không phải kiểu, là phép introspection)

### Cú pháp

- `type(<giá trị>)`: vừa in tên kiểu runtime vừa trả về chuỗi tên kiểu đó, nên dùng được cả dạng đứng riêng và gán vào biến (khớp ví dụ SPEC III.5: `type(123)~a` rồi `<printf>^(a)` in `int`).

### Ví dụ

```ko
type("Hello")            | in: string
type(123)~a
<printf>^(a)              | in: int
```

### Logic toán học

- `type` là ánh xạ từ giá trị sang tên kiểu của nó theo thẻ của tagged union `Value`: `int`->`int`, `freal`->`freal`, `string`->`string`, `booling`->`booling`, `byte`->`byte`, `bytes`->`bytes`, tuple->`tuple`, list->`list`, dict->`dict`, none->`none`; không có ép kiểu trong phép này.
- **Quyết định thiết kế:** `type()` trên biến `null` chưa gán phát `TypeError` như mọi lần đọc biến, không in `null`.

### Hàm trong src chịu trách nhiệm

- `src/vm_value_ops.zig`: `valueTypeName` (1031, ánh xạ thẻ `Value` sang chuỗi tên kiểu), `evaluateCall` (691, nhánh gọi `type()`), `callBuiltin` (1155, builtin `type`) -> đích: `src/runtime/builtins.zig` (dùng chung cho AST walker, system tag `<type>` và builtin).

### Lỗi có thể xảy ra

- `TypeError`: `type()` trên biến `null` chưa gán (quyết định thiết kế ở trên).
- Thiếu đối số là lỗi cú pháp ở `src/parser.zig` (`parsePrimaryExpr`/`parseExpression`).

## Bảng đối chiếu lỗi theo kiểu (tổng kết)

| Lỗi | Kích hoạt bởi | Nơi phát sinh chính |
|-----|---------------|---------------------|
| `OverflowError` | `int` tràn khi `+`/`-`/`*`; `byte` ngoài 0..255 | `src/value.zig` (`add`/`sub`/`mul`, nhánh `.int`) |
| `DivideByZero` (bắt bằng `<catch>(`DivideByZeroError`)`) | chia/dư `int` (và `byte`) cho 0 | `src/value.zig` (`div`/`rem`) |
| `TypeError` | trộn kiểu trong phép toán/so sánh; chỉ số sai kiểu; khóa dict sai kiểu; dùng `null` chưa gán; gán lại `none` | hầu hết nhánh `else` trong `src/value.zig` và `evaluateIndexAccess` |
| `IndexError` | chỉ số list/tuple/string/bytes ngoài phạm vi | `evaluateIndexAccess` (`src/vm_value_ops.zig:971`) |
| `KeyError` | khóa dict không tồn tại | `evaluateIndexAccess` nhánh `.dict` |
| `RangeError` (mới, tài liệu này) | `bytes(n)` với n âm | nhánh khai báo `bytes` trong xử lý var_decl / đích `backend/codegen.zig` |
| `MemberError`/`CallError`/`ArgumentError` | thiếu trường/phương thức; gọi giá trị không gọi được; sai số đối số | `evaluateMemberAccess` (935), `evaluateCall` (691) trong `src/vm_value_ops.zig` |
| `Null Unassigned` | biến còn `null` tới cuối chương trình | điểm kết thúc main/scope ở đích `backend/codegen.zig` |

## Đối chiếu nhanh khi đổi/thêm kiểu

- Đổi ngữ nghĩa một kiểu: sửa SPEC Phần III trước, rồi `src/value.zig` (đại số/biểu diễn), `src/vm_value_ops.zig` (`evaluateBinary`/`evaluateIndexAccess`/`evaluateLiteral`), `src/semantic/type_checker.zig` ở đích (kiểm tra tĩnh) và `backend/codegen.zig` (mã sinh ra); thêm test trong `testing/test_value.zig`, `testing/test_spec_new.zig`.
- Thêm kiểu mới: khai báo miền giá trị + cú pháp vào SPEC Phần III, thêm biến thể vào `Value` (`src/value.zig`), token/literal ở `src/lexer.zig`/`src/parser.zig`, quy tắc kiểu ở `semantic/type_checker.zig`, biểu diễn Zig vào SPEC XVII.4.2, và mục tương ứng trong file này theo đúng mẫu 5 phần - thiếu bước nào cũng coi là chưa hoàn thành.
