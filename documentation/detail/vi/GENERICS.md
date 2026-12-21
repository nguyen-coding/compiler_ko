# Generics (`@girc`) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần XV (Generics - tổng quan, chưa triển khai). Đây là **thiết kế đích** cho hàm/phương thức generic của `.ko`: mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC Phần XV còn để mở (đánh dấu **Quyết định thiết kế**). File liên quan: lời gọi hàm/tham số `$` xem `FUNC.md`; phương thức trong lớp xem `CLASS.md`; ô nhớ và clone khi truyền đối số xem `MEMORY-ko.md`; tên lỗi biên dịch của lỗi suy luận xem `STDERR.md` (mã `E0001`); kiểu tổng thể xem `TYPE.md`.

## Tổng quan

Generic function là hàm được khai báo kèm một hoặc nhiều **tham số kiểu** (type parameter) bằng mệnh đề `@girc(...)` đặt ngay trước khai báo hàm. Tham số kiểu không phải giá trị runtime: nó được thay bằng kiểu cụ thể tại điểm gọi (**monomorphization lúc biên dịch** - mỗi bộ kiểu cụ thể phân biệt sinh một bản thân hàm riêng đã kiểm tra kiểu), và đó là cơ chế cài đặt đích đã chốt cho file này dù SPEC XV cho phép cả phương án một thân dùng chung. Generics chỉ áp cho hàm thường (SECTION B) và phương thức trong lớp; class không có tham số kiểu (xem `CLASS.md`). Bản `src/` hiện tại chưa xử lý `@girc` như generics - parser mới có khung role `girc` (xem Hàm trong src).

## Cú pháp

- Dạng cơ bản: `@girc(<T>)` đặt ngay trước khai báo hàm; `T` là định danh tham số kiểu (phân biệt hoa/thường như định danh thường), dùng trong chữ ký thay cho tên kiểu thật: `T~value`.
- Nhiều tham số kiểu trong một mệnh đề: `@girc(T, U)` - mỗi tham số kiểu suy luận độc lập (**quyết định thiết kế**).
- Bound tùy chọn đi kèm từng tham số kiểu sau dấu `:` (mục Ràng buộc kiểu bên dưới): `@girc(T: int|freal)`, `@girc(T: scalar)`, `@girc(U: container)`, kết hợp được trong một mệnh đề `@girc(T: int|freal, U: scalar)`.
- Trong thân hàm, `T` dùng được ở mọi vị trí tên kiểu xuất hiện (tham số `T~x`, khai báo địa phương `T(<biểu thức>)~y`) và được thay bằng kiểu cụ thể theo từng instantiation; `<return>` không khai báo kiểu trả về bằng cú pháp, kiểu trả về của mỗi instantiation suy từ biểu thức `<return>` như hàm thường.
- `@girc(...)` là tiền tố của khai báo: đặt trước một khai báo biến/lớp hoặc đứng một mình cuối file là lỗi biên dịch; trùng tên tham số kiểu trong cùng một mệnh đề cũng là lỗi biên dịch.
- **Quyết định thiết kế:** không có cú pháp instantiation tường minh ở điểm gọi (không có dạng `identity<int>(...)`) ở v1 - kiểu cụ thể chỉ đến từ suy luận ở mục Logic thực thi.

### Ví dụ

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

## Logic thực thi

Quá trình biên dịch một lời gọi tới hàm generic diễn ra theo các bước sau:

