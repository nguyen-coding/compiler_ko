# Hàm (Function) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần V (cấu trúc hàm), Phần VIII (OOP), Phần XV (generics) và Phần XVI (mô hình thực thi). Mỗi chủ đề về hàm được mô tả theo mẫu: **Cú pháp - Ví dụ - Logic thực thi - Hàm trong src chịu trách nhiệm - Lỗi có thể xảy ra**; điểm nào SPEC chưa nêu thì ghi **Quyết định thiết kế** tường minh như TYPE.md, vì đây là tài liệu thiết kế cho bản đích chưa cài đặt xong. Tên hàm dẫn theo `src/` hiện tại; đường dẫn đích theo cây dự án ở `file-organization.md` (trong ngoặc).

## Tổng quan: bốn cơ chế gọi khác nhau trong `.ko`

| Cơ chế | Cú pháp gọi | Nơi định nghĩa | Trả về |
|--------|-------------|----------------|--------|
| Hàm người dùng | `~<tên>(<đối số>)` | khai báo hàm ở SECTION B, đăng ký vào scope | giá trị của `<return>`, hoặc `null` nếu rơi khỏi thân hàm |
| Phương thức lớp | `$<instance>~<tên>(<đối số>)` | trong `@private [ ... ]` của lớp | như hàm người dùng |
| Hàm module đã import | `<$<alias>>(<đối số>)` sau `@import($Module)~<alias>` | module native đã nạp | giá trị module trả về |
| System tag / builtin | `<printf>^(...)`, `<len>^(...)`, `type(...)` | hệ thống, không khai báo bằng cú pháp hàm | theo từng tag (xem SPEC Phần IV) |

System tag (`<printf>`, `<input>`, `<len>`, `<encode>`, `<memory>`, `<now>`, `<enone>`) **không phải hàm**: không khai báo được, không truyền đối số kiểu hàm, và cú pháp gọi khác (dấu `^`/đặc thù từng tag). Chỉ ba cơ chế đầu là "gọi hàm" theo nghĩa của file này.

## Định nghĩa hàm

### Cú pháp

- Khai báo: `<tên>(<danh sách tham số>) [ <thân hàm> ]` đặt ở SECTION B (khai báo hàm) của file `.ko`; thân là một khối `[ ]` chứa các câu lệnh.
- Đăng ký lúc khai báo: khi câu lệnh khai báo thực thi, hàm được đăng ký vào scope hiện tại dưới tên của nó kèm thân hàm (chưa chạy thân), các `<catch>` trong hàm và scope định nghĩa (closure scope). Thân chỉ chạy khi được gọi.
- Trong thân, `<catch>(...)` đặt sau (kể cả sau `<return>`) được thu thập thành danh sách catch của hàm để quét khi có lỗi (xem mục trả về/lỗi).

### Ví dụ

```ko
calculate_power(int~base) [
    <return>(base * 2)
]

init_system_logs() [
    <printf>^("=== .KO SYSTEM INITIALIZATION ===\n")
    <return>(\True\)
]
```

### Logic thực thi

- Khai báo hàm là một câu lệnh đăng ký, không có giá trị và không chạy thân; gọi trước khi khai báo đã thực thi thì tên chưa có trong scope (xem lỗi NameError ở mục gọi hàm).
- Vì tên được đăng ký vào scope dùng chung (global) ngay tại khai báo, hai hàm gọi lẫn nhau được miễn là cả hai khai báo đã thực thi trước điểm gọi.

### Hàm trong src chịu trách nhiệm

- `src/parser.zig`: `parseFuncDecl` (501, phân tích chữ ký `tên(tham số)` và thân `[ ]`), `parseBlock` (395) -> đích: `src/frontend/parser.zig`, node `FuncDecl` ở `src/frontend/ast.zig`.
- Tầng thực thi hiện tại đăng ký `Function` (tham số, thân, catch, closure scope) vào biến của scope khi chạy khai báo; đích: `src/semantic/resolver.zig` đăng ký lúc biên dịch, `src/backend/codegen.zig` phát mã gọi.

### Lỗi có thể xảy ra

- Gọi hàm trước khi khai báo đã đăng ký: tên không có trong scope chain (xem mục Gọi hàm).
- Lỗi cú pháp ở chữ ký/thân: lỗi parse tại `parseFuncDecl`.

