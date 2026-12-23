# Region_Type — Bản đồ chú thích vùng `@` trong .ko

File chi tiết đồng hành với `SPECIFICATION.md` Phần II.2.1 (chú thích loại vùng `@`) và `SPEC_INDEX.md` (bản đồ phân quyền giữa các file). File này lập chỉ mục toàn bộ dấu `@` xuất hiện trong SPEC: mỗi token có đúng một file chủ định nghĩa ngữ nghĩa, file này chỉ phân quyền, đối chiếu và chỉ ra chỗ token có thể bị dùng sai — không định nghĩa ngữ nghĩa mới. Khi một quy tắc dưới đây và file chủ của token đó khác nhau, file chủ thắng (quy tắc phân quyền ở `SPEC_INDEX.md` mục 2).

## 1. Tổng quan

### 1.1 Bảng tra nhanh

| Token | Dạng cú pháp | Đặt ở đâu | File chủ | SPEC |
|---|---|---|---|---|
| `@loop` | `@loop(<điều kiện>) { ... }` | Đầu một vùng lặp while; vùng chứa đúng một `<for.f.while>` | `LOOP.md` | II.2.1, VI.2 |
| `@also` | `<for.f.while>@also [ <thân> ]` | Hậu tố ngay sau thẻ `<for.f.while>`, trước khối thân `[ ]` | `LOOP.md` | II.2.1, VI.2 |
| `@private` | `@private [ <thành viên> ]` | Trong thân lớp (`<Tên> !class [ ... ]`) | `CLASS.md` | II.2.1, VIII |
| `@import` | `@import($<Module>)~<alias>` | Vị trí khai báo SECTION A, ngoài mọi khối thực thi | `IMPORT.md` | VII.1–VII.2 |
| `@girc` | `@girc(<T>[, <U>...])`, bound tùy chọn `@girc(<T>: <ràng buộc>)` | Ngay trước một khai báo hàm/phương thức | `GENERICS.md` | XV |

### 1.2 Bản chất chung của dấu `@`

Theo Phần II.2.1, `@` là **sigil chỉ vai trò vùng/loại**:

- `@` không phải tên biến: không đọc, không gán và không truyền `@<tên>` như một giá trị.
- `@` khai báo một block thuộc loại vùng hay thành viên nào — là **chú thích vai trò, không phải lưu trữ**; đặt thêm vai trò `@` mới cho vùng khác không làm thay đổi ý nghĩa cơ bản đã có.
- `@` không tự nó tạo một scope truy cập mới: vùng `@private` của lớp là vùng tổ chức khai báo chứ không phải ranh giới nhìn thấy thêm (`SCOPE.md`), và `@also` không đổi ngữ nghĩa thực thi (`LOOP.md`).
- Thứ tự thực thi cần tường minh thì dùng số thứ tự `{0}`, `{1}`, … theo Phần XIV của SPECIFICATION, không suy diễn từ `@`.

## 2. `@loop` — vùng điều kiện của vòng while

**Cú pháp** (ngữ pháp vùng while trong `LOOP.md`):

```text
while_stmt ::= "@loop(" expr ")" "{" "<for.f.while>" [ "@also" ] block "}"
block      ::= "[" stmt* "]"
```

**Ví dụ:**

```ko
@loop(hp > 0) {
<for.f.while>@also [
    <printf>^("Fighting...\n")
    <now>(hp - 10)>hp
]
}
```

**Logic thực thi:**

- Điều kiện nằm trong ngoặc của `@loop` và được đánh giá lại trước mỗi vòng, kể cả vòng đầu — điều kiện sai ngay từ đầu thì thân không chạy lần nào; đây là truthiness của biểu thức điều kiện theo `TYPE.md`.
- Vùng `@loop { ... }` chứa **đúng một** `<for.f.while>` (**quyết định thiết kế** ở `LOOP.md`); dạng while không khai báo biến vòng lặp riêng — biến được dùng trong điều kiện là biến có sẵn ở scope bao quanh, sửa bằng `<now>` trong thân.
- Đọc tên thẻ theo từng phần: `for` là dạng vòng lặp nền mang header khởi tạo/bước/cận ở dạng `<for>(~x=<đầu>(<bước>)&=<cuối>)`; `.f` là phần chọn biến thể vòng lặp; `.while` là biến thể con trong `f` **chỉ** dùng điều kiện đặt ở `@loop` để quyết định chạy tiếp hay dừng, không mang header khởi tạo/bước/cận riêng. Tên thẻ phải đầy đủ cả ba phần.
- Thân của vòng while luôn là khối `[ ]` bắt buộc, cùng quy tắc khối thân với vòng `<for>` có cận.

