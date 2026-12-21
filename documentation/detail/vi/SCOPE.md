# Phạm vi (Scope) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần II.5 (tiên đề phạm vi toàn cục), XVII.1 (bố cục SECTION A-D) và IV.7 (giải quyết phạm vi). Đây là **thiết kế đích** gom mọi quy tắc phạm vi của `.ko` về một chỗ để phân định rạch ròi: file nào trước đây tự mô tả một phần (được ghi tham chiếu kèm theo) thì file này là bản tổng hợp chuẩn, kể cả các điểm các file kia còn để mở đều được quyết định tường minh tại đây (đánh dấu **Quyết định thiết kế**). File liên quan: khung lần gọi và snapshot trường xem `FUNC.md`; ô nhớ, biến phụ và vòng đời ô xem `MEMORY-ko.md`; thân phương thức và trường trần xem `CLASS.md`; khối lặp mỗi vòng xem `LOOP.md`; khối nhánh xem `IFELSE.md`; thân `<catch>` và REPL xem `CATCH.md`/`CLI.md`.

## Tổng quan

Một scope là một vùng gắn với ba thứ: **nhìn thấy** tên nào (theo chuỗi scope cha), **tồn tại tới khi nào** (các ô khai báo trong đó bị giải phóng khi scope kết thúc), và **ai bị che** bởi tên khai báo trong đó. `.ko` không có cú pháp khai báo scope riêng: ranh giới scope suy ra từ cấu trúc khối `[ ]` và loại khai báo. Mọi tên được phân giải theo chuỗi cha từ scope hiện tại đi ra ngoài tới scope toàn cục; tên chỉ nhìn thấy được *hướng xuống* - scope ngoài không bao giờ thấy biến của scope trong đã chết, hai khối chị em không thấy nhau.

| Loại scope | Tạo khi nào | Scope cha | Chết khi nào | Ghi chú phân định |
|------------|-------------|-----------|--------------|-------------------|
| Toàn cục (global) | Đầu file/tiến trình | Không có | Kết thúc chương trình (REPL: kết thúc phiên) | Chỉ chứa khai báo SECTION A-C và handler SECTION D; binding import nằm ở đây |
| Khối main | Tiến trình chạy file đi vào khối `[ ]` chính | Toàn cục | Hết khối main | Biến khai báo ở đây chết cùng main; không có main thứ hai |
| Thân hàm | Mỗi lần gọi hàm | Closure scope - nơi khai báo hàm (thường là toàn cục) | `<return>`/hết thân qua mọi đường (kể cả `<catch>`) | Tham số thường và biến cục bộ nằm ở scope của lần gọi; đệ quy mỗi lần một scope riêng |
| Thân phương thức | Mỗi lần gọi `$instance~method(...)` | Như thân hàm, cộng snapshot trường | Như thân hàm | Tên trường trần là binding snapshot trong scope này, không phải ô trường thật (xem dưới) |
| Khối nhánh (`if`/`elif`/`else`) | Khi nhánh đó được chọn để chạy | Scope bao quanh (main/hàm/vòng...) | Hết nhánh đó (chạy xong, `<return>` hoặc lỗi) | Mỗi nhánh có scope riêng; nhánh chị em không thấy biến của nhau |
| Thân vòng lặp | Đầu mỗi lần lặp | Scope bao quanh vòng lặp | Cuối lần lặp đó | Biến trong thân tạo/hủy **mỗi vòng**; biến điều khiển của `<for>` thuộc scope vòng lặp riêng bao quanh mọi vòng |
| Thân `<catch>` | Khi handler khớp được chọn | Scope mà handler được quét thấy (xem `CATCH.md`) | Hết thân catch (kể cả `<return>` từ trong handler) | Binding `error` chỉ sống trong scope này |
| Khối `[ ]` lồng thường | Khi đi vào khối lồng trong main/thân hàm | Scope chứa khối | Hết khối lồng | Cùng quy tắc khối như mọi khối `[ ]` khác |

## Cú pháp

Scope không có cú pháp riêng để viết: nó suy từ vị trí đặt khai báo. Hai hình thức đặt khai báo quyết định scope của tên mới:

- Khai báo biến giá trị (`<kiểu>(...)~<tên>`, literal `(...)~<tên>`, dạng `<input>` kèm khai báo mới) đặt **trong** một khối thực thi tạo ô trong scope của khối đó.
- Khai báo ở **ngoài** mọi khối thực thi chỉ được là khai báo import (`@import($Module)~alias`, SECTION A), khai báo hàm (SECTION B) và khai báo class (SECTION C) - cả ba đăng ký vào scope toàn cục; các `<catch>` SECTION D là handler toàn cục chứ không khai báo tên biến.

### Ví dụ