## Tham số

### Cú pháp

- Mỗi tham số viết `<kiểu>~<tên>` (ví dụ `int~dividend`), phân tách bằng dấu phẩy; hàm không tham số viết `()`.
- Tham số tham chiếu viết `$<tên>` **không kèm kiểu dữ liệu**, ví dụ `test($a, $b) [ ... ]`, và được trộn tự do với tham số thường `<kiểu>~<tên>`. Dấu `$` trong chữ ký là bắt buộc để đánh dấu truyền theo tham chiếu; chi tiết buộc ô xem MEMORY-ko.md mục Tham chiếu `$`.
- Thứ tự tham số là cố định theo thứ tự khai báo; gọi phải truyền đúng số lượng và đúng thứ tự.

### Ví dụ

```ko
safe_divide(int~dividend, int~divisor) [
    int(dividend / divisor)~result
    <return>(result)
]
int(~safe_divide(100, 2))~half   | half = 50
```

### Logic thực thi

- Đối số được đánh giá **tại điểm gọi, trong scope của người gọi**, từ trái sang phải, trước khi chuyển scope sang thân hàm.
- Kiểm tra số lượng đối số xảy ra **trước** khi đánh giá đối số: sai số lượng là `ArgumentError` ngay cả khi biểu thức đối số tự nó có lỗi khác.
- Tham số thường `<kiểu>~<tên>` là binding mới trong scope riêng của lần gọi, giữ giá trị đã đánh giá (clone qua biên gọi); gán lại tham số trong thân không thay đổi biến của người gọi. Biến trùng tên ở scope ngoài bị tham số che khuất trong thân hàm. **Ngoại lệ - tham số tham chiếu `$<tên>`:** không đánh giá-copy và không tạo binding chứa bản sao; tên tham số buộc trực tiếp vào ô của đối số lvalue (ô của người gọi), nên `<now>`/`<memory>dete` lên nó sửa thẳng biến gốc và bền sau khi hàm trả về. Tham số `$` không ghi kiểu kèm theo: kiểu của nó là kiểu hiện tại của ô được buộc tại mỗi lần gọi. Ô của tham số thường là một **biến phụ** riêng - địa chỉ của nó khác địa chỉ ô của đối số ở điểm gọi (kiểm bằng `<memory>^`, xem MEMORY-ko.md).
- Kiểu ghi ở tham số khai báo là ràng buộc tường minh: bản đích kiểm tra tĩnh ở `semantic/type_checker.zig`; hiện tại `callUserFunction` gắn giá trị đã đánh giá vào binding mà không ép kiểu, nên lệch kiểu phát hiện khi dùng trong phép toán (strict typing -> `TypeError`).

### Hàm trong src chịu trách nhiệm

- `src/vm_value_ops.zig`: `callUserFunction` (543) - kiểm tra `args.len != func.params.len` rồi mới đánh giá từng đối số bằng `evaluateExpression` (22) và `put` vào scope mới; bản giá trị-đã-đánh-giá `callUserFunctionValues` (617) làm điều tương tự -> đích: `src/backend/codegen.zig` (phát lời gọi và khung ngăn xếp), `src/semantic/type_checker.zig` (kiểm tra số lượng/kiểu tĩnh).
- `src/parser.zig`: `parseFuncDecl` (501) phân tích danh sách tham số `<kiểu>~<tên>` và `$<tên>` -> đích: `src/frontend/parser.zig`.

### Lỗi có thể xảy ra

- `ArgumentError`: số đối số truyền vào khác số tham số khai báo ("Argument count mismatch").
- `TypeError`: đối số lệch kiểu với tham số khi giá trị được dùng trong phép toán không tương thích (strict typing, không ép ngầm).
- `TypeError`: truyền đối số không phải lvalue (literal, biểu thức, kết quả gọi hàm) cho tham số tham chiếu `$<tên>` - tham số `$` chỉ buộc được vào một ô đang tồn tại.

## Giá trị trả về và `<return>`

### Cú pháp

- `<return>(<biểu thức>)` là một câu lệnh đặt trong thân hàm (thường là câu cuối của nhánh, có thể đặt ngay trước `<catch>` như trong `safe_divide`).
- Không có khai báo kiểu trả về trong chữ ký; kiểu trả về là kiểu của biểu thức trong `<return>` đang được thực thi.

