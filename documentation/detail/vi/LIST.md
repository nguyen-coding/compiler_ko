# Danh sách (List/Tuple) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần III.2 (cấu trúc hợp thành) và III.4 (truy cập chỉ mục và lát cắt). Đây là **thiết kế đích** cho kiểu dãy của `.ko` (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**). File liên quan: hệ thống kiểu tổng thể xem `TYPE.md`; ô nhớ/phần tử và clone xem `MEMORY-ko.md`; ghi thẳng qua địa chỉ xem `NOW.md`.

## Tổng quan

Tuple và list là **cùng một miền dãy** (**quyết định thiết kế** đã chốt ở TYPE.md): một dãy hữu hạn có thứ tự các giá trị `.ko` bất kỳ, kể cả lồng nhau. Không có phân biệt loại giữa "tuple" và "list" ở tầng ngữ nghĩa - cách viết literal quyết định không có khác biệt nào khi đọc, so sánh hay nối. Mỗi phần tử sống trong ô riêng của nó (MEMORY-ko.md); dãy chứa các định danh ô của phần tử theo thứ tự, không chứa bản sao giá trị inline.

## Cú pháp

- Literal: `(<phần tử>, <phần tử>, ...)` đặt sau dấu `~<tên>` như một khai báo, ví dụ `(1, 2, 3)~a`; phần tử là **biểu thức** và có thể tự là dãy lồng nhau: `((1, 2), (3, 4))~matrix`, `(1('a', 'b'))~list`.
- Truy cập: `<biến><<chỉ số>>` với chỉ số là biểu thức `int` (được tính lúc chạy): `a<0>`, `matrix<1<0>>`. Chỉ số đếm từ 0.
- **Lát cắt (slice):** `<dãy><<start>:<end>:<step>>` - cả ba thành phần là biểu thức `int` tính lúc chạy; `step` tùy chọn, mặc định 1. Bỏ trống `start` mặc định `0`, bỏ trống `end` mặc định `len` của dãy gốc (kiểu Zig `arr[..end]`/`arr[start..]`). Ví dụ: `n<0:3>`, `n<0:6:2>`, `n<:3>`, `n<2:>`, `n<::2>`.
- Khai báo biến lát cắt: `int(<dãy><start:end:step>)~<tên>` (dạng theo mẫu đã chốt) hoặc dạng trần `<dãy><start:end:step>~<tên>` - **quyết định thiết kế:** tiền tố `int(...)` trong khai báo này là nhãn khai báo của biến view, không ép giá trị lát cắt sang `int` đơn lẻ; giá trị của biến vẫn là dãy lát cắt.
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
(1, 2, 3, 4, 5, 6)~n
int(n<0:3>)~sub                   | sub = (1, 2, 3), view dùng chung backing với n
<now>(99)>sub<0>                  | n=(99, 2, 3, 4, 5, 6)
<now>(77)>n<1>                    | sub=(99, 77, 3)
n<0:6:2>~evens                    | evens = (99, 3, 5)
```

## Logic toán học

- **Miền giá trị:** dãy hữu hạn có thứ tự; `len` là số phần tử trực tiếp (phần tử lồng nhau tính là một).
- **Truy cập `<i>`:** chỉ số `i` thuộc `[0, len)`; âm hoặc `>= len` là `IndexError`. Truy cập lồng nhau đánh giá trái sang phải: `matrix<1<0>>` là phần tử 0 của phần tử 1. Kết quả đọc là **bản sao (clone)** của phần tử tại thời điểm đọc - sửa bản đọc ra không sửa phần tử gốc; muốn sửa phần tử gốc thì ghi qua đường dẫn bằng `<now>` (dưới đây).
- **Lát cắt `<start:end:step>`:** tập vị trí gốc `start, start+step, ... < end`; độ dài view bằng `0` khi `start == end`, ngược lại `(end-start-1)/step + 1` (chia nguyên). Điều kiện hợp lệ: `0 <= start <= end <= len` - ngoài khoảng hoặc `end < start` là `IndexError` (không có chỉ số âm kiểu Python); `step < 1` là `RangeError`; biên không phải `int` là `TypeError`. Lát cắt rỗng (`start == end`, kể cả `start == len`) hợp lệ và falsy.
- Lát cắt của lát cắt hợp thành theo tọa độ của view trung gian: phần tử `j` của `sub<a:b:step2>` là ô gốc tại `start + (a + j*step2)*step`, kiểm tra biên theo `len` của `sub`.
- **Bằng nhau:** hai dãy bằng nhau khi độ dài bằng nhau và mọi cặp phần tử tương ứng bằng nhau đệ quy (theo `equals` của từng kiểu phần tử). Tuple và list so được với nhau vì cùng miền.
- **Nối `+`:** kết quả là dãy **mới** gồm toàn bộ phần tử của toán hạng trái rồi tới toán hạng phải, mỗi phần tử được clone vào ô phần tử mới của dãy kết quả; hai toán hạng giữ nguyên.
- **Thứ tự:** `<`, `>`, `<=`, `>=` trên dãy không được hỗ trợ (`TypeError`) - chỉ bằng/không bằng được định nghĩa.
- **Truthiness:** đúng khi `len > 0`; dãy rỗng là sai.

## Sở hữu và thao tác trên phần tử

- Mỗi phần tử có ô riêng khi dãy được tạo (literal, nối `+`, clone): đánh giá phần tử xong thì nội dung được chuyển/clone vào ô phần tử của nó và bản tạm bị giải phóng (MEMORY-ko.md).
- **Đọc** qua chỉ mục (`a<0>` như một giá trị) trả clone của phần tử - độc lập với ô gốc.
- **Ghi** qua đường phần tử bằng `<now>(<giá trị mới>)>dãy<1<0>>` ghi thẳng vào ô của đúng phần tử đó (địa chỉ phần tử không đổi), với kiểm tra kiểu của ô phần tử theo NOW.md (ô phần tử đã có kiểu từ literal thì chỉ nhận cùng kiểu).
- **View dùng chung backing (kiểu slice của Zig):** tạo lát cắt không clone phần tử nào - biến lát cắt giữ mô tả view (backing của dãy gốc + `start`/`end`/`step`), mọi phần tử vẫn là chính các ô phần tử của dãy gốc. Đọc `sub<i>` như một giá trị vẫn trả clone nội dung (như đọc chỉ mục thường), nhưng **ghi** qua đường lát cắt bằng `<now>(<giá trị mới>)>sub<i>` ghi thẳng vào ô gốc tại `start + i*step` nên dãy gốc thay đổi theo; ngược lại ghi vào dãy gốc cũng thấy ngay qua lát cắt. `<memory>^sub<i>` bằng `<memory>^n<start+i*step>`.
- `dete` biến lát cắt chỉ hủy mô tả view, không hủy các phần tử trong vùng cắt. `dete` dãy gốc hoặc thay cả dãy gốc bằng `<now>`/`&=` cũng không hủy backing khi còn view sống: backing được giữ sống tới khi view cuối bị hủy (bộ đếm tham chiếu ở thiết kế đích) và view tiếp tục thấy backing cũ; truy cập qua tên gốc đã bị `dete` vẫn là `NameError`. `dete` một phần tử loại nó khỏi backing và các view tự chỉnh `start`/`end` để vẫn trỏ đúng các ô còn lại.
- Clone mô tả view (truyền tham số thường, trả về) vẫn dùng chung backing; chỉ phép tạo dãy sở hữu mới (literal, nối `+`) mới clone phần tử. `sub + x` cho dãy mới sở hữu riêng - sửa nó không đụng tới dãy gốc.
- **Giải phóng phần tử** bằng `<memory>dete(dãy<1>)`: hủy ô phần tử đó (giải phóng đệ quy nội dung của nó) và **loại phần tử khỏi dãy** - các phần tử sau dịch chuyển lên một vị trí, độ dài giảm 1, ô của các phần tử còn lại giữ nguyên (chúng là các ô riêng, không phải vị trí trong mảng). Không có placeholder `null` nào được giữ chỗ.
- **Giải phóng cả dãy** bằng `dete` trên biến chứa dãy: hủy đệ quy mọi ô phần tử rồi khối chứa; biến biến mất hoàn toàn như mọi biến khác.

## Hàm trong src chịu trách nhiệm

- `src/value.zig`: `Value.add` (181, nhánh `.tuple, .list` nối dãy), `Value.equals` (129, nhánh `.tuple, .list` so sánh đệ quy từng phần tử), `Value.toBool` (113, nhánh `.tuple, .list` = `len > 0`), `Value.clone` (350, sao chép sâu từng phần tử vào ô mới), `Value.deinit` (20), `Value.print` (63) -> đích: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateLiteral` (68, dựng tuple/list từ literal), `evaluateIndexAccess` (971, nhánh `.tuple, .list`: clone phần tử hoặc raise `IndexError`, chỉ số không phải `int` là `TypeError`), `applyIndexChain` (342, truy cập lồng nhau `matrix<1<0>>`), `printInterpolatedSegment` (154, in truy cập chỉ số trong nội suy `<printf>`), nhánh lát cắt mới trong `evaluateIndexAccess`/`applyIndexChain` (dựng view dùng chung backing; chưa có trong `src/` hiện tại) -> đích: `src/backend/codegen.zig`, `src/runtime/interpolation.zig`.
- `src/parser.zig`: `parsePrimaryExpr` (1258, literal tuple/list), `parseIndexAccessSuffix` (1266, hậu tố truy cập `<...>`; phân biệt `<i>` với `<start:end:step>` bằng dấu `:`), `parseVarDecl` (433) -> đích: `src/frontend/parser.zig`, `src/frontend/ast.zig`.