**Lỗi liên quan** (bảng lỗi ở `LOOP.md`):

- `<for.f.while>` đứng ngoài vùng `@loop`, thẻ cụt `<for.f>` thiếu `.while`, một vùng `@loop` chứa nhiều hơn một vòng while — đều là lỗi cú pháp lúc biên dịch (không chạy mã).
- Điều kiện while là giá trị không có truthiness (ví dụ hàm, đối tượng lỗi) — `TypeError` lúc chạy.

## 3. `@also` — hậu tố đánh dấu vùng tuần tự

**Cú pháp và vị trí:** hậu tố tùy chọn đặt ngay sau thẻ `<for.f.while>`, trước khối thân `[ ]`. Hai dạng sau đây có ngữ nghĩa giống hệt nhau:

```ko
@loop(hp > 0) {
<for.f.while>@also [
    <now>(hp - 10)>hp
]
}

@loop(hp > 0) {
<for.f.while> [
    <now>(hp - 10)>hp
]
}
```

**Logic:** `@also` đánh dấu vùng tuần tự của vòng while; có hay không `@also` thì thực thi vẫn tuần tự như nhau (**quyết định thiết kế** ở `LOOP.md`) — `@also` chỉ là chú thích vùng theo II.2.1 chứ không đổi ngữ nghĩa. `@also` cũng không phải cơ chế ép thứ tự thực thi: muốn thứ tự tường minh thì đánh số thứ tự `{0}`, `{1}`, … cho các câu lệnh theo Phần XIV.

## 4. `@private` — vùng thành viên của lớp

**Cú pháp:** trong thân lớp `<Tên> !class [ ... ]`, thành viên được khai báo bên trong một hoặc nhiều khối `@private [ ... ]`; các khối được gộp thành một tập thành viên duy nhất (**quyết định thiết kế** ở `CLASS.md`). Lớp khai báo thân rỗng `<Tên> !class [ ]` là hợp lệ — instance của nó chỉ mang danh tính lớp.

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
```

**Logic:**

- Vùng `@private` đánh dấu **thành viên đóng gói** của lớp: trường khai báo như biến thường `<kiểu>(<giá trị khởi tạo>)~<tên>`, phương thức khai báo đúng cú pháp hàm trong cùng khối.
- **Quyết định thiết kế:** `@private` **không** chặn truy cập qua `$instance~thành_viên` từ ngoài lớp — các chương trình mẫu gọi `$p1~setup_player()` và đọc trường từ `main` ngay với thành viên nằm trong `@private`. Đây là dấu vùng tổ chức khai báo, không phải hàng rào quyền truy cập; quyền truy cập thực tế đi theo quy tắc đường `$` và scope tại điểm dùng (`MEMORY-ko.md`, `SCOPE.md`).
- `@private` không tạo scope truy cập mới (`SCOPE.md`): nó không thêm ranh giới nhìn thấy nào ngoài quy tắc trường trần/snapshot đã chốt ở `CLASS.md`.

**Lỗi liên quan:**

- Thành viên khai báo trực tiếp dưới thân lớp, ngoài mọi khối `@private` — lỗi cú pháp lúc biên dịch (**quyết định thiết kế** ở `CLASS.md`).
- Trùng tên thành viên trong cùng lớp (trường-trường, phương thức-phương thức, hay trường-phương thức) — lỗi cú pháp lúc biên dịch.

## 5. `@import` — chỉ thị nạp module

**Cú pháp:**

```ko
@import($Random)~random
@import($Os)~os
@import($Website)~web
```

**Vị trí và binding:**

- `@import` chỉ được đặt ở SECTION A (các khai báo import) của file (**quyết định thiết kế** ở `IMPORT.md`) — đây là một trong ba loại khai báo được phép ở ngoài mọi khối thực thi (`SCOPE.md`, SPEC Phần II.5).
- `$` trước tên module là **bắt buộc**: dạng trần `@import(Random)~random` là lỗi cú pháp theo SPEC VII.1. Một file import được nhiều module, và cùng một module import dưới nhiều alias khác nhau được (mỗi alias là một binding riêng cùng trỏ về một lần nạp duy nhất).
- Binding alias có phạm vi **toàn cục**: nhìn thấy được từ `main`, mọi hàm và mọi lớp trong cùng file sau khai báo; không có hậu tố phạm vi đi kèm.
- Alias là **binding module đặc biệt**, không phải biến thường: không gán lại bằng `<now>` hay `&=` lên alias, không `<memory>dete` alias, không truyền alias làm đối số như giá trị thường — các phép này là `TypeError` (`IMPORT.md`). Lời gọi module chỉ qua đầu thẻ `<$<alias>>(<đối số>)`; dạng trần `<tên>(...)` không phải lời gọi module.

**Logic nạp (tóm tắt, chi tiết ở `IMPORT.md`):** `@import` được xử lý lúc biên dịch chương trình, không tải gì từ mạng: (1) phân giải tên module trong thư viện chuẩn tích hợp hoặc kho module cục bộ qua `module.json` — không thấy thì `ImportError` kèm gợi ý lệnh cài đặt; (2) mở thư viện dùng chung đã biên dịch và kiểm tra `KO_ABI_VERSION` khớp — lệch phiên bản là `ImportError`; (3) khởi tạo module qua `ko_module_init` với bảng runtime; (4) đăng ký alias thành binding toàn cục.

**Lỗi liên quan:**

- Thiếu `$` trước tên module — lỗi cú pháp lúc biên dịch (SPEC VII.1).
- Khai báo trùng một alias đã tồn tại — `TypeError` ở tầng semantic (`IMPORT.md`).
- Module không tìm thấy hoặc lệch phiên bản ABI — `ImportError` (mã `E1018` trong `STDERR.md`), kèm gợi ý chạy lệnh cài đặt.

## 6. `@girc` — chỉ thị tham số kiểu generic

**Cú pháp** (theo `GENERICS.md`):

- Dạng cơ bản: `@girc(<T>)` đặt **ngay trước** một khai báo hàm; nhiều tham số kiểu trong một mệnh đề: `@girc(<T>, <U>)` — mỗi tham số kiểu suy luận độc lập.
- Bound tùy chọn cho từng tham số kiểu sau dấu `:`: dạng tập kiểu đóng `@girc(<T>: int|freal)`, dạng nhóm kind đóng `@girc(<T>: scalar)` / `@girc(<T>: container)`, kết hợp được trong một mệnh đề. Tên bound lạ hoặc tập rỗng là lỗi tại chính mệnh đề `@girc`.
- Trong chữ ký và thân hàm, tham số kiểu dùng ở mọi vị trí tên kiểu xuất hiện (tham số `T~x`, khai báo địa phương `T(<biểu thức>)~y`).
- Đặt `@girc(...)` trước một khai báo biến/lớp, đứng một mình cuối file, hoặc trùng tên tham số kiểu trong cùng một mệnh đề — đều là lỗi biên dịch.
- Không có cú pháp instantiation tường minh ở điểm gọi (không có dạng `identity<int>(...)`) ở v1 — kiểu cụ thể chỉ đến từ suy luận.
- `@girc` chỉ áp cho hàm thường và phương thức trong lớp; **class không có tham số kiểu của chính nó** — phương thức generic tự khai tham số kiểu, không thừa hưởng từ lớp.

```ko
@girc(T)
identity(T~value) [
    <return>(value)
]