### Ví dụ

```ko
calculate_crit_damage(int~base_dmg) [
    int((base_dmg + 5) * 2)~crit_dmg
    <return>(crit_dmg)
]
int(~calculate_crit_damage(50))~final_strike   | 110
```

### Logic thực thi

- `<return>` dừng thân hàm ngay tại điểm đó: các câu lệnh còn lại trong khối không chạy; giá trị biểu thức trở thành kết quả của lời gọi.
- Nhiều `<return>` trong các nhánh khác nhau là hợp lệ; nhánh nào thực thi trước thì giá trị của nhánh đó thắng.
- Rơi khỏi cuối thân mà không gặp `<return>`: hàm trả `null`. Dùng kết quả `null` đó như một giá trị sẽ lỗi như biến `null` chưa gán (xem TYPE.md mục `null`); gọi hàm chỉ để lấy hiệu ứng phụ (in, ghi file) thì bỏ qua kết quả này được.

### Hàm trong src chịu trách nhiệm

- `src/vm_value_ops.zig`: `callUserFunction` (543) - vòng lặp thân dừng khi `has_returned`, kết quả lấy bằng `self.return_value orelse Value{ .null = {} }` khi rơi khỏi thân, rồi khôi phục trạng thái của người gọi (`has_returned`/`return_value`/`has_error`/`current_scope`/`current_function` đã lưu trước khi gọi); `callUserFunctionValues` (617) tương tự -> đích: `src/backend/codegen.zig` (phát lệnh return và khôi phục khung).
- `src/parser.zig`: `parseReturnStmt` (701) -> đích: `src/frontend/parser.zig`.

### Lỗi có thể xảy ra

- Không có lỗi riêng cho `<return>`; giá trị trả về lệch kiểu kỳ vọng phát hiện ở điểm dùng (ví dụ gán `int(~f())~x` khi `f` trả `string` -> `TypeError`) hoặc bởi type checker ở bản đích.

## Gọi hàm người dùng

### Cú pháp

- Gọi như biểu thức: `~<tên>(<đối số>)` - dấu `~` trước tên là bắt buộc trong cú pháp gọi hàm người dùng.
- Lời gọi là một biểu thức: nằm trong khai báo (`int(~f(x))~y`), trong `<now>(~f(x))>y`, trong điều kiện, làm đối số của lời gọi khác, hoặc đứng riêng như một câu lệnh (bỏ kết quả).

### Ví dụ

```ko
int(~calculate_power(10))~total
<now>(~calculate_power(20))>total
booling(~init_system_logs())~is_ready
```

### Logic thực thi

1. Tra tên trong chuỗi scope: tìm biến mang tên hàm; không có thì lỗi tên (xem mục lỗi). Giá trị tìm được phải là `Function` mới gọi được.
2. Kiểm tra số đối số bằng số tham số khai báo (trước khi đánh giá đối số).
3. Đánh giá các đối số trong scope của người gọi, trái sang phải.
4. Tạo scope mới của lần gọi, cha là **closure scope** - scope nơi hàm được khai báo (lexical scoping: thân hàm nhìn thấy biến của scope định nghĩa, không nhìn thấy biến cục bộ của người gọi trừ khi chúng nằm trên chuỗi scope đó).
5. Gắn các tham số vào scope mới (tham số thường gắn giá trị đã đánh giá vào ô của biến phụ mới, địa chỉ khác ô đối số; tham số `$...` buộc thẳng vào ô của đối số lvalue, không clone và giữ nguyên địa chỉ); chạy thân; `<return>` hoặc hết thân thì kết thúc (xem mục trả về).
6. Dọn scope của lần gọi và khôi phục toàn bộ trạng thái của người gọi (scope hiện tại, cờ đã-trả-về, giá trị trả về, cờ lỗi, hàm hiện tại dùng cho hiển thị tiến trình) rồi trả kết quả về biểu thức gọi.

### Hàm trong src chịu trách nhiệm