## Lỗi có thể xảy ra

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| `IndexError` | Chỉ số ngoài `[0, len)` kể cả âm, ở bất kỳ tầng lồng nào của đường dẫn; biên lát cắt ngoài `[0, len]` hoặc `end < start` | Runtime, bắt được bằng `<catch>` |
| `RangeError` | `step` của lát cắt nhỏ hơn 1 | Runtime |
| `TypeError` | Chỉ số/biên/`step` của lát cắt không phải `int`; lát cắt trên giá trị không phải list/tuple (string/bytes/dict ở v1); chỉ số không phải `int`; nối/so sánh thứ tự dãy; nối dãy với kiểu khác; ghi phần tử sai kiểu đã xác định của ô phần tử; truy cập chỉ mục trên giá trị không phải list/tuple/string/dict | Runtime |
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

    (1, 2, 3, 4, 5, 6)~n
    int(n<0:3>)~sub
    <now>(99)>sub<0>
    <now>(77)>n<1>
    <printf>^("slice: sub={sub} n={n}\n")
    n<0:6:2>~evens
    <printf>^("evens={evens}\n")
]
```

Kết quả kỳ vọng: ba dòng đầu lần lượt `n=3 sum=4`, `cell=99 matrix=((1, 2), (99, 4))`, `mlen=4 merged=(1, 2, 3, 4)`; dòng cuối là `after dete: n=2 a=(1, 3) second=3` vì phần tử giữa bị loại và phần tử cuối dịch chuyển lên vị trí 1. Hai dòng lát cắt lần lượt `slice: sub=(99, 77, 3) n=(99, 77, 3, 4, 5, 6)` (ghi qua `sub<0>` sửa `n<0>`, ghi `n<1>` thấy ngay qua `sub`) và `evens=(99, 3, 5)`.

## Giới hạn đã biết

- Không có literal dãy rỗng ngoài lát cắt rỗng, không có lát cắt trên string/bytes/dict ở v1, không có `step` âm hay đảo ngược: mọi xử lý phần tử theo vòng lặp tự viết thuần bằng chỉ mục và `<len>^(...)`.
- `(5)~a` một phần tử và nhóm ngoặc `(5)` trong biểu thức là hai cú pháp rất giống nhau - khi cần chắc chắn một dãy một phần tử, hãy tạo nó bằng phép nối kết quả với một dãy hoặc kiểm tra bằng `<len>` trong kiểm thử thay vì suy diễn từ hình thức ngoặc.

## Checklist kiểm thử

1. Literal và truy cập: dãy một phần tử do nối, dãy lồng nhau đọc đúng từng tầng, chỉ số là biểu thức biến động, chỉ số âm và `>= len` là `IndexError` ở đúng tầng gây lỗi.
2. Clone và sở hữu: đọc phần tử cho bản sao sửa độc lập không đổi gốc; nối `+` không sửa hai toán hạng; ghi qua đường phần tử đổi đúng ô đó và giữ nguyên địa chỉ của nó.
3. Giải phóng phần tử: `dete` một phần tử loại nó khỏi dãy (độ dài giảm, phần tử sau dịch chuyển và giữ địa chỉ ô của chúng), `dete` cả dãy hủy đệ quy mọi ô con.
4. Toán học: bằng nhau đệ quy theo cặp phần tử và giữa tuple/list; nối cho dãy mới đúng thứ tự; so sánh thứ tự và trộn kiểu phát `TypeError`; dãy rỗng (khi tạo được qua phép toán) là falsy.
5. Kiểu phần tử: ghi sai kiểu vào phần tử đã có kiểu là `TypeError` và giữ nguyên giá trị cũ của phần tử đó.
6. Lát cắt: biên mặc định khi bỏ trống, `step > 1` ánh xạ đúng ô gốc, lát cắt rỗng hợp lệ, biên ngoài khoảng là `IndexError` và `step < 1` là `RangeError`; sửa qua lát cắt đổi dãy gốc và ngược lại; `dete` biến lát cắt không hủy phần tử gốc; lát cắt của lát cắt hợp thành đúng tọa độ.