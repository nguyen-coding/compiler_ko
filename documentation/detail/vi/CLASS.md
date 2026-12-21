# Class và đối tượng (Class) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần VIII (OOP), II.2.1 (vùng `@private`) và XV (generics - chỉ áp cho hàm). Đây là **thiết kế đích** cho class của `.ko` (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**). File liên quan: phương thức ở mặt thực thi lời gọi xem `FUNC.md`; tham chiếu `$` và ô nhớ xem `MEMORY-ko.md`; kiểu của instance xem `TYPE.md`.

## Tổng quan: lớp, instance và thành viên

| Khái niệm | Là gì | Nơi xuất hiện |
|-----------|-------|---------------|
| Class (lớp) | Bản thiết kế: tập trường có giá trị khởi tạo và tập phương thức, gắn với một tên | Khai báo toàn cục ở SECTION C, chỉ khai báo một lần |
| Instance (đối tượng) | Một bản sống của lớp: các ô trường riêng kèm danh tính của chính nó | Tạo bằng `~<Lớp>~<tên>` **bên trong** main/thân hàm - xem Phạm vi khai báo |
| Trường (field) | Ô nhớ có tên thuộc về instance, khởi tạo từ giá trị khai báo trong lớp | Đọc/ghi qua `$instance~trường` hoặc tên trần trong thân phương thức của chính instance |
| Phương thức (method) | Hàm khai báo trong lớp, không có tham số instance tường minh | Khai báo trong `@private [ ]` như hàm thường; gọi qua `$instance~phương_thức(...)` |

## Cú pháp khai báo lớp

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

- Dạng chuẩn: `<Tên> !class [ <thân lớp> ]`. Tên lớp là định danh phân biệt hoa thường như mọi định danh; `!class` là hậu tố bắt buộc ngay sau tên (**quyết định thiết kế**: dạng `class <Tên> [ ... ]` ở bảng grammar XII chỉ là ký hiệu rút gọn trong bản tóm tắt cú pháp, không phải cú pháp thứ hai).
- Thân lớp gồm các khối `@private [ ... ]` (**quyết định thiết kế:** một hoặc nhiều khối `@private` được gộp thành một tập thành viên duy nhất; thành viên khai báo trực tiếp dưới thân lớp, ngoài mọi khối `@private`, là lỗi cú pháp). Lớp không có thành viên nào khai báo bằng thân rỗng `<Tên> !class [ ]` là hợp lệ - instance của nó chỉ mang danh tính lớp.
- Trùng tên thành viên trong cùng lớp (hai trường, hai phương thức, hoặc một trường trùng một phương thức) là lỗi cú pháp (**quyết định thiết kế**).
- Vùng `@private` đánh dấu thành viên đóng gói của lớp; **quyết định thiết kế:** nó **không** chặn truy cập qua `$instance~thành_viên` từ ngoài - các chương trình mẫu gọi `$p1~setup_player()` và đọc trường từ main ngay với thành viên trong `@private`, nên `@private` ở thiết kế này là dấu vùng tổ chức, không phải hàng rào quyền truy cập.

### Thành viên

- **Trường:** khai báo như biến thường `<kiểu>(<giá trị khởi tạo>)~<tên>` - giá trị khởi tạo là biểu thức được đánh giá tại thời điểm tạo instance (mục Khởi tạo). Kiểu của trường được định hình từ giá trị khởi tạo như quy tắc kiểu của ô ở NOW.md.
- **Phương thức:** khai báo đúng cú pháp hàm (`<tên>(<tham số>) [ <thân> ]`, xem FUNC.md) - không có từ khóa `func`/`method`, không khai báo tham số instance ngầm trong chữ ký (**quyết định thiết kế**: instance đang chạy được truyền qua ngữ cảnh lần gọi, không phải một tham số trong danh sách).

## Phạm vi khai báo