- `src/vm_value_ops.zig`: `evaluateCall` (691, phân nhánh gọi hàm người dùng/phương thức/builtin/module), `callUserFunction` (543), `callUserFunctionValues` (617), `evaluateExpression` (22, đánh giá đối số), `evaluateIdentifier` (100, tra tên) -> đích: `src/backend/codegen.zig` + `src/runtime/dispatch.zig`.
- `src/value.zig`: kiểu `Function` và `Function.deinit` (429); `Scope.init` (478) / `Scope.deinit` (488) cho scope của lần gọi -> đích: `src/core/value.zig`, `src/semantic/symbol_table.zig`.
- `src/parser.zig`: `parsePrimaryExpr` (1258) phân tích biểu thức gọi `~tên(...)` -> đích: `src/frontend/parser.zig`.

### Lỗi có thể xảy ra

- Lỗi tên khi chưa khai báo/tra không ra: `evaluateCall` trả `error.UndefinedFunction`, được ánh xạ sang tên lỗi `.ko` qua `zigErrorToKoType` (`src/vm_value_ops.zig:1246`); đọc biến chưa tồn tại cũng đi qua `error.UndefinedVariable` -> `NameError` cùng cơ chế.
- `CallError`: gọi một giá trị không phải hàm ("Cannot call non-function").
- `ArgumentError`: sai số lượng đối số (kiểm tra trước khi đánh giá đối số).
- Lỗi trong thân hàm lan truyền ra điểm gọi trừ khi được `<catch>` khớp xử lý (xem mục lỗi và walkthrough `safe_divide` ở phần 2).

## Phạm vi, đệ quy và vòng đời của lần gọi

### Cú pháp liên quan

- Khai báo hàm chỉ ở SECTION B (phạm vi global) theo bố cục file chuẩn hóa ở SPEC XVII.1; trang bị tên hàm vào scope global nên mọi khối (main, hàm khác, lớp) gọi được sau khi khai báo đã thực thi.

### Ví dụ

```ko
fact(int~n) [
    <if>(n <= 1) [ <return>(1) ]
    <return>(n * ~fact(n - 1))
]
int(~fact(5))~r                | r = 120
```

### Logic thực thi

- Đệ quy trực tiếp dùng được: tên hàm đã đăng ký trong closure scope (global) nên thân hàm tra lại chính nó qua chuỗi scope cha.
- Mỗi lần gọi có scope riêng và trạng thái đã lưu/khôi phục độc lập, nên các lần gọi đệ quy không giẫm lên nhau; biến cục bộ của lần gọi trong không thay đổi biến của lần gọi ngoài.
- **Quyết định thiết kế:** không bảo đảm tối ưu đuôi (tail-call): đệ quy đuôi vẫn tốn một khung mới cho mỗi lần gọi. Không có giới hạn độ sâu đệ quy trong ngôn ngữ; đệ quy vô hạn làm tràn ngăn xếp của tiến trình đã biên dịch và không bắt được bằng `<catch>`.
- Khi lần gọi kết thúc (kể cả qua `<catch>`), scope của nó được giải phóng (`deinit` + hủy) - biến cục bộ không sống sót qua lần gọi.

### Hàm trong src chịu trách nhiệm

- `src/vm_value_ops.zig`: `callUserFunction` (543) tạo scope con với cha là `func.closure_scope`, lưu/khôi phục `prev_scope`, `prev_has_returned`, `prev_return_value`, `prev_has_error`, `prev_error_type`, `prev_function` quanh thân hàm, gọi `exposeProcess()` để cập nhật hiển thị tiến trình `file:main-func` (SPEC Phần XIII) -> đích: `src/backend/codegen.zig` (phát khung gọi), `src/semantic/symbol_table.zig`.
- `src/value.zig`: `Scope.init` (478, gắn scope cha), `Scope.getVariable` (tra chuỗi cha), `Scope.deinit` (488) -> đích: `src/semantic/symbol_table.zig`.

### Lỗi có thể xảy ra

- Tràn ngăn xếp do đệ quy vô hạn/quá sâu (quyết định thiết kế ở trên - lỗi ở mức tiến trình, không bắt bằng `<catch>`).
- Lỗi tên/`ArgumentError`/`TypeError` như ở các mục trên, phát sinh trong từng khung đệ quy.

## Hàm như giá trị, lambda và hàm lồng nhau

### Logic thực thi

