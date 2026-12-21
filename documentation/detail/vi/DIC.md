# Từ điển (Dict) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần III.2 (cấu trúc hợp thành), III.4 (truy cập chỉ mục) và IV.7.1 (cấu trúc dữ liệu thuật toán). Đây là **thiết kế đích** cho kiểu dict của `.ko` (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**). File liên quan: hệ thống kiểu tổng thể xem `TYPE.md`; ô nhớ/phần tử và clone xem `MEMORY-ko.md`; ghi thẳng qua địa chỉ và tạo mục bằng `<now>` xem `NOW.md`.

## Tổng quan

Dict là ánh xạ hữu hạn từ khóa sang giá trị: mỗi mục gồm một ô khóa và một ô giá trị do mục sở hữu. Khóa hợp lệ chỉ có `string` và `int` (**quyết định thiết kế**), mọi mục có một thứ tự chèn xác định dùng cho duyệt và in. Dict không có phép số học và không có thứ tự so sánh - nó chỉ so sánh bằng nhau theo nội dung mục.

## Cú pháp

- Literal: `(<khóa>{<giá trị>}, <khóa>{<giá trị>}, ...)` đặt sau dấu `~<tên>` như một khai báo, ví dụ `(1{'a'}, 2{'b'})~dic` (khóa `int`) hoặc `('hp'{100})~stats` (khóa `string`). Khóa và giá trị đều là biểu thức được đánh giá lúc tạo dict.
- Truy cập đọc: `<biến>{<khóa>}` - khóa là biểu thức `string` hoặc `int` được tính lúc chạy: `dic{1}`, `stats{'hp'}`.
- Truy cập lồng/chaining viết chuỗi ngoặc nhọn xen kẽ ngoặc nhọn của chỉ mục: `table{'users'}{'name'}`, `records<0>{'id'}` - đánh giá trái sang phải theo SPEC III.4.
- Ghi qua `<now>`: `<now>(<giá trị mới>)><đường tới mục>` ghi đè mục đã có hoặc tạo mục mới ở bước cuối (mục Ghi và tạo mục).
- Dạng rút gọn `dic{1{'a'}}` là dạng legacy của mục khóa 1; dạng chuẩn là `dic{1}`.

### Ví dụ

```ko
(1{'a'}, 2{'b'})~dic
string(dic{1})~va               | va = "a"
('hp'{100})~stats
int(stats{'hp'})~hp             | hp = 100
(1{'a'}, 2{'b'})~dic2
<now>('z')>dic{1}               | ghi đè mục khóa 1
<now>('c')>dic{3}               | tạo mục khóa 3 mới
string(dic{9})~missing          | KeyError
```

## Logic toán học

- **Miền giá trị:** hàm từng phần từ tập khóa hữu hạn sang giá trị - khóa vắng mặt không có giá trị, đọc nó là `KeyError` chứ không phải mặc định nào.
- **Khóa hợp lệ:** chỉ `string` và `int` (**quyết định thiết kế**, khớp nhánh `.dict` của `evaluateIndexAccess` hiện tại). Kiểu khóa của một dict được cố định bởi các mục đầu tiên của nó: thêm mục có kiểu khóa khác với các mục đã có là `TypeError` (cả ở literal lẫn khi ghi bằng `<now>`).
- **Trùng khóa:** **quyết định thiết kế** - ở literal, mục xuất hiện sau ghi đè giá trị của khóa, giữ nguyên **vị trí chèn của lần xuất hiện đầu**; khi ghi bằng `<now>` vào khóa đã có, vị trí chèn cũng giữ nguyên.
- **Thứ tự duyệt và in:** thứ tự chèn (insertion order) là thứ tự chuẩn (**quyết định thiết kế**). Dict hiện tại lưu bằng `StringHashMap` nên thứ tự in hiện chạy theo hash - bản đích phải ghi kèm thứ tự chèn để in/duyệt ổn định và kiểm thử được.
- **Bằng nhau:** hai dict bằng nhau khi cùng số mục và mỗi khóa có giá trị bằng nhau, **không phụ thuộc thứ tự chèn** (`equals` duyệt khóa của dict này và đối chiếu từng khóa ở dict kia).
- **Truthiness:** đúng khi số mục > 0. **Không có** phép số học/`+` nối dict và không có so sánh thứ tự - mọi phép đó là `TypeError`. Dict rỗng chỉ xuất hiện bằng hai đường: (1) `dete` từng mục cho tới khi hết mục trong một dict đã có - biến chứa dict vẫn tồn tại với 0 mục, và (2) giá trị do lời gọi module native trả về là `KO_DICT` không mục ở tầng ABI (`ABI.md`); ngôn ngữ người dùng không có literal dict rỗng (`()` là khai báo `null`) và không có hàm tạo dict rỗng. Dict rỗng không còn kiểu khóa đã xác định: mục đầu tiên ghi bằng `<now>` sau đó định hình lại kiểu khóa (**quyết định thiết kế**).