- Khai báo class là câu lệnh **toàn cục**: chỉ đặt ở SECTION C của file theo bố cục chuẩn ở SPEC XVII.1 (import, hàm, class, catch toàn cục, main). Khai báo class trong main, thân hàm hay thân một nhánh khác là lỗi cú pháp (**quyết định thiết kế**, theo tiên đề phạm vi toàn cục ở SPEC II.5).
- Tạo instance `~<Lớp>~<tên>` là **câu lệnh thực thi**: chỉ đặt trong main hoặc thân hàm/phương thức, tuyệt đối không đặt ngoài main ở phạm vi toàn cục. Ngoại lệ duy nhất cho việc tạo tên ở phạm vi toàn cục là binding từ `@import` (không phải object) - tạo instance ngoài main là lỗi cú pháp dù lớp đã khai báo.
- Tên lớp và tên instance sống trong hai không gian phân biệt qua cú pháp: `Monster` một mình là lớp (chỉ khai báo được, không đọc như giá trị), instance luôn được truy cập qua biến chứa nó bằng tên trần hoặc đường `$<biến>~...`.

## Khởi tạo instance

```ko
~Monster~m1
```

- Cú pháp `~<TênLớp>~<tên biến>`: dấu `~` đầu dòng là bắt buộc; tên lớp phải là class đã khai báo được đăng ký trước điểm thực thi này - chưa khai báo là `NameError`, tên tồn tại nhưng không phải lớp (biến/hàm) là `TypeError`.
- Mỗi lần câu lệnh chạy tạo một instance **mới hoàn toàn**: các ô trường mới, giá trị khởi tạo được đánh giá tại thời điểm đó (biểu thức khởi tạo đọc scope tại điểm tạo instance) rồi lắp vào từng ô trường. Hai instance của cùng lớp không dùng chung ô trường nào - sửa trường của instance này không ảnh hưởng instance kia.
- Không có constructor: không có cú pháp khởi tạo kèm đối số hay hàm khởi tạo đặc biệt. Mẫu được dùng thay thế là phương thức thiết lập gọi tay sau khi tạo (ví dụ `setup_player()` trong chương trình mẫu của SPEC) hoặc truyền tham số `$` cho một hàm thiết lập.
- Tạo instance lỗi (biểu thức khởi tạo của một trường phát lỗi) hủy toàn bộ các ô trường đã tạo một phần và tên biến **không** được tạo - đọc tên đó sau đó là `NameError`.

## Truy cập và gọi thành viên

### Qua đường `$` (từ bất kỳ scope nào)

- Đọc trường: `$<instance>~<trường>` như một biểu thức giá trị - trả clone của nội dung ô trường tại thời điểm đọc (MEMORY-ko.md). Ghi trường: `<now>(<giá trị>)>$<instance>~<trường>` ghi thẳng vào ô trường thật, bền ngay sau câu lệnh và ở mọi lần truy cập sau đó.
- Gọi phương thức: `$<instance>~<phương_thức>(<đối số>)` - phân giải phương thức theo lớp của instance, kiểm tra số đối số, đánh giá đối số tại scope gọi rồi chạy thân như lời gọi hàm (FUNC.md).
- `$<instance>~<phương_thức>` không kèm `()` cho giá trị phương thức gắn với instance đó (in được dạng `<function <tên>>`); ngôn ngữ không có cú pháp gọi một giá trị hàm đã lưu nên giá trị này không gọi lại được sau đó (**quyết định thiết kế**).
- Tên instance không tồn tại (chưa khai báo/đã hủy) là `NameError`; thành viên không tồn tại trên lớp của instance là `MemberError`; gọi phương thức trên giá trị không phải instance là `CallError`.

### Tên trần trong thân phương thức

- Trong thân phương thức của chính instance, tên trường trần (`hp`, `name`) đọc/ghi vào **binding snapshot của lần gọi**: đầu mỗi lần gọi, toàn bộ trường hiện tại của instance được clone vào scope của lần gọi cùng các tham số (FUNC.md). `<now>` lên tên trần sửa bản snapshot đó và chỉ bền ra ngoài qua `<return>` rồi điểm gọi gán lại - mẫu `take_damage()` trong SPEC VIII (`<now>(hp - damage)>hp` rồi `<return>(hp)`, điểm gọi `int($m1~take_damage())~remaining_hp`) đi đúng đường này.
- Muốn sửa trường thật bền ngay từ trong phương thức, viết đường `$instance~trường` tường minh (tên instance lấy từ biến toàn cục/tham số `$...` chứa nó) thay cho tên trần. Địa chỉ phân biệt điều này: `<memory>^hp` (tên trần) là ô snapshot khác `<memory>^$instance~hp` (ô trường thật) - xem MEMORY-ko.md.