1. **Thu thập ràng buộc suy luận:** compiler xét mọi nguồn suy luận khả dụng cho từng tham số kiểu - (1) kiểu tĩnh của đối số truyền vào tham số được chú thích bằng tham số kiểu đó (`T~value` nhận giá trị `int` thì `T=int`), và (2) kiểu kỳ vọng tường minh tại điểm gọi (khai báo `int(~identity(100))~number` kỳ vọng `int`). Hai nguồn phải thống nhất: hai đối số cùng dùng một `T` mà khác kiểu cụ thể, hoặc kiểu kỳ vọng khác kiểu suy từ đối số, là lỗi biên dịch.
2. **Không suy được thì dừng:** tham số kiểu không xuất hiện trong tham số nào và điểm gọi không có kiểu kỳ vọng (ví dụ gọi làm câu lệnh đứng riêng `~identity(100)` không gán vào đâu, trong khi `T` chỉ xuất hiện ở `<return>`) thì không có nguồn suy luận - biên dịch thất bại bằng lỗi kiểu (bảng lỗi), không đoán mò. Đối số `null`/`none` chưa có kiểu cụ thể cũng không suy được `T` từ riêng nó.
3. **Kiểm tra bound:** sau khi `T` được chốt, bound (nếu có) áp làm bộ lọc - vi phạm biết được tĩnh tại điểm gọi là lỗi biên dịch, vi phạm chỉ lộ ra khi giá trị được cụ thể hóa lúc chạy là `TypeError` lúc chạy (mục Ràng buộc kiểu).
4. **Monomorphize:** mở khóa cache instantiation theo bộ kiểu cụ thể `(T, U, ...)` đã chốt; chưa có thì nhân bản thân hàm, thay mọi `T`/`U` bằng kiểu cụ thể rồi kiểm tra kiểu toàn bộ thân cho instantiation đó (kể cả các `<return>` phải có kiểu tương thích lẫn nhau và với tham số kiểu). Đã có sẵn thì dùng lại bản cũ - hai điểm gọi cùng bộ kiểu dùng chung một instantiation.
5. **Đệ quy generic:** thân hàm tự gọi lại chính nó với kiểu cụ thể đã chốt thì trúng instantiation hiện tại đang tạo (dùng lại, không nhân bản vô hạn); tự gọi với kiểu cụ thể khác thì tạo thêm instantiation mới cho kiểu đó. Vì `.ko` v1 không có cú pháp kiểu container tham số hóa (không có `list(T)`), một instantiation không sinh ra kiểu mới vô hạn nên quá trình khóa luôn kết thúc.
6. **Chạy và quan sát kiểu:** mỗi instantiation chạy như một hàm thường đã biên dịch sẵn (tham số thường tạo biến phụ/clone như `FUNC.md`); `type(...)`/`<type>` đọc trong thân cho tên kiểu cụ thể của instantiation hiện tại, không bao giờ in tên tham số kiểu `T`.

## Ràng buộc kiểu (bound)

- **Mặc định không bound (quyết định đã chốt):** `@girc(T)` trần nhận mọi kiểu runtime của `.ko` mà điểm gọi suy luận được - kể cả kiểu lớp do người dùng định nghĩa, `list`, `dict`, `bytes`. Thao tác không hợp với kiểu cụ thể (ví dụ cộng `T + T` khi `T` suy thành `string` vẫn hợp lệ vì cộng chuỗi, nhưng so sánh thứ tự khi `T` là `dict`) lỗi theo đúng quy tắc của kiểu cụ thể đó trong từng instantiation.
- **Bound dạng tập kiểu đóng:** `@girc(T: int|freal)` - sau suy luận, `T` phải thuộc đúng tập đã liệt kê; kiểu không có tên thật trong hệ thống (tên lạ, `scalar`/`container` viết sai) là lỗi biên dịch ngay tại mệnh đề `@girc`. Tập rỗng (bound sau `:` không có gì) cũng là lỗi cú pháp.
- **Bound dạng nhóm kind đóng:** `@girc(T: scalar)` / `@girc(T: container)` - chỉ hai nhóm này tồn tại ở v1. `scalar` là các kiểu không chứa ô con nào (`int`, `freal`, `booling`, `byte`, `string`, `bytes`); `container` là các kiểu chứa ô con hoặc thành viên (`list`/tuple, `dict`, mọi kiểu lớp/instance). **Quyết định thiết kế:** không có bound cấu trúc/interface (không có `T: có trường hp` hay xếp hạng kế thừa) ở v1.
- **Bound là bộ lọc sau suy luận, không phải nguồn suy luận (quyết định đã chốt):** bound không giúp suy ra `T` - điểm gọi vẫn cần ít nhất một nguồn suy luận ở bước 1; bound chỉ từ chối kết quả suy luận không hợp lệ. Vi phạm biết được tĩnh tại điểm gọi (kiểu cụ thể đã biết lúc biên dịch) là lỗi biên dịch `SyntaxError [E0001]`; vi phạm chỉ lộ ra khi giá trị cụ thể hóa lúc chạy (ví dụ giá trị động từ module native đi qua chân `KoValue` chưa chốt kiểu tĩnh) là `TypeError` lúc chạy kèm mã `E1001` khi vào instantiation.

