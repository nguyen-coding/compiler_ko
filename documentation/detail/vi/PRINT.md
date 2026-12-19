# In ấn và xuất dữ liệu (Print) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần IV. Đây là **thiết kế đích** cho hệ thống in của `.ko` (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**). File tổ chức tổng thể xem `file-organization.md`; hệ thống kiểu xem `TYPE.md`.

## Tổng quan

Hệ thống in gồm hai đường xuất văn bản chính, đều là **câu lệnh** (không phải biểu thức - không dùng được bên trong khai báo hay phép toán):

| Tag | Cú pháp | Xử lý escape | Nội suy `{...}` | Dùng khi nào |
|-----|---------|--------------|----------------|-------------|
| `<printf>` | `<printf>^("<template>")` | có | có | In thông điệp có lẫn biến, format chính |
| `<print>` | `<print>^(<biểu thức>)` hoặc `<print><kiểu>^(<biểu thức>)`, kèm hậu tố tùy chọn `f"n"`, `f"r"`, `f"t"`, `f"u"` | có: `\n`/`\r`/`\t`; `\u{...}` chỉ khi có `f"u"` | không | In một giá trị; hậu tố thêm ký tự điều khiển ở cuối (mục Hậu tố) |

- `<printf>` chỉ nhận đúng một đối số là chuỗi template trong ngoặc kép sau dấu `^`. Thiếu `^`, thiếu ngoặc hoặc thừa đối số là lỗi cú pháp lúc biên dịch.
- `<print>` nhận một biểu thức bất kỳ; dạng `<print><kiểu>^(...)` ép biểu thức sang `<kiểu>` đã ghi trước khi in. Chuỗi trong `<print>` **vẫn nhận escape** `\n`, `\r`, `\t`, `\\`, `\"` như `<printf>`; riêng `\u{...}` chỉ được xử lý khi có hậu tố `f"u"` (mục Hậu tố `f"..."` bên dưới).
- Cả hai tag ghi ra **stdout** và không có giá trị trả về.

### Ví dụ tối thiểu

```ko
<printf>^("Xin chào\n")
<print>string^("Xin chào")f"n"
<printf>^("Player HP: {hp}\n")
```

Kết quả lần lượt: `Xin chào` + xuống dòng (nhờ escape `\n` trong template); `Xin chào` + xuống dòng nhờ hậu tố `f"n"` (không cần `\n` trong chuỗi); `Player HP: <giá trị hp>` + xuống dòng.

## Escape trong `<printf>`

Cả `<printf>` lẫn `<print>` đều xử lý các escape thông thường dưới đây. Khác biệt: `<printf>` xử lý luôn `\u{...}`; `<print>` chỉ xử lý `\u{...}` khi có hậu tố `f"u"`, và `<print>` có thêm hậu tố `f"n"`/`f"r"`/`f"t"` để thêm ký tự điều khiển ở cuối đầu ra.

| Escape | Ý nghĩa |
|--------|---------|
| `\n` | Xuống dòng (ký tự LF, 0x0A) |
| `\t` | Tab (0x09) |
| `\r` | Quay đầu dòng (0x0D) |
| `\\` | Một dấu gạch chéo ngược |
| `\"` | Một dấu ngoặc kép (không kết thúc chuỗi) |
| `\{` | Một dấu `{` nguyên văn (không mở nội suy) |
| `\}` | Một dấu `}` nguyên văn |
| `\0` | Byte 0 (NUL) - chỉ có ý nghĩa khi đầu ra được đọc dạng nhị phân; trên terminal thường vô hình |
| `\u{XXXX}` | Ký tự Unicode theo mã codepoint hecxa, xuất ra UTF-8 (ví dụ `\u{1F600}`) | Trong `<print>`, escape này chỉ được xử lý khi câu lệnh có hậu tố `f"u"`; không có thì in nguyên văn.

**Quyết định thiết kế:** escape lạ (ví dụ `\q`) là lỗi cú pháp lúc biên dịch, không in nguyên văn. Chuỗi template chưa đóng ngoặc kép cũng là lỗi cú pháp.

## Hậu tố `f"..."` của `<print>`

Ngay sau dấu `)` đóng của biểu thức in, `<print>` nhận một hậu tố tùy chọn dạng `f"..."` gồm một hoặc nhiều ký tự điều khiển. Đây là điểm khác biệt chính của `<print>` so với `<printf>`: thay vì chỉ dựa vào escape viết trong chuỗi, `<print>` thêm ký tự điều khiển vào **cuối đầu ra của chính câu lệnh đó**.