### Gọi phương thức khác trên cùng instance và `<catch>` trong phương thức

- **Không có `self`:** thân phương thức không có binding ngầm nào tới instance đang chạy - tên trần chỉ gồm các ô trường snapshot và các tham số, còn tên phương thức của lớp không nằm trong scope của thân hàm. Do đó gọi `other_method()` bằng tên trần ngay trong thân phương thức là `NameError` (scope không có hàm/phương thức trần đó), kể cả khi phương thức đó tồn tại trên cùng lớp (**quyết định thiết kế**).
- Muốn gọi một phương thức khác trên **chính instance này**, instance phải tới được từ trong thân qua một tên nhìn thấy được - biến toàn cục chứa nó hoặc tham số `$...` - rồi gọi qua đường `$`: `$<biến_chứa_instance>~<phương_thức_khác>(...)`, với điều kiện tên biến đó nhìn thấy được từ thân phương thức:

```ko
Monster !class [
    @private [
        int(100)~hp

        heal() [
            $m1~restore()
            <return>($m1~hp)
        ]

        restore() [
            <now>(100)>$m1~hp
        ]
    ]
]
```

- Lời gọi `$m1~restore()` tự nó là một lần gọi phương thức độc lập: nó lấy snapshot trường mới từ instance thật tại thời điểm gọi, nên mọi sửa đổi bằng tên trần ở lần gọi `heal` hiện tại (chưa ghi về trường thật) **không** nhìn thấy được trong `restore` - muốn `restore` thấy thay đổi đó thì ghi về trường thật trước bằng `<now>(...)>$m1~hp`.
- Hệ quả thiết kế: nếu instance chỉ tồn tại làm biến cục bộ của người gọi và được gọi qua `$local~method()` mà không có tên toàn cục/tham số `$` nào giữ nó trong tầm với của thân phương thức, thân phương thức không có đường nào tới chính instance đó để tự gọi tiếp - truyền instance qua tham số `$` của một hàm bao ngoài, hoặc giữ biến chứa instance ở scope toàn cục, là hai mẫu thay thế. Không có phép nào khác tạo thêm đường tới instance.
- `<catch>` đặt trong thân phương thức hoạt động đúng như catch trong thân hàm: được thu vào danh sách catch của lần gọi phương thức lúc đăng ký (kể cả nằm sau `<return>`) và quét đầu tiên khi lỗi thoát khỏi thân phương thức, trước khi lan ra điểm gọi (xem `CATCH.md`).
## Danh tính, sao chép và truyền instance

- **Danh tính:** một instance là một đối tượng duy nhất với các ô trường riêng. So sánh bằng nhau của instance là **theo danh tính** (**quyết định thiết kế**): bằng nhau chỉ khi cùng một instance, không phải hai instance có trường bằng nhau; so sánh thứ tự trên instance là `TypeError`; truthiness của instance đang tồn tại là đúng (TYPE.md).
- **Truyền vào hàm:** qua tham số `$<tên>` (tham chiếu) thì tham số buộc vào ô biến chứa instance ở điểm gọi - `$target~field` trong hàm đi thẳng tới cùng các ô trường, sửa/xóa bền ra ngoài. Khai báo tham số bằng tên lớp (`Monster~target`) là tham số thường: instance được **clone** (cả object và các trường) vào biến phụ của lần gọi - trường của bản phụ có địa chỉ khác, sửa trong hàm không ảnh hưởng instance gốc (quy tắc biến phụ ở MEMORY-ko.md).
- **Gán lại biến chứa instance:** `<now>(<instance khác>)>x` lắp **bản clone** của đối tượng kia vào ô của `x` (ô của `x` giữ nguyên, các ô trường mới khác trường của đối tượng nguồn); `<expr>&=x` thay hẳn biến bằng ô kết quả như mọi biến khác. Đọc một instance như giá trị trong phép toán cũng cho clone tại thời điểm đọc.
- **Không kế thừa (quyết định thiết kế):** SPEC không định nghĩa `extends`/kế thừa/giao diện/override - một instance thuộc đúng một lớp đã khai báo, phân giải phương thức chỉ tra đúng lớp đó. Generics cho class cũng không có (chỉ hàm có `@girc(T)` theo SPEC XV).