## Sở hữu, tham số `$` và phương thức

- **Tham số thường `T~x`:** mỗi instantiation nhận đối số bằng giá trị như tham số thường (biến phụ, ô riêng, clone nội dung - `MEMORY-ko.md`); `<now>` lên `T~x` trong thân chỉ sửa biến phụ của lần gọi.
- **Tham số tham chiếu `$x`:** cho phép generic (**quyết định thiết kế**) - `@girc(T) swap($a, $b)` suy `T` từ kiểu đã xác định của ô gốc tại điểm gọi cho từng `$param`; hai `$param` cùng mang một tham số kiểu phải buộc vào các ô gốc cùng kiểu cụ thể, lệch kiểu là lỗi biên dịch. Ghi qua `$param` trong thân vẫn ghi thẳng vào ô gốc như tham số `$` thường, với kiểu đã chốt của instantiation.
- **Phương thức generic:** `@girc(...)` đặt trước khai báo phương thức trong `@private` là hợp lệ (**quyết định thiết kế**); tham số kiểu suy luận tại điểm gọi `$instance~method(...)` như hàm thường, instance bounds qua ngữ cảnh lần gọi như phương thức thường (xem `CLASS.md`). Class vẫn không có tham số kiểu của chính nó - một phương thức generic dùng các tham số kiểu tự khai, không thừa hưởng từ lớp.
- Clone/snapshot trường khi vào phương thức generic giữ nguyên như phương thức thường; generic không đổi bất kỳ quy tắc sở hữu/địa chỉ nào của `FUNC.md`/`MEMORY-ko.md` ngoài việc kiểu của các ô tham số được chốt theo instantiation.

## Hàm trong src chịu trách nhiệm

- `src/parser.zig`: khung role `girc` đã có sẵn - danh sách role ở khoảng dòng 1422 (`"also", "private", "public", "loop", "girc"`) và cờ `in_generic` (dòng 15, kiểm tra khoảng 1431); phân tích thân hàm hiện tại ở `parseFuncDecl` là điểm gắn mệnh đề `@girc` -> đích: `src/frontend/parser.zig` (đọc danh sách tham số kiểu kèm bound vào AST).
- `src/ast.zig`: đích bổ sung trường mệnh đề generic trên node hàm/phương thức (`FuncDecl` mang danh sách tham số kiểu + bound) -> đích: `src/frontend/ast.zig`.
- `src/semantic/resolver.zig` (đích): đăng ký chữ ký generic (template) tách khỏi các instantiation cụ thể; `src/semantic/type_checker.zig` (đích, đã ghi ở SPEC XVI là nơi xử lý generics): suy luận `T` từ đối số/kiểu kỳ vọng, lọc bound, kiểm tra thân theo từng instantiation.
- `src/backend/codegen.zig` (đích): cache instantiation theo bộ kiểu cụ thể và phát mã native riêng cho từng bản; IR của mỗi instantiation là một hàm riêng trong `IR.md` (điểm gọi generic hạ xuống lời gọi thẳng tới bản đã chốt kiểu). Hiện tại chưa có file nào trong số các file đích này xử lý generics - bản `src/` hiện tại chưa cài đặt tính năng (SPEC XV).

## Lỗi có thể xảy ra

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| `SyntaxError [E0001]` không suy được `T` | Tham số kiểu không xuất hiện ở tham số và điểm gọi không có kiểu kỳ vọng; mọi nguồn suy luận đều vắng | Biên dịch, không chạy mã |
| `SyntaxError [E0001]` xung đột suy luận | Hai đối số cùng một `T` khác kiểu cụ thể; kiểu kỳ vọng khác kiểu suy từ đối số; hai `$param` cùng `T` buộc vào ô gốc khác kiểu | Biên dịch, không chạy mã |
| `SyntaxError [E0001]` vi phạm bound tĩnh / bound sai định dạng | `T` suy thành kiểu ngoài tập đóng hoặc ngoài nhóm `scalar`/`container`; tên kiểu/kind trong bound không tồn tại; `@girc` đặt sai chỗ (trước biến/lớp), trùng tên tham số kiểu | Biên dịch, không chạy mã |
| `SyntaxError [E0001]` kiểu trả về không tương thích | Trong một instantiation, các `<return>` khác kiểu nhau, hoặc kiểu trả về không khớp kỳ vọng tại điểm gọi đã chốt `T` | Biên dịch, không chạy mã |
| `TypeError [E1001]` vi phạm bound lúc chạy | Kiểu cụ thể chỉ lộ ra khi giá trị cụ thể hóa lúc chạy (chân module native) và nằm ngoài bound | Runtime, bắt được bằng `<catch>` |
| Lỗi trong thân theo instantiation | Lỗi runtime của mã thân (chia 0, chỉ số ngoài...) sau khi chốt kiểu - xử lý theo scope của lần gọi như hàm thường | Runtime theo scope bao quanh điểm gọi |