| Hậu tố | Ký tự thêm vào cuối | Escape tương ứng |
|--------|---------------------|------------------|
| `f"n"` | Xuống dòng LF (0x0A) | `\n` |
| `f"r"` | Quay đầu dòng CR (0x0D) | `\r` |
| `f"t"` | Tab (0x09) | `\t` |
| `f"u"` | Không thêm ký tự; **bật xử lý `\u{XXXX}`** trong chuỗi của câu lệnh này | `\u{...}` |

- Kết hợp nhiều ký tự trong một hậu tố, áp dụng theo đúng thứ tự đã viết: `f"n"`, `f"nt"`, `f"nu"`, `f"nru"` đều hợp lệ.
- Không có hậu tố thì không thêm gì ở cuối ( `<print>` không tự xuống dòng như cảm giác của hàm `print` thông thường).
- Ký tự khác `n`/`r`/`t`/`u` trong hậu tố, hoặc đặt hậu tố sau `<printf>`, là lỗi cú pháp lúc biên dịch.
- Escape trong chuỗi vẫn hoạt động độc lập với hậu tố: `<print>string^("A\tB")f"n"` in `A` + TAB + `B` + LF.

### Ví dụ

```ko
<print>string^("Hello")f"n"          | Hello + LF
<print>string^("A\tB")f"n"           | A + TAB + B + LF
<print>string^("X\u{1F600}Y")f"nu"    | X + emoji + Y + LF
<print>^(msg)f"t"                      | nội dung msg + TAB, không xuống dòng
<print>^(msg)                           | nội dung msg, không thêm gì cuối
```


## Nội suy `{...}` trong `<printf>`

### Cú pháp gốc

- `{<biểu thức tên truy cập>}` thay bằng giá trị đã định dạng của biểu thức đó tại thời điểm chạy.
- Biểu thức trong nội suy gồm: tên biến, truy cập chỉ số lồng nhau (`{matrix<1<0>>}`, `{dic{'key'}}`, `{records<0>{'id'}}` - cùng cú pháp truy cập chỉ mục của SPEC III.4), và trường/phương thức của instance (`{$p1~name}`) - gọi phương thức không tham số trong nội suy cũng được phép nếu viết kèm `()` (`{$p1~get_hp()}`).
- String literal mẫu: dấu `{` đơn độc không đóng được là lỗi cú pháp; muốn in dấu ngoặc nhọn nguyên văn dùng `\{` / `\}`.

### Ví dụ

```ko
('Sword', 'Shield')~inventory
<printf>^("Món đầu: {inventory<0>}, điểm hp: {stats{'hp'}}\n")
<printf>^("Ký tự mở ngoặc: \{ \n")
```

### Logic thực thi

- Đánh giá biểu thức nội suy theo đúng một biểu thức `.ko` tại điểm in (đọc biến, truy cập chỉ mục, gọi phương thức không đối số nếu có `()`).
- Lỗi khi đánh giá (biến chưa gán `null`, thiếu khóa `KeyError`, vượt chỉ số `IndexError`) là lỗi runtime tại chính câu lệnh `<printf>` đó và bắt được bằng `<catch>` bao quanh theo scope (SPEC Phần IX) - không in một phần template rồi mới lỗi: toàn bộ template được dựng xong trong bộ đệm nội bộ rồi mới ghi ra một lượt (xem mục Đệm xuất).

## Mini-language định dạng `{expr:spec}`

**Quyết định thiết kế:** sau biểu thức có thể thêm `:spec` để điều khiển cách in giá trị đó. Cú pháp `spec`:

```text
spec ::= [[fill]align][width][.precision][type]
align ::= < | > | ^        (trái | phải | giữa)
type ::= d | x | X | b | f | e | s | q
```

- `width`: tổng số ký tự tối thiểu của kết quả; thiếu thì chèn `fill` (mặc định khoảng trắng) theo `align`; mặc định align là phải với số, trái với chuỗi. Giá trị dài hơn width thì không cắt.
- `precision`: với `freal` là số chữ số sau dấu chấm khi dùng `f`/`e`; mặc định theo quy tắc in mặc định ở mục `freal`. Với các kiểu khác, precision bị bỏ qua.
- `type`: ký tự chuyển đổi ở cuối spec; không ghi thì dùng định dạng mặc định của kiểu.