## Vòng đời và hủy instance/trường

- Instance tự hủy khi biến chứa nó rời scope, bị ghi đè bằng `<now>`/`&=` bằng giá trị khác, hoặc bị `<memory>dete` - toàn bộ ô trường con được giải phóng đệ quy theo vòng đời ở MEMORY-ko.md.
- `<memory>dete($instance~trường)` hủy đúng trường đó trong instance từ bất kỳ scope nào: trường biến mất (không còn placeholder `null` nào), truy cập lại trường đó là `MemberError`, các trường và phương thức còn lại của instance vẫn dùng bình thường. Muốn trường trở lại phải tạo instance mới - không có phép nào thêm trường vào instance đã tồn tại.
- Instance đã hủy: mọi đường `$instance~...` qua biến đã hủy là `NameError` ở gốc; qua một tham chiếu `$param` còn giữ tới instance đã hủy là `MemberError`.

## Ví dụ tổng hợp

```ko
Monster !class [
    @private [
        string("Dragon")~name
        int(100)~hp

        take_damage(int~dmg) [
            <now>(hp - dmg)>hp
            <return>(hp)
        ]
    ]
]

heal($target, int~amount) [
    <now>($target~hp + amount)>$target~hp
    <return>($target~hp)
]

[
    ~Monster~m1
    int($m1~take_damage(15))~remaining_hp
    int($m1~hp)~field_hp
    <now>(remaining_hp)>$m1~hp
    int(~heal($m1, 20))~healed_hp
    <printf>^("name={$m1~name} remaining={remaining_hp} field_before_heal={field_hp} healed={healed_hp}\n")
    <memory>dete($m1~hp)
]
```

Kết quả kỳ vọng: `name=Dragon remaining=85 field_before_heal=100 healed=105` - `take_damage` chỉ sửa snapshot của lần gọi rồi trả 85 nên trường thật vẫn 100 cho tới khi main ghi `remaining_hp` vào `$m1~hp` bằng `<now>`; `heal` sửa thẳng trường thật qua `$target` nên cộng thêm 20 thành 105. Dòng `<memory>dete($m1~hp)` cuối hủy trường `hp` thật trong `m1` - sau đó đọc `$m1~hp` sẽ là `MemberError`.

## Lỗi có thể xảy ra

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| Lỗi cú pháp | thiếu `!class`; thành viên ngoài khối `@private`; trùng tên thành viên; khai báo class trong main/thân hàm; tạo instance ở phạm vi toàn cục | biên dịch (không chạy mã) |
| `NameError` | tạo instance từ tên lớp chưa khai báo; gốc đường `$` chưa khai báo hoặc biến chứa instance đã bị hủy | runtime |
| `TypeError` | tạo instance từ tên không phải lớp; ghi trường sai kiểu đã xác định của ô trường; so sánh thứ tự trên instance | runtime |
| `MemberError` | trường/phương thức không tồn tại trên lớp của instance; trường đã bị `dete`; instance qua tham chiếu đã hủy | runtime |
| `CallError` | gọi `$giá_trị~tên(...)` khi giá trị không phải instance, hoặc gọi tên thành viên không phải phương thức | runtime |
| `ArgumentError` | sai số đối số khi gọi phương thức | runtime (kiểm trước khi đánh giá đối số) |
| Lỗi lan truyền từ khởi tạo/phương thức | biểu thức khởi tạo trường lỗi lúc tạo instance; lỗi trong thân phương thức không được `<catch>` khớp bắt | runtime theo scope bao quanh điểm tạo/gọi |

