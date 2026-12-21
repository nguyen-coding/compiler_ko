# Danh sách (List/Tuple) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần III.2 (cấu trúc hợp thành) và III.4 (truy cập chỉ mục). Đây là **thiết kế đích** cho kiểu dãy của `.ko` (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**). File liên quan: hệ thống kiểu tổng thể xem `TYPE.md`; ô nhớ/phần tử và clone xem `MEMORY-ko.md`; ghi thẳng qua địa chỉ xem `NOW.md`.

## Tổng quan

Tuple và list là **cùng một miền dãy** (**quyết định thiết kế** đã chốt ở TYPE.md): một dãy hữu hạn có thứ tự các giá trị `.ko` bất kỳ, kể cả lồng nhau. Không có phân biệt loại giữa "tuple" và "list" ở tầng ngữ nghĩa - cách viết literal quyết định không có khác biệt nào khi đọc, so sánh hay nối. Mỗi phần tử sống trong ô riêng của nó (MEMORY-ko.md); dãy chứa các định danh ô của phần tử theo thứ tự, không chứa bản sao giá trị inline.

## Cú pháp

- Literal: `(<phần tử>, <phần tử>, ...)` đặt sau dấu `~<tên>` như một khai báo, ví dụ `(1, 2, 3)~a`; phần tử là **biểu thức** và có thể tự là dãy lồng nhau: `((1, 2), (3, 4))~matrix`, `(1('a', 'b'))~list`.
- Truy cập: `<biến><<chỉ số>>` với chỉ số là biểu thức `int` (được tính lúc chạy): `a<0>`, `matrix<1<0>>`. Chỉ số đếm từ 0.
- Nối dãy: `<dãy1> + <dãy2>` cho dãy mới. Độ dài: `int(<len>^(<dãy>))~n`.
- Chỉ một phần tử vẫn viết dấu phẩy sau phần tử khi cần phân biệt khỏi ngoặc nhóm: quyết định thiết kế ở mục Toán học bên dưới không đặt tên riêng cho tuple một phần tử - `(5)~a` đọc như dãy một phần tử có giá trị 5 khi dùng trong ngữ cảnh dãy; muốn chắc chắn thì gán qua phát biểu có chủ đích khác (xem Giới hạn).
- **Không có literal dãy rỗng ở v1 (quyết định thiết kế):** `()` một mình là khai báo `null`, không phải dãy rỗng. Dãy rỗng chỉ xuất hiện qua kết quả của phép toán trả dãy rỗng (hoặc sau khi các phần tử bị `dete` từng cái một - xem Giải phóng phần tử). Không dùng `[]` làm literal dãy vì `[ ]` là khối lệnh.
- Không có cú pháp gán từng phần tử kiểu `a<0> = ...`; ghi phần tử dùng `<now>(<giá trị mới>)><đường phần tử>` (NOW.md).

### Ví dụ

```ko
(1, 2, 3)~a
int(a<0>)~first                 | first = 1
('a', 'b', 'c')~letters
string(letters<2>)~last         | last = "c"
((1, 2), (3, 4))~matrix
int(matrix<1<0>>)~cell          | cell = 3
<now>(99)>matrix<1<0>>          | matrix=((1, 2), (99, 4))
int(matrix<5>)~oob              | IndexError
```

## Logic toán học

- **Miền giá trị:** dãy hữu hạn có thứ tự; `len` là số phần tử trực tiếp (phần tử lồng nhau tính là một).
- **Truy cập `<i>`:** chỉ số `i` thuộc `[0, len)`; âm hoặc `>= len` là `IndexError`. Truy cập lồng nhau đánh giá trái sang phải: `matrix<1<0>>` là phần tử 0 của phần tử 1. Kết quả đọc là **bản sao (clone)** của phần tử tại thời điểm đọc - sửa bản đọc ra không sửa phần tử gốc; muốn sửa phần tử gốc thì ghi qua đường dẫn bằng `<now>` (dưới đây).
- **Bằng nhau:** hai dãy bằng nhau khi độ dài bằng nhau và mọi cặp phần tử tương ứng bằng nhau đệ quy (theo `equals` của từng kiểu phần tử). Tuple và list so được với nhau vì cùng miền.
- **Nối `+`:** kết quả là dãy **mới** gồm toàn bộ phần tử của toán hạng trái rồi tới toán hạng phải, mỗi phần tử được clone vào ô phần tử mới của dãy kết quả; hai toán hạng giữ nguyên.
- **Thứ tự:** `<`, `>`, `<=`, `>=` trên dãy không được hỗ trợ (`TypeError`) - chỉ bằng/không bằng được định nghĩa.
- **Truthiness:** đúng khi `len > 0`; dãy rỗng là sai.

## Sở hữu và thao tác trên phần tử

- Mỗi phần tử có ô riêng khi dãy được tạo (literal, nối `+`, clone): đánh giá phần tử xong thì nội dung được chuyển/clone vào ô phần tử của nó và bản tạm bị giải phóng (MEMORY-ko.md).
- **Đọc** qua chỉ mục (`a<0>` như một giá trị) trả clone của phần tử - độc lập với ô gốc.
- **Ghi** qua đường phần tử bằng `<now>(<giá trị mới>)>dãy<1<0>>` ghi thẳng vào ô của đúng phần tử đó (địa chỉ phần tử không đổi), với kiểm tra kiểu của ô phần tử theo NOW.md (ô phần tử đã có kiểu từ literal thì chỉ nhận cùng kiểu).
- **Giải phóng phần tử** bằng `<memory>dete(dãy<1>)`: hủy ô phần tử đó (giải phóng đệ quy nội dung của nó) và **loại phần tử khỏi dãy** - các phần tử sau dịch chuyển lên một vị trí, độ dài giảm 1, ô của các phần tử còn lại giữ nguyên (chúng là các ô riêng, không phải vị trí trong mảng). Không có placeholder `null` nào được giữ chỗ.
- **Giải phóng cả dãy** bằng `dete` trên biến chứa dãy: hủy đệ quy mọi ô phần tử rồi khối chứa; biến biến mất hoàn toàn như mọi biến khác.