## Ví dụ tổng hợp

```ko
@girc(T)
identity(T~value) [
    <return>(value)
]

@girc(T: scalar, U)
first_of(T~first, U~second) [
    <return>(first)
]

@girc(T)
either(T~a, T~b) [
    <return>(a)
]

Monster !class [
    @private [
        string("Dragon")~name

        @girc(T)
        store(T~value) [
            <return>(value)
        ]
    ]
]

int(~identity(100))~number
string(~identity("Phong"))~name
int(~first_of(7, "x"))~chosen
int(~either(1, 2))~pair_ok

[
    ~Monster~m1
    int($m1~store(42))~stored
    string(~first_of("a", "b"))~word
    int(~either(1, "x"))~pair_bad
]
```

Kết quả kỳ vọng: bốn dòng gán đầu thành công (`number=100`, `name="Phong"`, `chosen=7` với `T=int` hợp bound `scalar` và `U=string`, `pair_ok=1`); `word="a"` thành công; dòng `pair_bad` là **lỗi biên dịch** (`SyntaxError [E0001]`, xung đột suy luận `T`: đối số thứ nhất chốt `int`, đối số thứ hai đưa `string`) nên toàn file không được biên dịch/chạy — phương thức generic `store` trong lớp chạy qua cùng cơ chế suy luận tại điểm gọi `$m1~store(42)` ở khối main (kịch bản kỳ vọng ở trên khi không tính dòng lỗi cố ý).

## Giới hạn đã biết

- Không có instantiation tường minh ở điểm gọi, không có bound cấu trúc/interface, và không có kiểu container tham số hóa (`list(T)`, `dict(K, V)`): muốn thao tác theo phần tử của container thì tự viết vòng lặp trên chỉ mục trong thân hàm generic.
- Class không có tham số kiểu và không có generic thượng nguồn (không có quan hệ kiểu cha-con giữa các instantiation); kiểu quan sát được của một instantiation là kiểu cụ thể đã chốt, không có khái niệm "kiểu generic" tồn tại lúc chạy.
- Bound chỉ lọc theo tên kiểu/kind đóng đã biết: không suy ra được ràng buộc từ cách dùng trong thân (không có suy bound từ phép toán) ở v1.

## Checklist kiểm thử

1. Suy luận: `T` suy từ đối số một mình, từ kiểu kỳ vọng một mình (tham số kiểu chỉ ở `<return>`), và từ cả hai thống nhất; thiếu cả hai nguồn và xung đột hai nguồn đều là lỗi `E0001` lúc biên dịch.
2. Nhiều tham số kiểu và bound: `@girc(T, U)` suy độc lập từng cái; bound tập đóng và bound `scalar`/`container` chấp nhận đúng miền đã chốt và từ chối ngoài miền ở mức tĩnh; tên bound lạ/trống và trùng tên `T` là lỗi biên dịch.
3. Monomorphize: hai điểm gọi khác kiểu cụ thể tạo hai instantiation phân biệt (đọc `type()` trong thân cho hai tên kiểu khác nhau), hai điểm gọi cùng bộ kiểu dùng chung một bản; đệ quy cùng kiểu dùng lại instantiation hiện tại.
4. `$` và phương thức: `$param` generic suy từ ô gốc và từ chối hai ô gốc lệch kiểu cho cùng một `T`; `@girc` trên phương thức suy luận tại điểm gọi `$obj~method(...)` và class không có tham số kiểu vẫn dùng như thường lệ.
5. Sở hữu không đổi: tham số thường vẫn là biến phụ/clone, `$param` vẫn ghi thẳng ô gốc; lỗi runtime trong thân của một instantiation xử lý theo scope của điểm gọi như hàm thường, vi phạm bound lúc chạy là `TypeError` bắt được.