## Hàm/file chịu trách nhiệm (thiết kế đích)

| File đích | Trách nhiệm | Hàm/entrypoint thiết kế |
|-----------|-------------|-------------------------|
| `src/frontend/parser.zig` | Phân tích khai báo lớp/thành viên và câu lệnh tạo instance | `parseClassDecl`, `parseClassInstantiation` |
| `src/frontend/ast.zig` | Node lớp (tên, trường, phương thức) và node khởi tạo | `ClassDef` AST, node instantiation |
| `src/semantic/resolver.zig` | Đăng ký lớp và thành viên vào bảng lớp toàn cục; kiểm tra trùng thành viên, tên lớp khi tạo instance | `registerClass` |
| `src/semantic/type_checker.zig` | Kiểm tra kiểu tham số bằng tên lớp, kiểu ghi trường, chặn khai báo class sai vị trí | `checkClassDecl` |
| `src/backend/codegen.zig` | Phát mã khởi tạo instance (cấp ô trường), phân giải và gọi phương thức, snapshot trường khi vào phương thức | `emitInstantiate`, `emitMethodCall` |
| `src/core/value.zig` | Biểu diễn lớp/instance và vòng đời của chúng (clone sâu khi sao chép, giải phóng đệ quy khi hủy/ghi đè) | `ClassDef.deinit`, `ClassInstance.deinit`, `Value.clone` |
| `src/runtime/dispatch.zig` | Định tuyến `$instance~thành_viên` tới ô trường/phương thức thật trong mã đã sinh | `resolveMember` |

Ghi chú hiện trạng (không phải chuẩn đích): parser đã có `parseClassDecl` (`src/parser.zig:729`) và `parseClassInstantiation` (375); tầng thực thi tạo instance bằng `instantiateClassByName` (`src/vm_value_ops.zig:519`), gọi phương thức qua `evaluateCall` (691) với các trường được clone vào scope lần gọi trong `callUserFunction` (543), truy cập thành viên không gọi qua `evaluateMemberAccess` (935); biểu diễn nằm ở `ClassInstance`/`ClassDef` trong `src/value.zig` (deinit ở 449/522, clone trong `Value.clone` 350). Điểm thiết kế này khóa thêm so với hiện trạng: chặn thành viên ngoài `@private`, trùng thành viên và khai báo class sai vị trí ở tầng semantic, cùng quy tắc tạo instance chỉ trong khối thực thi.

## Checklist kiểm thử

1. Khai báo: thiếu `!class`, thành viên ngoài `@private`, trùng tên thành viên, khai báo class trong main đều là lỗi cú pháp; hai khối `@private` gộp thành một tập thành viên không trùng.
2. Khởi tạo: chỉ trong main/thân hàm; mỗi instance có ô trường riêng (địa chỉ `<memory>^$obj~field` khác nhau giữa hai instance cùng lớp); khởi tạo lỗi không để lại biến; sửa trường của một instance không đổi instance kia.
3. Truy cập: đọc qua `$` cho giá trị hiện tại; `<now>` qua `$obj~field` sửa thẳng trường thật bền qua lời gọi; tên trần trong phương thức sửa snapshot và chỉ bền qua `<return>` + gán lại ở điểm gọi (mẫu `take_damage`).
4. Truyền/sao chép: tham số `$` giữ danh tính và sửa trường gốc; tham số bằng tên lớp và `<now>` chép instance khác đều cho bản clone có các ô trường khác địa chỉ; so sánh bằng nhau theo danh tính, không theo giá trị trường.
5. Vòng đời: `dete($obj~field)` hủy đúng trường đó (`MemberError` khi truy cập lại, các thành viên còn lại nguyên); hủy biến chứa instance khiến mọi đường `$` qua nó là `NameError`; rời scope giải phóng toàn bộ trường không rò rỉ.
6. Lỗi: tạo instance từ tên chưa khai báo/không phải lớp, gọi thành viên không tồn tại, gọi phương thức trên giá trị không phải instance và sai số đối số đều phát đúng lỗi ở bảng trên và bắt được bằng `<catch>` tương ứng.