```ko
int(10)~g
[
    int(20)~x
    <printf>^("x={x} g={g}\n")        | x=20 g=10 (main thấy toàn cục)
    [
        int(30)~x
        <printf>^("x={x}\n")            | x=30 (x trong che x ngoài)
    ]
    <printf>^("x={x}\n")                | x=20 trở lại sau khối lồng
]
```
Đọc `x` sau khối main là `NameError`; đọc `x` trong khối lồng là ô trong, không phải ô ngoài.

## Logic phân giải tên

1. **Đi từ trong ra ngoài:** mỗi lần đọc/ghi tên trần, runtime tra scope hiện tại trước, không thấy thì lên scope cha, cứ thế tới toàn cục. Binding đầu tiên gặp trên chuỗi là binding đích - các binding cùng tên ở scope ngoài bị **che** trong suốt thời gian scope trong còn sống.
2. **Thứ tự thực thi của khai báo:** khai báo đăng ký tên khi câu lệnh khai báo *thực thi*, không hoist lên đầu khối (ngoại trừ thứ tự câu lệnh được sắp lại tường minh bằng độ ưu tiên `{n}` của SPEC trong cùng một khối). Đọc/ghi một tên trước khi khai báo của nó đã thực thi là `NameError` như tên chưa từng có - kể cả gọi hàm khai báo ở dòng dưới (xem `FUNC.md`).
3. **Ghi không phân biệt đường đi:** ghi bằng `<now>` lên tên trần sửa đúng binding phân giải được ở bước 1 (kể cả biến của scope ngoài khi không bị che); muốn ghi một binding bị che bởi tên cùng loại ở scope trong thì phải đổi cấu trúc (đặt tên khác) hoặc đi qua đường `$instance~trường`/`$param` tới ô gốc - tên trần không có cú pháp "đích danh ngoài".
4. **Đường `$` bỏ qua che khuất của tên trần:** `$instance~field` và tham số `$...` buộc thẳng vào ô gốc đã xác định tại điểm viết đường, không tra lại chuỗi tên trần - chúng là cách duy nhất tới một ô bị che khuất bởi binding cùng tên ở scope hiện tại.
5. **Tên lớp và tên biến là hai không gian:** tên lớp chỉ khai báo/sở hữu tập thành viên, không đọc như giá trị; instance chỉ tới được qua biến chứa nó (`$` hoặc tên trần của biến) - xem `CLASS.md`.

## Đặt khai báo theo vị trí

Quy tắc này là tiên đề phạm vi toàn cục (SPEC II.5) áp cho mọi vị trí đặt câu lệnh:

| Vị trí đặt | Được đặt | Không được đặt |
|------------|----------|----------------|
| Ngoài mọi khối (toàn cục) | `@import` (SECTION A), khai báo hàm (SECTION B), khai báo class (SECTION C), `<catch>` toàn cục (SECTION D) | Mọi câu lệnh thực thi khác: khai báo biến thường, tạo instance `~Lớp~tên`, biểu thức/câu lệnh tự do |
| Thân hàm/phương thức hoặc main | Mọi câu lệnh, khai báo biến, tạo instance, khai báo... các hàm lồng nhau thì không (xem FUNC.md) | Khai báo hàm/class mới (chỉ ở SECTION B/C) |
| Thân khối lặp/nhánh/catch | Như thân hàm, trong scope riêng của khối đó | Khai báo hàm/class |

- Vi phạm hàng toàn cục là `SyntaxError [E0001]` lúc phân tích/kiểm tra đích (bản hiện tại phát hiện khi chạy ở tầng top-level - xem ghi chú đồng bộ ở Hàm trong src).
- Ngoại lệ duy nhất của "tạo tên ở toàn cục" là binding import của SECTION A - nó là khai báo đăng ký chứ không phải tạo đối tượng thực thi.

## Che khuất và khai báo lại

- **Che khuất giữa các scope là hợp lệ và là cơ chế thường:** tham số che biến toàn cục cùng tên trong thân hàm, biến thân nhánh che biến main bao quanh, snapshot trường trần trong phương thức che biến cùng tên ở scope nhìn thấy được ngoài phương thức. Hết scope trong, binding ngoài hiện lại nguyên vẹn (kể cả khi scope trong đã `<now>` lên nó - ghi lên binding trong không đụng binding ngoài).
- **Quyết định thiết kế:** khai báo **lại cùng tên trong cùng một scope** khi tên đó còn sống (chưa bị `<memory>dete`) là lỗi biên dịch `SyntaxError [E0001]` (trùng khai báo) - muốn thay giá trị thì `<now>`, muốn biến mới hẳn thì `dete` tên cũ trước rồi khai báo lại (khi đó nó là ô mới/handle mới như `MEMORY-ko.md` đã chốt). Bản VM hiện tại thay im lặng nội dung khi khai báo trùng cùng scope - đó là điểm phải sửa theo quyết định này khi cài đặt đích.
- Biến bị `dete` thì tên bị loại khỏi scope ngay: sau đó khai báo lại cùng tên trong cùng scope là hợp lệ (ô mới), còn đọc/ghi trước khi khai báo lại là `NameError` (xem `MEMORY-ko.md` mục Giải phóng).