@girc(T: scalar, U)
pick(T~first, U~second) [
    <return>(first)
]

int(~identity(100))~number          | T=int từ đối số, number = 100
string(~identity("Phong"))~name     | T=string, một instantiation khác
int(~pick(7, "x"))~chosen           | T=int (hợp bound scalar), U=string
```

**Logic:**

- `T` là **tham số cấp độ kiểu**, không phải giá trị runtime: nó được thay bằng kiểu cụ thể tại điểm gọi theo cơ chế cài đặt đích là **monomorphization lúc biên dịch** — mỗi bộ kiểu cụ thể phân biệt sinh một bản thân hàm riêng đã kiểm tra kiểu.
- Suy luận `T` từ hai nguồn phải thống nhất: (1) kiểu tĩnh của đối số truyền vào tham số mang chú thích `T`, và (2) kiểu kỳ vọng tường minh tại điểm gọi (ví dụ khai báo `int(~identity(100))~number` kỳ vọng `int`). Hai đối số cùng dùng một `T` mà khác kiểu cụ thể, hoặc kiểu kỳ vọng khác kiểu suy từ đối số, là lỗi biên dịch.
- Tham số kiểu không có nguồn suy luận nào (không xuất hiện trong tham số và điểm gọi không có kiểu kỳ vọng, kể cả khi đối số là `null`/`none` chưa có kiểu cụ thể) thì biên dịch thất bại — không đoán mò.
- Bound là **bộ lọc sau suy luận**: bound không giúp suy ra `T`, chỉ từ chối kết quả suy luận không hợp lệ. Vi phạm biết được tĩnh tại điểm gọi là `SyntaxError [E0001]`; vi phạm chỉ lộ ra khi giá trị cụ thể hóa lúc chạy là `TypeError [E1001]` trong instantiation.
- Không có bound thì `T` nhận mọi kiểu runtime mà điểm gọi suy luận được, kể cả kiểu lớp do người dùng định nghĩa, `list`, `dict`, `bytes`.

**Trạng thái:** `@girc` là mở rộng đặt trước trong SPEC Phần XV và **chưa được triển khai** — bản `src/` hiện tại mới có khung role `girc` trong parser, chưa xử lý như generics (`GENERICS.md`, `FUNC.md`). Các quy tắc trên là chuẩn thiết kế đích để cài đặt và kiểm thử đối chiếu.

## 7. Phân biệt các cặp dễ nhầm

- **`@also` ≠ số thứ tự `{n}`:** `@also` chỉ là chú thích vùng và không đổi ngữ nghĩa; muốn ép thứ tự thực thi tường minh thì đánh số `{0}`, `{1}`, … cho câu lệnh (SPEC Phần XIV).
- **`@private` ≠ quyền truy cập:** `@private` không chặn đọc/ghi trường hay gọi phương thức qua `$instance~thành_viên` từ ngoài lớp (`CLASS.md`, `SCOPE.md`); quyền truy cập thực tế đi theo quy tắc đường `$` và scope tại điểm dùng (`MEMORY-ko.md`).
- **`@loop` ≠ thẻ `<for>…`:** dạng `<for>` thường mang header `~biến=đầu(bước)&=cuối` và không cần `@loop`; riêng dạng while bắt buộc nằm trong vùng `@loop(<điều kiện>) { ... }` với thẻ đủ `<for.f.while>`.
- **`@import`/`@girc` là chỉ thị gắn với khai báo**, không phải vùng chứa block `[ ]`: `@import` đứng trước binding alias, `@girc` đứng trước khai báo hàm — khác hẳn `@loop`/`@private` là vùng bao quanh khối.

## 8. Token `@` không thuộc cú pháp .ko

Trong documentation còn xuất hiện các builtin của **Zig** (chỉ trong ghi chú hiện trạng `src/`, ví dụ `TYPE.md`): `@addWithOverflow`, `@subWithOverflow`, `@mulWithOverflow`, `@divTrunc`, `@rem`. Đây là phép toán của trình biên dịch Zig đang cài đặt chương trình, **không phải cú pháp `.ko`** — không bao giờ xuất hiện trong mã `.ko` hay ví dụ của SPEC. Tương tự, mọi token `@<tên>` không có trong Bảng tra nhanh đều không được dùng trong ví dụ .ko.

## 9. File chủ và trạng thái hiện tại

Ngữ nghĩa chi tiết và danh sách file đích chịu trách nhiệm nằm ở mục tương ứng trong từng file chủ; file này chỉ đối chiếu:

| Token | File chủ (định nghĩa ngữ nghĩa tại đây) | Ghi chú hiện trạng chính |
|---|---|---|
| `@loop`, `@also` | `LOOP.md` | Parser hiện tại mới đọc thẻ đơn `for`/`while`; tên thẻ chấm đầy đủ `for.f.while` và việc khóa cấu trúc vùng `@loop` là quy tắc đích chưa được khóa ở parser hiện tại (`LOOP.md` mục ghi chú hiện trạng) |
| `@private` | `CLASS.md` | Cú pháp thân lớp theo SECTION C của `SCOPE.md`; quyết định `@private` không chặn truy cập là chuẩn đích ở `CLASS.md` |
| `@import` | `IMPORT.md` | Binding toàn cục và vị trí SECTION A theo `SCOPE.md`; nạp module native là hợp đồng ở `ABI.md` |
| `@girc` | `GENERICS.md` | Chưa triển khai ở `src/` hiện tại (chỉ có khung role trong parser) |

## 10. Quy tắc khi thêm token `@` mới

1. Đăng ký token vào Bảng tra nhanh kèm file chủ — ngữ nghĩa chi tiết chỉ định nghĩa ở file chủ, file này chỉ thêm một hàng đối chiếu.
2. Cập nhật `SPECIFICATION.md` Phần II.2.1 (danh sách vai trò `@`) trong cùng lượt sửa, cả hai bản VI/EN.
3. Nêu rõ token mới thuộc loại nào trong ba loại đã có: vùng bao block (`@loop`, `@private`), chỉ thị gắn khai báo (`@import`, `@girc`), hay hậu tố chú thích (`@also`); đồng thời chốt nó có tạo scope hay ranh giới truy cập mới hay không.
4. Thêm mục riêng cho token theo mẫu các mục 2–6 (cú pháp, ví dụ, logic, lỗi liên quan) và hàng đối chiếu ở mục 9.

---