- **Quyết định thiết kế:** `.ko` không có cú pháp lambda/hàm ẩn danh và không có cú pháp hàm lồng nhau. `Value.function` tồn tại ở tầng biểu diễn (một định nghĩa đã đăng ký in được dưới dạng `<function <tên>>`), nhưng ngôn ngữ chỉ gọi qua tên bằng `~<tên>(...)` - không truyền hàm làm đối số bằng tên trần và không lưu hàm vào biến để gọi sau qua cú pháp của SPEC hiện tại. Cần truyền hành vi thì mô hình hóa bằng một hàm top-level nhận dữ liệu tường minh, hoặc phương thức lớp (phần 2).

### Hàm trong src chịu trách nhiệm

- `src/value.zig`: biến thể `.function` của `Value`, `Function.deinit` (429), in bằng `Value.print` (63) -> đích: `src/core/value.zig`.
- `src/vm_value_ops.zig`: `evaluateCall` (691) là điểm duy nhất thực thi lời gọi hàm người dùng/phương thức - không có đường gọi một giá trị hàm tùy ý lấy từ biến trong cú pháp hiện tại -> đích: `src/backend/codegen.zig`.

## Phương thức của lớp

### Cú pháp

- Khai báo phương thức bên trong `@private [ ... ]` của lớp, cú pháp giống hệt khai báo hàm thường (tham số `<kiểu>~<tên>`, thân `[ ]`, `<return>` tùy chọn) - SPEC Phần VIII.
- Khởi tạo instance: `~<TênLớp>~<tên>` (ví dụ `~Monster~m1`); thân hàm khởi tạo không có cú pháp constructor riêng trong SPEC - khởi tạo trường bằng khai báo trường trong lớp hoặc phương thức setup gọi tay sau khi tạo (mẫu `setup_player()`).
- Gọi phương thức: `$<instance>~<tên>(<đối số>)`; đọc trường: `$<instance>~<tên>`; truy cập thành viên không kèm `()` trả giá trị của thành viên đó (trường, hoặc chính phương thức gắn với instance).
- Trong thân phương thức, trường truy cập bằng tên trần như biến thường (`hp`, `name`) - các tên này là bản sao trường của instance được nạp vào scope lần gọi (xem logic thực thi).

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
int($m1~hp)~current_hp
```

### Logic thực thi

- Gọi `$instance~method(args)`: tra instance, lấy định nghĩa phương thức từ lớp của nó, kiểm tra số đối số, đánh giá đối số trong scope người gọi - rồi vào cùng một đường gọi hàm như hàm người dùng.
- Trước khi chạy thân, **toàn bộ trường của instance được clone vào scope của lần gọi** cùng với các tham số: thân đọc/ghi trường qua các binding đó; giá trị trả về qua `<return>` là cách người gọi nhận kết quả mới (như `remaining_hp` ở ví dụ). Ô snapshot này là biến phụ có địa chỉ khác ô trường thật trong instance (`<memory>^hp` của tên trần khác `<memory>^$instance~hp`).
- Phương thức không có tham số instance tường minh trong cú pháp khai báo; instance được truyền qua ngữ cảnh lần gọi (`instance` trong `callUserFunction`).

### Hàm trong src chịu trách nhiệm

- `src/vm_value_ops.zig`: `evaluateCall` (691, nhánh class instance: phân giải `$instance~method`, lỗi `MemberError`/`CallError`), `callUserFunction` (543, nhận thêm `instance` để clone trường vào scope), `callUserFunctionValues` (617), `evaluateMemberAccess` (935, `$instance~thành_viên` không gọi), `instantiateClassByName` (519, tạo instance) -> đích: `src/backend/codegen.zig`, `src/runtime/dispatch.zig`.
- `src/value.zig`: `ClassInstance.deinit` (449), `ClassDef.deinit` (522), nhánh `.class_instance` trong `Value.clone` (350) và `Value.print` (63) -> đích: `src/core/value.zig`.
- `src/parser.zig`: `parseClassDecl` (729), `parseClassInstantiation` (375) -> đích: `src/frontend/parser.zig`, `src/semantic/resolver.zig` (đăng ký lớp/phương thức).

### Lỗi có thể xảy ra

- `MemberError`: trường/phương thức không tồn tại ("Method not found" / "Member not found").
- `CallError`: gọi phương thức trên giá trị không phải instance ("Cannot call method on non-object").
- `ArgumentError`: sai số đối số của phương thức. `TypeError`: truy cập thành viên trên kiểu không hỗ trợ; đọc trường đang `null`.

## Phân biệt gọi hàm / builtin / module / system tag khi thực thi

### Logic thực thi theo cơ chế gọi

- **Hàm người dùng `~f(...)`**: tra tên trong scope chain, bắt buộc là `Function`, kiểm tra `ArgumentError`, đánh giá đối số, tạo scope con theo closure scope (mục Gọi hàm người dùng).
- **Phương thức `$o~f(...)`**: như trên cộng thêm nạp trường của instance vào scope lần gọi.
- **Hàm module `<$alias>(...)`**: sau `@import($Module)~alias`, alias giữ tham chiếu module đã nạp; lời gọi `<$alias>(...)` thực thi hàm của module đó (ví dụ `int(<$random>(1, 100))~rand_val`). Hiện tại đường này đi qua `callBuiltin` và việc nạp/chạy module ngoài có thể phát `ImportError` ("Import failed" trong `callBuiltin`); bản đích nạp module Zig native bằng `import_subsystem/loader.zig` và gọi trực tiếp từ mã sinh ra.
- **Builtin `type(...)`**: không qua khai báo, dispatch theo tên trong `callBuiltin` và system tag `<type>`; ánh xạ tên kiểu qua `valueTypeName` (`src/vm_value_ops.zig:1031`).
- **System tag `<printf>^...`**: không phải lời gọi hàm - vào `evaluateSystemTag`; tên tag không tồn tại phát `UnknownSystemTag`. `<now>`, `<enone>`, `<memory>`, `<encode>`, `<len>`, `<input>` là các tag có xử lý riêng theo SPEC Phần IV, không đăng ký được bằng cú pháp hàm.

### Hàm trong src chịu trách nhiệm

- `src/vm_value_ops.zig`: `evaluateCall` (691, phân nhánh theo loại giá trị được gọi), `callBuiltin` (1155, builtin gồm module được import), `evaluateSystemTag` (1050, các `<tag>`; tên lạ -> `UnknownSystemTag` dòng 1118), `zigErrorToKoType` (1246, chuẩn hoá tên lỗi Zig thành tên lỗi `.ko` để `<catch>` khớp) -> đích: `src/backend/codegen.zig` (phát lời gọi), `src/runtime/builtins.zig`, `src/runtime/dispatch.zig`, `src/import_subsystem/loader.zig`.
- `src/parser.zig`: `parseSystemTagExpr` (1262), `parseSystemTagName` (1190), `parseCall` qua `parsePrimaryExpr` (1258) -> đích: `src/frontend/parser.zig`.

### Lỗi có thể xảy ra

- `UnknownSystemTag`: dùng `<tag>` không được hỗ trợ.
- `ImportError`: module được import nạp/chạy thất bại ở đường builtin hiện tại.
- `UndefinedFunction`/`NameError`: gọi tên chưa đăng ký (ánh xạ qua `zigErrorToKoType`).

## Generics: `@girc(T)`

### Cú pháp

- Đặt `@girc(T)` ngay trước một khai báo hàm; `T` là tham số kiểu (type parameter), không phải giá trị runtime.

### Ví dụ

```ko
@girc(T)
identity(T~value) [
    <return>(value)
]
int(~identity(100))~number
string(~identity("Phong"))~name
```

### Logic thực thi

- Kiểu cụ thể của `T` được suy ra từ một trong hai nguồn: (1) kiểu kỳ vọng tường minh tại điểm gọi (ví dụ khai báo `int(~identity(100))`), hoặc (2) kiểu tĩnh của đối số truyền vào.
- Mỗi kiểu cụ thể phân biệt được tạo một bản thân hàm riêng (monomorphization); kiểu chuyển sang `T` phải tương thích theo quy tắc gán thông thường của `.ko`, không ép ngầm ngoài các chuyển đổi đã định nghĩa.
- Giá trị trả về phải có kiểu tương thích với `T` đã suy ra; không suy ra được `T` một cách không mơ hồ thì biên dịch thất bại bằng lỗi kiểu.
- Trạng thái: SPEC Phần XV ghi generics **chưa cài đặt** trong compiler hiện tại - các quy tắc trên là thiết kế đích cho `semantic/type_checker.zig`, không phải hành vi đã chạy được hôm nay.

### Hàm trong src chịu trách nhiệm (đích)

- `src/semantic/type_checker.zig` (đích): suy luận `T` từ ngữ cảnh gọi/đối số, nhân bản thân hàm theo từng kiểu cụ thể, kiểm tra kiểu trả về. Hiện tại chưa có file này trong cây đích đã cài đặt.

### Lỗi có thể xảy ra

- Lỗi kiểu lúc biên dịch: không suy luận được `T`, hoặc kiểu trả về không tương thích `T` (bản đích; hiện tại cú pháp `@girc` chưa được compiler hiện tại xử lý như generics).

## Walkthrough: `safe_divide(100, 0)` bắt lỗi trong thân hàm

```ko
safe_divide(int~dividend, int~divisor) [
    int(dividend / divisor)~result
    <return>(result)

    <catch>(`DivideByZeroError`) [
        <printf>^("Division by zero error!\n")
        <return>(0)
    ]
]