## Vòng đời và biên scope

- **Rời scope hủy đệ quy:** khi một khối kết thúc - bằng chạy hết, bằng `<return>`, hay bằng lỗi lan ra khỏi khối - mọi ô khai báo trong scope của khối đó giải phóng nội dung đệ quy rồi bị hủy; handle của chúng hết hiệu lực vĩnh viễn. Đây là một trong đúng bốn điểm giải phóng của `MEMORY-ko.md`, áp dụng đồng nhất cho mọi loại scope trong bảng Tổng quan.
- **Vượt biên scope bằng giá trị tạo biến phụ:** tham số thường, giá trị trả về, đọc chỉ mục, snapshot trường trần - mọi đường giá trị đi từ scope này sang scope khác đều clone vào ô mới ở scope đích (địa chỉ khác ô gốc), trừ lát cắt list là view dùng chung backing theo quyết định ở `LIST.md`. Các đường giữ nguyên ô gốc duy nhất là `<now>` tại chỗ trong scope sở hữu, tham số `$...` và đường `$instance~field` (bảng đầy đủ ở `MEMORY-ko.md` mục Biến phụ qua biên scope).
- **Binding `$param` chỉ sống trong lần gọi** và không sở hữu ô gốc: lần gọi kết thúc thì binding mất, ô gốc theo vòng đời của scope sở hữu nó. Ô gốc bị hủy giữa lần gọi (hủy ở scope sở hữu) thì truy cập tiếp qua `$param` là `NameError` (đường biến) hoặc lỗi đường dẫn tương ứng.
- **Handler và scope:** lỗi thoát khỏi một scope thì các ô của scope đó vẫn bị giải phóng trên đường lan truyền trước khi handler của scope bao quanh chạy - handler không bao giờ quan sát được biến cục bộ của khung đã chết, chỉ quan sát được scope bao quanh của chính nó (chi tiết ở `CATCH.md`).

## REPL và phạm vi phiên

- **Quyết định thiết kế (đã chốt ở `CLI.md`):** cả phiên REPL dùng **một môi trường khai báo dùng chung** - biến/hàm/class khai báo ở một khối nhìn thấy được ở các khối sau. Khác với file chạy một lần, các khai báo ở tầng trên cùng của một khối REPL đi vào môi trường phiên này chứ không chết ở cuối khối như biến trong khối main của file.
- Khối `[ ]` lồng bên trong một khối REPL vẫn là scope khối bình thường: biến trong đó chết khi khối lồng kết thúc như file thường.
- Handler **không** dùng chung theo môi trường: catch nội bộ của một khối chỉ quét khi khối đó chạy; catch SECTION D khai báo ở khối 1 không bảo vệ khối 2 trở đi - chỉ catch trong thân hàm/phương thức đi theo định nghĩa hàm trong môi trường dùng chung (xem `CATCH.md`/`CLI.md`).

## Hàm trong src chịu trách nhiệm

- `src/value.zig`: kiểu `Scope` gồm chuỗi cha (`Scope.init` khoảng 478 gắn scope cha, `getVariable` tra chuỗi cha, `Scope.deinit` khoảng 488) và `Function.closure_scope` ghi scope định nghĩa của hàm -> đích: `src/core/value.zig`, `src/semantic/symbol_table.zig`.
- `src/vm.zig`: hai scope tiến trình (`global_scope`/`current_scope`), vòng lặp top-level từ chối câu lệnh không phải khai báo ở ngoài main bằng `SyntaxError` (khoảng 206-216), sắp xếp câu lệnh trong khối theo độ ưu tiên khi thực thi khối; vòng REPL hiện chạy mỗi khối qua `executeCode` riêng - môi trường phiên dùng chung là việc của bản đích -> đích: `src/semantic/resolver.zig` (đăng ký/phân giải và kiểm tra vị trí đặt), `src/cli.zig` (môi trường phiên REPL).
- `src/vm_value_ops.zig`: `evaluateIdentifier` (100, tra tên qua chuỗi scope), `callUserFunction` (543) và `callUserFunctionValues` (617) tạo scope con có cha là closure scope, nạp snapshot trường cho phương thức, lưu/khôi phục trạng thái người gọi và hủy scope lần gọi khi kết thúc -> đích: `src/backend/codegen.zig` (phát mã tạo/hủy ô tại khai báo và rời scope).
- **Ghi chú đồng bộ đã biết:** các kiểm tra vị trí đặt khai báo và trùng khai báo cùng scope ở bản đích thuộc tầng semantic (`resolver.zig`/`type_checker.zig`) chưa có trong `src/` hiện tại - bản VM thực thi khai báo trùng bằng cách thay nội dung và chỉ chặn câu lệnh thực thi ở top-level lúc chạy, như đã nêu ở các mục trên.