## Sở hữu và thao tác trên mục

- Mỗi mục gồm ô khóa và ô giá trị riêng, do mục sở hữu: khóa và giá trị đều được clone vào các ô này khi tạo dict. Sửa khóa gốc sau khi tạo dict không đổi khóa đã lưu (khóa đã được sao chép).
- **Đọc** `dic{khóa}` như một giá trị trả clone của ô giá trị tại thời điểm đọc - sửa bản đọc ra không sửa mục gốc.
- **Ghi đè mục đã có** bằng `<now>(<giá trị mới>)>dic{khóa}` ghi thẳng vào ô giá trị của mục (địa chỉ ô giá trị không đổi), giải phóng nội dung cũ theo quy tắc ghi đè an toàn (NOW.md). Kiểu giá trị mới phải khớp kiểu đã xác định của ô giá trị đó (theo quy tắc kiểu của đích ở NOW.md), sai kiểu là `TypeError` và mục giữ nguyên.
- **Tạo mục mới** bằng `<now>(<giá trị>)>dic{khóa_mới}`: ô khóa và ô giá trị mới được tạo và mục nhận vị trí chèn cuối cùng. Khóa ở các bước trung gian của đường dài phải đã tồn tại - chỉ bước cuối của dict được tạo mục mới.
- **Giải phóng mục** bằng `<memory>dete(dic{khóa})`: hủy cả ô khóa lẫn ô giá trị của mục và loại mục khỏi dict (các mục còn lại giữ thứ tự chèn tương đối). Đọc lại khóa đó sau đó là `KeyError` như chưa từng có. `dete` mục cuối cùng để lại dict rỗng vẫn còn tồn tại (0 mục, falsy) chứ không hủy dict - xem mục Truthiness ở trên.
- **Giải phóng cả dict** bằng `dete` trên biến chứa: hủy đệ quy mọi ô khóa/giá trị rồi khối chứa; biến biến mất hoàn toàn như các biến khác.

## Hàm trong src chịu trách nhiệm