| Ký tự | Áp dụng cho | Ý nghĩa | Ví dụ `{v:spec}` -> kết quả |
|-------|-------------|---------|---------------------------|
| `d` | `int`, `byte` | Thập phân có dấu (byte in như số 0..255) | `v=255`, `{v:d}` -> `255`; `{v:05d}` -> `00255` |
| `x` / `X` | `int`, `byte`, `bytes` | Hex thường/hoa, không tiền tố `0x` | `v=255`, `{v:X}` -> `FF`; `bytes` in từng byte 2 ký tự hex nối nhau |
| `b` | `int`, `byte` | Nhị phân | `v=5`, `{v:b}` -> `101` |
| `f` | `freal` | Cố định precision số lẻ (mặc định 6), làm tròn nửa-chẵn (round-half-even) | `v=3.14159`, `{v:.2f}` -> `3.14` |
| `e` | `freal` | Khoa học (mantissa `d.ddd` + `e` + số mũ) | `v=12345.0`, `{v:.2e}` -> `1.23e4` |
| `s` | `string` | Nguyên văn | `{v:s}` -> chính chuỗi |
| `q` | `string` | Dạng trích dẫn: bọc ngoặc kép và escape các ký tự đặc biệt | `v` là `a"b` -> `"a\"b"` |

Spec không khớp kiểu (ví dụ `{chuỗi:d}`, `{int:f}`) là `TypeError` lúc chạy. Spec sai cú pháp (ký tự lạ, thiếu số) là lỗi cú pháp lúc biên dịch.

### Ví dụ

```ko
int(42)~n
freal(3.14159)~pi
<printf>^("n={n:05d} pi={pi:.2f} pi-e={pi:.2e} hex={n:X}\n")
| n=00042 pi=3.14 pi-e=3.14e0 hex=2A
<printf>^("|{n:^7d}|\n")
| |  42   | (căn giữa trong 7 ký tự)
```

## In từng kiểu nguyên thủy

### `int`

- Mặc định: thập phân có dấu, không phân tách hàng nghìn, không thêm `+` cho số dương. `-0` không tồn tại với `int`.
- `:x`/`:X` hecxa không dấu âm riêng: số âm in dấu `-` trước phần hecxa của giá trị tuyệt đối (ví dụ -255 với `:X` cho `-FF`).
- Lỗi: định dạng `f`/`e`/`s`/`q` trên `int` là `TypeError`.

### `freal`

- Mặc định: dạng thập phân ngắn nhất đọc-lại-đúng-giá-trị (round-trip ngắn nhất): `3.0` in `3`, `3.5` in `3.5`, `0.1` in `0.1`. Giá trị tuyệt đối rất lớn/nhỏ vẫn in đầy đủ chữ số thập phân, không tự chuyển sang ký hiệu khoa học ở dạng mặc định.
- Vô cực in `inf`/`-inf`, NaN in `nan` (không phân biệt dấu của NaN).
- `:f` cố định số lẻ theo precision (mặc định 6); `:e` dạng khoa học với một chữ số trước dấu chấm; làm tròn nửa-chẵn.
- Lỗi: `d`/`x`/`b` trên `freal` là `TypeError` (muốn phần nguyên thì chuyển tường minh bằng `int(...)`).

### `string`

- Mặc định: in nguyên văn các byte UTF-8 của chuỗi, không thêm ngoặc; escape trong literal đã được xử lý như mục Escape ở trên (`<print>` cần thêm `f"u"` nếu muốn xử lý `\u{...}`).
- `:q`: bọc ngoặc kép và escape `\n`, `\t`, `\r`, `\"`, `\\`; byte không in được (ngoài khoảng in 0x20..0x7E trừ các escape trên) xuất dạng `\xNN`.
- `<len>` đếm theo byte (xem TYPE.md) - width trong spec định dạng cũng đếm theo byte hiển thị thô, không đếm theo cột màn hình Unicode.

### `booling`

- In `True` hoặc `False` (chính là literal của kiểu khi bỏ dấu gạch chéo). Không có dạng số 1/0 mặc định; muốn 1/0 thì chuyển bằng biểu thức có điều kiện rồi in số.

### `byte` và `bytes`

- `byte`: mặc định in như `int` thập phân 0..255 (`:d`); `:x` in đúng 2 ký tự hex (`255` -> `FF`, `5` -> `05`).
- `bytes`: mặc định in dạng hex các byte nối nhau từng cặp hai ký tự thường, không dấu cách (ví dụ `DEADBEEF` viết thường `deadbeef`); `:X` cho chữ hoa. Độ dài lẻ không xảy ra vì mỗi byte luôn đủ 2 ký tự.

### Ví dụ tổng hợp nguyên thủy

```ko
booling(\True\)~ok
byte("A")~code
bytes(<encode(`UTF-8`)>^("Hi"))~data
<printf>^("ok={ok} code={code:d} hex={code:X} bytes={data:x}\n")
| ok=True code=65 hex=41 bytes=4869
```