## Hàm trong src chịu trách nhiệm

- `src/value.zig`: `Value.add` (181, nhánh `.tuple, .list` nối dãy), `Value.equals` (129, nhánh `.tuple, .list` so sánh đệ quy từng phần tử), `Value.toBool` (113, nhánh `.tuple, .list` = `len > 0`), `Value.clone` (350, sao chép sâu từng phần tử vào ô mới), `Value.deinit` (20), `Value.print` (63) -> đích: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateLiteral` (68, dựng tuple/list từ literal), `evaluateIndexAccess` (971, nhánh `.tuple, .list`: clone phần tử hoặc raise `IndexError`, chỉ số không phải `int` là `TypeError`), `applyIndexChain` (342, truy cập lồng nhau `matrix<1<0>>`), `printInterpolatedSegment` (154, in truy cập chỉ số trong nội suy `<printf>`) -> đích: `src/backend/codegen.zig`, `src/runtime/interpolation.zig`.
- `src/parser.zig`: `parsePrimaryExpr` (1258, literal tuple/list), `parseIndexAccessSuffix` (1266, hậu tố truy cập `<...>`), `parseVarDecl` (433) -> đích: `src/frontend/parser.zig`, `src/frontend/ast.zig`.

## Lỗi có thể xảy ra

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| `IndexError` | Chỉ số ngoài `[0, len)` kể cả âm, ở bất kỳ tầng lồng nào của đường dẫn | Runtime, bắt được bằng `<catch>` |
| `TypeError` | Chỉ số không phải `int`; nối/so sánh thứ tự dãy; nối dãy với kiểu khác; ghi phần tử sai kiểu đã xác định của ô phần tử; truy cập chỉ mục trên giá trị không phải list/tuple/string/dict | Runtime |
| `NameError` | Đọc/ghi đường phần tử qua gốc chưa khai báo hoặc đã bị `dete` | Runtime |
| Lỗi lan truyền theo cặp | So sánh hai dãy có phần tử cùng vị trí khác kiểu phát `TypeError` từ `equals` đệ quy | Runtime |

## Ví dụ tổng hợp

```ko
[
    (1, 2, 3)~a
    int(<len>^(a))~n
    int(a<0> + a<2>)~sum
    <printf>^("n={n} sum={sum}\n")          | n=3 sum=4

    ((1, 2), (3, 4))~matrix
    <now>(99)>matrix<1<0>>
    int(matrix<1<0>>)~cell
    <printf>^("cell={cell} matrix={matrix}\n")   | cell=99 matrix=((1, 2), (99, 4))

    (1, 2) + (3, 4)~merged
    int(<len>^(merged))~mlen
    <printf>^("mlen={mlen} merged={merged}\n")   | mlen=4 merged=(1, 2, 3, 4)

    <memory>dete(a<1>)
    int(<len>^(a))~n2
    int(a<1>)~now_second
    <printf>^("after dete: n={n2} a={a} second={now_second}\n")
]
```

Kết quả kỳ vọng: ba dòng đầu lần lượt `n=3 sum=4`, `cell=99 matrix=((1, 2), (99, 4))`, `mlen=4 merged=(1, 2, 3, 4)`; dòng cuối là `after dete: n=2 a=(1, 3) second=3` vì phần tử giữa bị loại và phần tử cuối dịch chuyển lên vị trí 1.

## Giới hạn đã biết

- Không có literal dãy rỗng, không có lát cắt (slice), không có phép nối chuỗi vòng lặp sẵn: mọi xử lý phần tử theo vòng lặp tự viết thuần bằng chỉ mục và `<len>^(...)`.
- `(5)~a` một phần tử và nhóm ngoặc `(5)` trong biểu thức là hai cú pháp rất giống nhau - khi cần chắc chắn một dãy một phần tử, hãy tạo nó bằng phép nối kết quả với một dãy hoặc kiểm tra bằng `<len>` trong kiểm thử thay vì suy diễn từ hình thức ngoặc.

## Checklist kiểm thử

1. Literal và truy cập: dãy một phần tử do nối, dãy lồng nhau đọc đúng từng tầng, chỉ số là biểu thức biến động, chỉ số âm và `>= len` là `IndexError` ở đúng tầng gây lỗi.
2. Clone và sở hữu: đọc phần tử cho bản sao sửa độc lập không đổi gốc; nối `+` không sửa hai toán hạng; ghi qua đường phần tử đổi đúng ô đó và giữ nguyên địa chỉ của nó.
3. Giải phóng phần tử: `dete` một phần tử loại nó khỏi dãy (độ dài giảm, phần tử sau dịch chuyển và giữ địa chỉ ô của chúng), `dete` cả dãy hủy đệ quy mọi ô con.
4. Toán học: bằng nhau đệ quy theo cặp phần tử và giữa tuple/list; nối cho dãy mới đúng thứ tự; so sánh thứ tự và trộn kiểu phát `TypeError`; dãy rỗng (khi tạo được qua phép toán) là falsy.
5. Kiểu phần tử: ghi sai kiểu vào phần tử đã có kiểu là `TypeError` và giữ nguyên giá trị cũ của phần tử đó.