- `src/value.zig`: `Value.equals` (129, nhánh `.dict` đối chiếu từng khóa), `Value.toBool` (113, nhánh `.dict`: `count() > 0`), `Value.clone` (350, sao chép sâu khóa và giá trị vào các ô mới), `Value.deinit` (20), `Value.print` (63, nhánh dict in từng khóa-giá trị bằng `printAllowNull`) -> đích: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateLiteral` (68, nạp các mục `DictEntry` vào `StringHashMap`), `evaluateIndexAccess` (971, nhánh `.dict`: khóa `int` được chuyển thành chuỗi thập phân để tra trong bảng hiện tại, clone giá trị hoặc raise `KeyError`, khóa kiểu khác là `TypeError`), `applyIndexChain` (342, truy cập lồng `table{'users'}{'name'}`), `printInterpolatedSegment` (154, in truy cập khóa trong nội suy `<printf>`) -> đích: `src/backend/codegen.zig`, `src/runtime/interpolation.zig`.
- `src/parser.zig`: `parsePrimaryExpr` (1258, literal dict), `parseIndexAccessSuffix` (1266, hậu tố `{...}`), `parseVarDecl` (433) -> đích: `src/frontend/parser.zig`, `src/frontend/ast.zig` (kiểu `DictEntry`).

## Lỗi có thể xảy ra

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| `KeyError` | Đọc khóa vắng mặt (kể cả đọc khóa vừa bị `dete`); khóa trung gian vắng trong đường lồng nhau | Runtime, bắt được bằng `<catch>` |
| `TypeError` | Khóa không phải `string`/`int`; khóa sai kiểu so với dict đã khai báo; ghi sai kiểu giá trị vào ô của mục; phép số học/`+`/so sánh thứ tự trên dict; so sánh dict với kiểu khác | Runtime |
| `NameError` | Đọc/ghi qua gốc chưa khai báo hoặc đã bị `dete` | Runtime |
| Lỗi lan truyền theo cặp | So sánh hai dict có cùng khóa nhưng giá trị khác kiểu ở khóa đó phát `TypeError` từ `equals` đệ quy | Runtime |

## Ví dụ tổng hợp

```ko
[
    (1{'a'}, 2{'b'})~dic
    string(dic{1})~va
    <printf>^("va={va} dic={dic}\n")          | va=a dic={1: "a", 2: "b"}

    <now>('c')>dic{3}
    <now>('z')>dic{1}
    <printf>^("dic={dic}\n")                  | dic={1: "z", 2: "b", 3: "c"}

    ('hp'{100}, 'mp'{50})~stats
    <now>(80)>stats{'hp'}
    int(stats{'hp'} + stats{'mp'})~total
    <printf>^("total={total}\n")              | total=130

    <memory>dete(dic{2})
    <printf>^("dic={dic}\n")                  | dic={1: "z", 3: "c"}

    ('users'{(1{'name'})})~table
    string(table{'users'}<0>{'name'})~first_name
    <printf>^("first={first_name}\n")
]
```

Kết quả kỳ vọng lần lượt: `va=a dic={1: "a", 2: "b"}`, `dic={1: "z", 2: "b", 3: "c"}` (ghi đè khóa 1 giữ vị trí đầu, khóa 3 mới nhận vị trí cuối), `total=130`, và sau khi `dete` mục khóa 2: `dic={1: "z", 3: "c"}`.

## Giới hạn đã biết

- Không có phép toán tập hợp (hợp/giao/hiệu), không duyệt kèm khóa có sẵn trong ngôn ngữ ngoài việc tự lặp bằng các khóa đã biết: muốn liệt kê mọi khóa thì phải tự giữ danh sách khóa song song.
- Khóa `freal`/`booling` và khóa là container không hợp lệ ở thiết kế này.
- Thứ tự in của bản hiện tại theo hash của `StringHashMap` chưa phải thứ tự chèn - chỉ thiết kế đích mới bảo đảm thứ tự chèn (xem Logic toán học).

## Checklist kiểm thử

1. Literal và truy cập: khóa `int` và khóa `string` đọc đúng; khóa trùng ở literal ghi đè giá trị nhưng giữ vị trí đầu; đọc khóa vắng là `KeyError`.
2. Ghi và tạo mục: ghi đè khóa đã có giữ nguyên địa chỉ ô giá trị và vị trí chèn; ghi khóa mới tạo mục ở cuối với kiểu khóa phải khớp dict; khóa trung gian vắng vẫn là `KeyError` thay vì được tạo tự động.
3. Sở hữu: đọc mục cho clone độc lập với ô gốc; sửa khóa gốc sau khi tạo dict không đổi khóa đã lưu; `dete` một mục loại đúng mục đó khỏi dict và giữ nguyên thứ tự tương đối của các mục còn lại.
4. Toán học: bằng nhau không phụ thuộc thứ tự chèn; dict rỗng tạo bằng cách `dete` hết mục (hoặc do module native trả về) là falsy, biến chứa vẫn tồn tại và mutation tiếp theo bằng `<now>` định hình lại kiểu khóa từ mục đầu tiên; phép số học, nối bằng `+` và so sánh thứ tự trên dict đều là `TypeError`.
5. Lồng nhau: chuỗi `records<0>{'id'}` và `table{'users'}{'name'}` đánh giá từng mắt xích từ trái sang phải, lỗi ở mắt xích nào phát đúng loại lỗi của mắt xích đó.