## In container và giá trị đặc biệt

### Tuple / List

- Mặc định: `(phần tử1, phần tử2, ...)` - phần tử phân tách bằng `, `, mỗi phần tử định dạng đệ quy; danh sách rỗng in `()`; tuple và list in giống nhau (không phân biệt khi in).
- Phần tử `string` bên trong container in ở dạng trích dẫn (`:q`) để không nhập nhằng với tên biến; phần tử `bytes` in hex như mục trên; container lồng nhau in đệ quy theo cùng quy tắc.
- Lỗi trong lúc in một phần tử (phần tử `null` không phải lỗi ở đây - xem mục `null`) làm hỏng cả câu lệnh theo quy tắc nguyên tử ở mục Đệm xuất.

### Dict

- Mặc định: `{khóa1: giá trị1, khóa2: giá trị2}` theo **thứ tự chèn** của khóa (quyết định ở TYPE.md); dict rỗng in `{}`.
- Khóa và giá trị định dạng như phần tử container (string được trích dẫn).

### Ví dụ container

```ko
((1, 2), (3, 4))~matrix
('Sword', 'Shield')~inventory
(1{'a'}, 2{'b'})~dic
<printf>^("matrix={matrix} inv={inventory} dic={dic}\n")
| matrix=((1, 2), (3, 4)) inv=("Sword", "Shield") dic={1: "a", 2: "b"}
<printf>^("first={inventory<0>} hp-val={dic{2}}\n")
```

### `null` và `none`

- In trực tiếp một giá trị `null` (biến chưa gán, hoặc kết quả truy cập trả `null`) bằng `<printf>`/`<print>` là `TypeError` - cùng quy tắc với mọi thao tác khác trên `null` (TYPE.md).
- Phần tử `null` **bên trong** container đang được in thì in thành chữ `null` (không lỗi), vì container in bằng đường đệ quy có cho phép null lồng nhau.
- `none` in thành chữ `none` ở mọi vị trí (trực tiếp hoặc trong container).

### Class instance, function, error object

- Instance mặc định: `<{TênLớp} instance>` (ví dụ `<Monster instance>`), không in trường.
- **Quyết định thiết kế** - dạng debug `{instance:#}`: in `<{TênLớp} instance {trường1: giá trị1, ...}>` với trường theo thứ tự khai báo, giá trị định dạng như phần tử container.
- Giá trị hàm in `<function {tên}>`.
- Đối tượng lỗi (biến `error` trong `<catch>`, xem SPEC Phần IX) in `<Error {type}: {code}>`.

## Đệm xuất (buffering) và thứ tự ghi

**Quyết định thiết kế:** đầu ra của chương trình đã biên dịch đi qua một bộ đệm stdout của native runtime (`runtime/output.zig` đề xuất ở mục Trách nhiệm):

- Mỗi câu lệnh `<printf>`/`<print>` dựng toàn bộ kết quả vào một staging buffer riêng trước; chỉ khi dựng xong không lỗi mới ghi vào bộ đệm stdout trong **một lượt ghi nguyên tử** - lỗi giữa chừng (ví dụ `IndexError` ngay trong nội suy) không để lại nửa dòng trên stdout.
- Bộ đệm stdout có dung lượng 4096 byte; xả (flush) xảy ra khi: bộ đệm đầy; trước mỗi lần đọc `<input>` (để prompt hiện trước khi chờ nhập); khi stdout là terminal và vừa ghi ký tự xuống dòng; khi chương trình kết thúc bình thường; và ngay trước khi runtime ghi chẩn đoán lỗi ra stderr (để thứ tự log đúng).
- Chẩn đoán lỗi runtime đi ra **stderr** và không qua `<printf>`; ngôn ngữ không có tag in ra stderr trong thiết kế này.
- Ghi thất bại (ví dụ ống dẫn bị đóng phía đọc - broken pipe) phát lỗi runtime `IOError`; sau lỗi này mọi lần in tiếp theo cũng phát `IOError`.
- Đầu ra là byte UTF-8 nguyên văn của chuỗi; chuỗi chứa byte không hợp lệ UTF-8 vẫn in nguyên byte đó ở dạng mặc định (dạng `:q` mới escape). Chương trình đơn luồng: thứ tự các câu lệnh in là thứ tự ghi, không xen kẽ giữa chừng một câu lệnh.