int(~safe_divide(100, 0))~calc_test
<printf>^("Safe division check: {calc_test}\n")
```

1. **Đăng ký:** thực thi khai báo `safe_divide` lưu `Function{params: [dividend, divisor], body, catch_stmts: [DivideByZeroError -> thân catch], closure_scope: global}` vào scope global. Thân chưa chạy.
2. **Gọi:** điểm gọi `int(~safe_divide(100, 0))~calc_test` trong main - tra tên thấy `Function`, kiểm tra số đối số (2 = 2, qua), đánh giá đối số trong scope main được `100`, `0`.
3. **Tạo khung:** scope mới có cha là closure scope (global); gắn `dividend=100`, `divisor=0`; lưu trạng thái main (`current_scope`, cờ trả về/lỗi, `current_function`) rồi chạy thân.
4. **Phát sinh lỗi:** `dividend / divisor` đi qua `Value.div` (`src/value.zig:248`) gặp mẫu số 0 -> `error.DivideByZero`; câu lệnh khai báo `result` dừng, vòng lặp thân trong `callUserFunction` dừng vì `has_error`.
5. **Quét catch của hàm:** lỗi được chuẩn hoá thành kiểu `DivideByZeroError` (qua `zigErrorToKoType`) và so khớp lần lượt với `catch_stmts` của chính hàm - khớp catch đầu tiên: xoá trạng thái lỗi, chạy thân catch: in "Division by zero error!", `<return>(0)` đặt `return_value=0`.
6. **Trở về:** scope của lần gọi được `deinit`/hủy, trạng thái của main được khôi phục, kết quả `0` về khai báo `int(...)~calc_test`; dòng in cuối ra `Safe division check: 0`.

Đường bình thường `safe_divide(100, 2)`: bước 4 tính được `50`, `<return>(result)` thắng, không quét catch vì không có lỗi. Thứ tự "`<return>` đặt trước `<catch>` trong văn bản" không vô hiệu hoá catch - catch được lưu riêng trong `Function` lúc đăng ký và chỉ quét khi thân kết thúc với trạng thái lỗi.

## Bảng lỗi liên quan đến hàm (tổng kết)

| Lỗi | Kích hoạt bởi | Nơi phát sinh chính |
|-----|---------------|---------------------|
| `ArgumentError` | sai số lượng đối số khi gọi hàm/phương thức (kiểm tra trước khi đánh giá đối số) | `callUserFunction`/`callUserFunctionValues` (`src/vm_value_ops.zig:543/617`) |
| `CallError` | gọi giá trị không phải hàm, hoặc gọi phương thức trên thứ không phải instance | `evaluateCall` (`src/vm_value_ops.zig:691`) |
| `MemberError` | trường/phương thức không tồn tại trên instance | `evaluateCall`, `evaluateMemberAccess` (935) |
| `TypeError` | lệch kiểu đối số/tham số khi dùng; dùng kết quả `null` của hàm không `<return>`; đọc biến chưa gán trong thân | các nhánh `else` trong `src/value.zig`; `evaluateIdentifier` (100) |
| `NameError` / `UndefinedFunction` | gọi tên chưa đăng ký, đọc biến chưa tồn tại | `evaluateCall`/`evaluateIdentifier` -> `zigErrorToKoType` (1246) |
| `UnknownSystemTag` | dùng `<tag>` không được hỗ trợ (không phải lỗi hàm, liệt kê để phân biệt) | `evaluateSystemTag` (1050) |
| `ImportError` | hàm module được import nạp/chạy thất bại | `callBuiltin` (1155) ở đường hiện tại |
| Lỗi do thân hàm tự phát sinh (ví dụ `DivideByZeroError`) | lỗi trong thân không có `<return>` kịp thời | quét `catch_stmts` của hàm trong `callUserFunction`; không khớp thì lan ra điểm gọi theo quy tắc scope ở SPEC Phần IX |

## Bảng hàm trong src chịu trách nhiệm theo nhiệm vụ (tóm tắt)

| Nhiệm vụ | Hàm hiện tại trong `src/` | Đích trong cây dự án |
|----------|--------------------------|---------------------|
| Phân tích khai báo hàm, tham số, thân | `parseFuncDecl` (`src/parser.zig:501`) | `src/frontend/parser.zig` |
| Phân tích khai báo lớp/phương thức, khởi tạo instance | `parseClassDecl` (729), `parseClassInstantiation` (375) | `src/frontend/parser.zig`, `src/semantic/resolver.zig` |
| Phân tích biểu thức gọi `~f(...)`, `$o~f(...)` | `parsePrimaryExpr` (1258) | `src/frontend/parser.zig` |
| Đăng ký hàm/lớp vào scope (tầng thực thi hiện tại) | xử lý `.func_decl`/`.class_decl` trong `src/vm.zig` | `src/semantic/resolver.zig`, `src/semantic/symbol_table.zig` |
| Kiểm tra số đối số, đánh giá đối số, tạo scope lần gọi | `callUserFunction` (543), `callUserFunctionValues` (617) trong `src/vm_value_ops.zig` | `src/backend/codegen.zig`, `src/semantic/type_checker.zig` |
| Thực thi thân, `<return>`, quét `<catch>` của hàm, khôi phục trạng thái | `callUserFunction` (543) | `src/backend/codegen.zig`, `src/runtime/dispatch.zig` |
| Gọi phương thức, truy cập thành viên | `evaluateCall` (691), `evaluateMemberAccess` (935), `instantiateClassByName` (519) | `src/backend/codegen.zig`, `src/runtime/dispatch.zig` |
| Builtin và hàm module | `callBuiltin` (1155) | `src/runtime/builtins.zig`, `src/import_subsystem/loader.zig` |
| Ánh xạ lỗi Zig -> tên lỗi `.ko` cho `<catch>` | `zigErrorToKoType` (1246) | `src/runtime/dispatch.zig` |
| Vòng đời scope/biến `Function` | `Scope.init/deinit`, `Function.deinit` (`src/value.zig:429/478`) | `src/core/value.zig`, `src/semantic/symbol_table.zig` |

## Checklist khi thêm/sửa một hàm

1. Viết khai báo theo cú pháp ở mục Định nghĩa hàm (đặt ở SECTION B); nếu đổi chữ ký (tham số) thì rà mọi điểm gọi - sai số lượng là `ArgumentError` lúc chạy ở bản hiện tại, bản đích phải bắt được ở `semantic/type_checker.zig`.
2. Chạm vào parser thì sửa `parseFuncDecl` (`src/parser.zig:501`); thêm loại tham số/kiểu mới thì kèm TYPE.md (kiểu đó) và SPEC III.2/XII.
3. Cần hiệu ứng phụ/tính toán lại dùng nhiều lần thì đóng gói thành hàm thay vì lặp khối `[ ]`; kết quả cần cho điểm gọi thì `<return>` tường minh - rơi khỏi thân sẽ trả `null` như đã nêu.
4. Lỗi có thể bắt trong hàm: đặt `<catch>(...)` trong thân hàm (quét trước tại `callUserFunction`); lỗi không bắt trong hàm lan ra điểm gọi theo quy tắc scope ở SPEC Phần IX.
5. Thêm test: trường hợp thường, sai số đối số, lệch kiểu đối số, rơi khỏi thân không `<return>`, đệ quy tối thiểu, bắt lỗi bằng catch trong hàm (mẫu `safe_divide`) - đặt trong `testing/test_spec_new.zig` và smoke test `testing/test_harness.zig`.