## Lỗi có thể xảy ra

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| `SyntaxError [E0001]` | Câu lệnh thực thi/khai báo biến/tạo instance đặt ngoài main ở phạm vi toàn cục; khai báo hàm/class trong main/thân hàm; khai báo lại cùng tên trong cùng scope khi tên còn sống | Biên dịch đích (bản hiện tại một phần phát hiện lúc chạy), không chạy mã |
| `NameError` | Đọc/ghi tên chưa khai báo, chưa thực thi khai báo, đã bị `dete`, đã chết cùng scope (biến nhánh/thân/khối lồng), hoặc tên trường trần ngoài thân phương thức của instance đó | Runtime, bắt được bằng `<catch>` |
| `MemberError` | Truy cập `$param`/đường `$` tới instance đã bị hủy ở scope sở hữu giữa lần gọi | Runtime |
| Lỗi đường dẫn tương ứng | `$param` buộc vào ô gốc đã bị hủy giữa chừng ở mắt xích chỉ mục/khóa tương ứng (`IndexError`/`KeyError`) | Runtime |

## Ví dụ tổng hợp

```ko
int(10)~g
counter(int~g) [
    <printf>^("param g={g}\n")
    [
        int(30)~x
        <printf>^("in={x}\n")
    ]
    <return>(g)
]

[
    int(~counter(99))~r
    int(20)~x
    <printf>^("r={r} x={x} g={g}\n")
]
```

Kết quả kỳ vọng: in `param g=99` (tham số che toàn cục `g` trong thân; không có `x` nào ở thân hàm để in), rồi `in=30`, rồi `r=99 x=20 g=10` — giá trị trả về là tham số đã che, biến `x` của main độc lập với `x` trong khối lồng đã chết, toàn cục `g` không bị `<now>` nào trong thân hàm đụng tới vì mọi tên trần `g` trong thân đều phân giải vào tham số. Đọc `x` ở dòng ngoài khối lồng nhưng trong main vẫn ra 20 của main chứ không phải `NameError`, vì `x` của main được khai báo ngay sau đó trong cùng scope main.

## Giới hạn đã biết

- Không có cú pháp truy cập tường minh "biến ngoài bị che" bằng tên trần (`super::x` không tồn tại): muốn tới binding bị che thì đổi tên binding trong, hoặc đi qua tham số `$`/đường `$instance~field` tới ô gốc.
- Không có capture biến cục bộ của người gọi theo kiểu closure bắt biến của *lần gọi* - hàm chỉ nhìn thấy scope định nghĩa (closure scope tĩnh) cộng chính các binding của lần gọi; truyền dữ liệu của người gọi vào hàm phải qua tham số tường minh.
- `@private` của lớp là vùng tổ chức khai báo, không phải một scope truy cập: nó không tạo ranh giới nhìn thấy nào thêm ngoài quy tắc trường trần/snapshot đã chốt ở `CLASS.md`.

## Checklist kiểm thử

1. Phân giải và che khuất: tên trần phân giải vào binding gần nhất trên chuỗi cha; hết scope trong thì binding ngoài hiện lại nguyên vẹn sau khi `<now>` lên binding trong; `$instance~field` và `$param` tới đúng ô gốc dù có binding cùng tên che khuất.
2. Đặt vị trí: khai báo biến/tạo instance ngoài main, khai báo hàm/class trong main/thân, khai báo lại cùng tên cùng scope khi còn sống đều là lỗi `E0001`; import/hàm/class ở SECTION A-C và catch SECTION D đúng vị trí vẫn hợp lệ.
3. Vòng đời: biến nhánh không thấy ở nhánh chị em và sau chuỗi; biến thân vòng lặp tạo/hủy mỗi vòng không rò rỉ; biến khối lồng chết ở cuối khối; scope lần gọi giải phóng cả khi `<return>` trong nhánh/vòng sâu nhất lẫn khi lỗi thoát qua `<catch>`.
4. Biên scope: tham số thường và giá trị trả về là biến phụ khác địa chỉ; `$param` và `<now>` tại chỗ giữ địa chỉ; ô gốc hủy giữa lần gọi làm truy cập qua `$param` phát đúng lỗi ở bảng trên.
5. REPL: khai báo khối trước nhìn thấy ở khối sau trong cùng môi trường phiên; handler của khối trước không bảo vệ khối sau nhưng catch trong thân hàm khai báo trước vẫn hoạt động khi gọi từ khối sau.