## Lỗi có thể xảy ra khi in

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| Lỗi cú pháp | escape lạ, `{` chưa đóng, spec định dạng sai cú pháp, `<printf>` thiếu `^`/đối số, `<print>` thiếu biểu thức, hậu tố `f"..."` chứa ký tự khác n/r/t/u hoặc đặt hậu tố sau `<printf>` | biên dịch (không chạy mã) |
| `TypeError` | in trực tiếp `null`; spec không tương thích kiểu (`{int:f}`, `{string:d}`...); format container không hỗ trợ cho kiểu đó | runtime, bắt được bằng `<catch>` |
| `IndexError` | nội suy/truy cập `{v<i>}` với i ngoài phạm vi | runtime |
| `KeyError` | nội suy `{v{key}}` với khóa không tồn tại | runtime |
| `IOError` | ghi ra stdout thất bại (broken pipe...) | runtime |
| `OutOfMemory` | không cấp phát được staging buffer cho một câu lệnh in quá dài | runtime |

## Hàm/file chịu trách nhiệm (thiết kế đích)

| File đích | Trách nhiệm | Hàm/entrypoint thiết kế |
|-----------|-------------|-------------------------|
| `src/backend/codegen.zig` | Phân tích template lúc biên dịch: escape, lỗ nội suy, cú pháp `spec`; phát mã gọi format cho từng đoạn | `emitPrintf`, `emitPrint` |
| `src/runtime/format.zig` (**file mới đề xuất**) | Định dạng mọi giá trị theo `FormatSpec`; in đệ quy container; kiểm tra tương thích spec-kiểu | `formatValue(writer, allocator, value, spec)`, `parseFormatSpec(text)` |
| `src/runtime/output.zig` (**file mới đề xuất**) | Bộ đệm stdout 4096 byte, staging buffer nguyên tử theo câu lệnh, chính sách flush ở trên | `writeStaged`, `flushOutput` |
| `src/runtime/builtins.zig` | Handler của `<printf>`/`<print>` nối tới format/output; phối hợp flush trước `<input>` | `builtinPrintf`, `builtinPrint` |
| `src/core/value.zig` | Định dạng mặc định của từng biến thể `Value` làm nền cho `formatValue` (khi không có spec) | `Value.format` |

Ghi chú hiện trạng (không phải chuẩn đích): repo hiện tại in nội suy bằng `printInterpolated` trong `src/vm_value_ops.zig` - thiết kế ở file này thay thế đường đó bằng codegen + `runtime/format.zig` như trên.

## Ví dụ tổng hợp cuối chương trình

```ko
int(100)~hp
string("Phong")~name
('Sword', 'Shield')~inventory
(1{'a'}, 2{'b'})~dic
booling(\True\)~alive
<printf>^("=== {name} HP={hp:3d} alive={alive} ===\n")
<printf>^("inv[0]={inventory<0>:q} dic={dic:#}\n")
bytes(<encode(`UTF-8`)>^("OK"))~payload
int(<len>^(payload))~plen
<printf>^("bytes={payload:x} len={plen}\n")
<print>^(hp)f"n"
```

Kết quả kỳ vọng:

```text
=== Phong HP=100 alive=True ===
inv[0]="Sword" dic={1: "a", 2: "b"}
bytes=4f4b len=2
100
```

Trong ví dụ: `{name}` in chuỗi nguyên văn; `{hp:3d}` số nguyên canh phải rộng 3; `{alive}` in `True`; `{inventory<0>:q}` trích dẫn chuỗi; `{dic:#}` ở đây `#` không đổi cách in dict mặc định (dict vốn đã in dạng debug) - cờ `#` chỉ có tác dụng với class instance và số hecxa (thêm tiền tố `0x`/`0X`).

## Checklist kiểm thử hệ thống in

1. Mỗi escape ở bảng escape: đầu ra byte-chính-xác (đọc stdout dạng nhị phân, không qua terminal). Kiểm tra thêm hậu tố `f"n"`/`f"r"`/`f"t"`/`f"u"` của `<print>`.
2. Nội suy lồng nhau (`{matrix<1<0>>}`, `{records<0>{'id'}`) và lỗi `IndexError`/`KeyError` trong nội suy: không có nửa dòng nào lọt ra stdout (nguyên tử theo câu lệnh).
3. Mọi ký tự chuyển đổi `d/x/X/b/f/e/s/q` trên đúng kiểu của nó và `TypeError` khi lệch kiểu.
4. Container rỗng/lồng nhau, `null` lồng trong dict in thành `null`, in trực tiếp `null` là `TypeError`, `none` in thành `none`.
5. Flush trước `<input>` (prompt hiện trước khi chờ nhập) và flush cuối chương trình; broken pipe cho `IOError`.
