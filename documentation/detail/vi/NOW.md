# Gán tức thì (`<now>`) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần IV.6 (thay đổi trạng thái tức thì `<now>`) và III.3 (null/none). Đây là **thiết kế đích** cho `<now>` (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**). Các file liên quan: hệ thống kiểu xem `TYPE.md`; mô hình ô nhớ/địa chỉ và biến phụ xem `MEMORY-ko.md`; phạm vi/tham số xem `FUNC.md`.

## Tổng quan

`<now>` là phép **gán tại chỗ**: ghi giá trị mới thẳng vào ô nhớ (địa chỉ) của một biến **đã tồn tại**, thay thế nội dung cũ ngay trong cùng ô đó. Nó không khai báo biến mới, không tạo biến phụ cho đích và không đổi địa chỉ của biến đích.

| Khía cạnh | Quy tắc |
|-----------|---------|
| Cú pháp | `<now>(<biểu thức>)><đích>` - một câu lệnh đứng riêng, không có giá trị trả về |
| Đích | Đường lvalue đã tồn tại (biến, phần tử, trường qua `$`, tham số `$...`) - mục Đích ghi hợp lệ |
| Ô đích | Giữ nguyên ô và handle; chỉ nội dung bên trong bị thay (nội dung cũ được giải phóng đúng một lần) |
| Điều kiện đích | Chưa khai báo hoặc đã bị `<memory>dete` hủy -> `NameError`, `<now>` không tự tạo biến thay thế |
| Chuyển sang `none` | **Không** qua `<now>` - dùng `<enone>^(<tên>)` (xem mục `<now>` với `null` và `none`) |

### Ví dụ tối thiểu

```ko
int(100)~hp
<now>(hp - 10)>hp        | hp = 90, cùng ô với hp cũ
int(<memory>^hp)~addr    | addr là handle của ô hp (không đổi qua các lần <now>)
```

## Cú pháp

- Dạng chuẩn: `<now>(` rồi một biểu thức bất kỳ, đóng `)`, rồi ký tự `>` rồi **đích ghi** viết trực tiếp, không bọc ngoặc: `<now>(hp - damage)>hp`.
- Đích là một đường lvalue: tên biến thuần, đường chỉ mục (`matrix<1<0>>`, `dic{'k'}`, `records<0>{'id'}`), đường thành viên (`$obj~hp`), hoặc tên tham số. Chỉ một đích duy nhất cho mỗi `<now>` - không có chuỗi đích `<now>(v)>x>y`.
- Dấu `$` trước tên biến thường ở đích là **tùy chọn** (`<now>(v)>$x` tương đương `<now>(v)>x`); trước instance (`$m1~hp`) và trong lời gọi module thì `$` bắt buộc theo quy tắc ở MEMORY-ko.md mục Tham chiếu `$`.
- `<now>` chỉ là **câu lệnh**: không dùng được làm biểu thức (không đặt trong khai báo, phép toán hay nội suy), và không có dạng gọi `~now(...)`. Thiếu `>`, thiếu đích, hoặc đích không phải lvalue là lỗi cú pháp/kiểm tra đích (bảng lỗi ở phần 2).

### Ví dụ

```ko
int(100)~hp
<now>(90)>hp
string("Dragon")~name
<now>(name + " Jr.")>name
((1, 2), (3, 4))~matrix
<now>(99)>matrix<1<0>>        | matrix=((1, 2), (99, 4))
(1{'a'})~dic
<now>('b')>dic{2}             | thêm khóa 2 (xem mục Đích ghi)
<now>('z')>dic{1}             | ghi đè khóa đã có
```

## Logic thực thi

Một câu `<now>` chạy theo đúng thứ tự sau - thứ tự này quyết định lỗi nào xảy ra trước và trạng thái biến khi lỗi:

1. **Phân giải đích:** xác định ô đích qua chuỗi scope và đường dẫn. Tên gốc chưa khai báo hoặc đã bị `dete` -> `NameError` ngay, biểu thức bên phải **không chạy**. Mắt xích trung gian đang `null` -> `TypeError`; chỉ số ngoài phạm vi -> `IndexError`; khóa trung gian vắng -> `KeyError`. Đích đang giữ `none` -> `TypeError` ngay (bất biến, mục null/none).
2. **Đánh giá giá trị mới:** chạy biểu thức trong ngoặc tại scope hiện tại. Đích vẫn giữ nội dung cũ trong suốt bước này - đọc chính đích trong biểu thức thấy giá trị cũ (`<now>(hp - 10)>hp` trừ từ hp cũ). Lỗi ở bước này (ví dụ `DivideByZero`, `TypeError` trong phép toán) lan ra như lỗi thường và **đích không bị đụng tới**.
3. **Kiểm tra tương thích kiểu:** giá trị mới phải tương thích với kiểu đã xác định của ô đích (**quyết định thiết kế** - xem mục Kiểu của đích bên dưới). Không tương thích -> `TypeError`, nội dung cũ giữ nguyên.
4. **Thay nội dung trong ô:** giải phóng nội dung cũ của ô đúng một lần (đệ quy với container/instance), rồi lắp nội dung mới vào **cùng ô đó**. Handle/địa chỉ của đích không đổi. Cấp phát nội dung mới thất bại (`OutOfMemory`) ở bước chuẩn bị trước khi giải phóng cũ, nên đích giữ nguyên nội dung cũ khi lỗi này xảy ra.
5. Câu lệnh kết thúc, không trả giá trị. Các ô tạm sinh ra khi đánh giá biểu thức (clone, kết quả phép toán/gọi hàm) được giải phóng sau khi nội dung đã lắp vào ô đích.

Từ thứ tự trên suy ra các hệ quả thường gặp: tự gán `<now>(x)>x` là no-op về nội dung; ghi đè bằng biểu thức đọc chính biến đó luôn tính trên giá trị cũ; và một `<now>` lỗi không bao giờ để lại đích ở trạng thái nửa vời.

## Ghi thẳng qua địa chỉ: phân biệt khai báo mới, `<now>` và `&=`

Ba cách đặt/gán giá trị vào một tên biến có quan hệ khác nhau với ô nhớ - đây là điểm dễ nhầm nhất của `<now>`:

| Cách | Tên đích phải tồn tại trước? | Ô của biến sau phép | Địa chỉ (handle) |
|------|------------------------------|---------------------|------------------|
| Khai báo `int(<expr>)~x` | Không - tạo biến mới | Ô mới | Mới |
| `<now>(<expr>)>x` (dấu `$` tùy chọn) | Có - chưa có/đã hủy là `NameError` | Ô cũ của `x`, thay nội dung | **Không đổi** |
| `<expr>&=x` (gán lại thay biến) | Không bắt buộc - buộc tên vào ô kết quả | Ô kết quả của `<expr>` thay ô cũ | **Đổi** theo ô kết quả |
| `<now>(...)>$obj~field` / qua tham số `$a` | Ô trường/ô gốc phải tồn tại | Ô gốc ở scope sở hữu | Không đổi |

- `<now>` **không tạo thêm một biến mới** và không tạo biến phụ cho đích: biến phụ chỉ xuất hiện khi giá trị đi qua biên scope bằng giá trị (tham số thường, kết quả gọi hàm làm giá trị tạm...) - chi tiết ở MEMORY-ko.md mục Biến phụ qua biên scope. Khi giá trị tạm đó được lắp vào đích bằng `<now>`, đích vẫn giữ ô của nó và ô tạm bị giải phóng.
- Muốn **thay hẳn biến** (địa chỉ đổi) thì dùng `&=` hoặc khai báo lại sau `dete`, không dùng `<now>`: `<now>` chỉ thay nội dung trong ô sẵn có. Xem ví dụ đối chiếu `set99`/`set99_ref` trong MEMORY-ko.md.

## Kiểu của đích

**Quyết định thiết kế:** mỗi ô có một kiểu xác định theo các quy tắc sau, và `<now>` chỉ chấp nhận giá trị **cùng kiểu** (không ép ngầm `int`<->`freal`, `byte`<->`int`...):

- Biến khai báo với giá trị giữ chỗ có kiểu (`int(0)~age`, `string("")~name`): kiểu đó cố định cho mọi lần `<now>` sau đó.
- Biến `null` chưa có giá trị (`()~var`): lần `<now>` đầu tiên thoát khỏi `null` **định hình kiểu** của ô từ giá trị được gán; các lần sau chỉ nhận cùng kiểu đó.
- Phần tử/giá trị dict đã tồn tại trong literal: kiểu từ giá trị hiện tại của ô phần tử đó; mục dict mới tạo bằng `<now>` (xem dưới) định hình kiểu từ lần ghi đầu.
- Tham số `$a`: không có kiểu khai báo riêng - áp đúng kiểu của ô gốc được buộc (kiểu của biến/phần tử/trường ở điểm gọi).
- Ô đang giữ `none`: không chấp nhận bất kỳ giá trị `<now>` nào (`TypeError`).

## Đích ghi hợp lệ

### Biến thường và biến ở scope ngoài

- Tên trần phân giải qua chuỗi scope tới binding gần nhất nhìn thấy được - kể cả biến global khi đang trong thân hàm, nếu không bị che bởi biến cục bộ/tham số cùng tên. Có hay không `$` trước tên không đổi cách phân giải này.
- Ghi vào biến ở scope ngoài từ thân hàm vẫn ghi thẳng vào ô của biến đó (hiệu lực bền sau khi hàm trả về), trừ khi tên bị che bởi tham số/biến cục bộ - khi đó đích là ô của binding che và biến ngoài không đổi. Muốn ghi biến bị che từ scope trong, đặt tên khác cho binding trong hoặc dùng đường `$instance~field` với instance (mục dưới).

### Tham số của hàm

- **Tham số thường** `<kiểu>~<tên>`: `<now>` lên nó chỉ sửa biến phụ của lần gọi; biến ở điểm gọi không đổi (xem FUNC.md).
- **Tham số tham chiếu** `$<tên>`: `<now>` lên nó (viết `$a` hay `a` đều được) ghi thẳng vào ô gốc ở điểm gọi; xem MEMORY-ko.md mục Tham số tham chiếu.

### Phần tử list/tuple và dict

- Đường chỉ mục phải trỏ tới phần tử đang tồn tại: `<now>(99)>matrix<1<0>>` ghi vào ô phần tử đó, các phần tử khác không đổi; chỉ số ngoài phạm vi là `IndexError` (không tự nới dài dãy).
- Qua lát cắt: đích `sub<i>` (sub là view) ghi vào ô phần tử gốc tại vị trí ánh xạ `start + i*step` của backing - sửa lát cắt là sửa dãy gốc, kiểm tra kiểu lấy theo ô phần tử gốc đó (xem `LIST.md`).
- Dict: ghi vào khóa **đã có** thay nội dung ô giá trị của khóa đó. **Quyết định thiết kế:** ghi vào khóa **chưa có** (`<now>('b')>dic{2}` khi `dic` chưa chứa `2`) tạo mục mới với ô giá trị mới - khóa trung gian vắng trong đường dài hơn (`records<0>{'id'}` khi phần tử 0 chưa phải dict chứa `id`) vẫn là `KeyError`, chỉ bước cuối của dict được tạo mục.
- Kiểu khóa phải khớp kiểu khóa dict đã khai báo (SPEC III.4): ghi bằng khóa sai kiểu là `TypeError`, không tự thêm khóa khác kiểu.

### Trường của instance qua `$`

- `<now>(<giá trị>)>$obj~field`: `$` bắt buộc ở đầu đường; ghi thẳng vào ô trường thật của instance từ bất kỳ scope nào có quyền truy cập theo `@private` (MEMORY-ko.md mục Tham chiếu `$`), handle của ô trường không đổi.
- Trường không tồn tại (hoặc instance đã hủy) là `MemberError` - `<now>` không tạo trường mới cho instance.
- Phân biệt tên trường trần trong thân phương thức: đó là binding snapshot của lần gọi (FUNC.md), `<now>` lên tên trần sửa bản snapshot đó; muốn sửa trường thật từ trong phương thức thì viết đường `$instance~field` tường minh.

## `<now>` với `null` và `none`

`<now>` là một trong hai đường thoát khỏi trạng thái `null` - nhưng **không** phải đường chuyển sang `none`:

| Trước | Phép | Sau | Ghi chú |
|-------|------|-----|---------|
| Biến `null` đang tồn tại | `<now>(<giá trị>)>var` | Giá trị có kiểu của `<giá trị>` | Lần gán đầu định hình kiểu của ô (mục Kiểu của đích) |
| Biến `null` đang tồn tại | `<now>(none)>var` | **Lỗi `TypeError`, biến vẫn `null`** | Đường sai - kể cả khi biến đang `null`, `<now>` vẫn không chuyển sang `none` được |
| Biến đã có giá trị | `<now>(none)>var` | **Lỗi `TypeError`, biến giữ nguyên giá trị cũ** | Không có ngoại lệ theo trạng thái trước đó |
| Biến `null` hoặc đã có giá trị | `<enone>^(var)` | `none` | Đường chuyển đổi sang `none` duy nhất |
| Biến đang là `none` | `<now>(<bất kỳ>)>var` | **Lỗi `TypeError`** | `none` bất biến; kể cả `<now>(none)>var` cũng lỗi như mọi giá trị khác |

**Lưu ý:** `<now>(none)>var` không sai cú pháp - nó phân tích được như một phép gán thường - nhưng sai logic với mọi đích: đích không bao giờ trở thành `none` qua `<now>`, và lỗi phát sinh không đụng tới nội dung cũ (theo nguyên tắc lỗi không thay đổi đích ở mục Logic thực thi). Muốn chuyển một biến (đang `null` hay đã có giá trị) thành `none` thì dùng duy nhất `<enone>^(var)`.

### Ví dụ

```ko
[
    ()~opt
    <now>(none)>opt

    <catch>(`TypeError`) [
        <printf>^("now->none là đường sai, opt vẫn null\n")
        <now>(7)>opt
    ]
    <printf>^("opt={opt}\n")     | opt=7
    <enone>^(opt)
    <printf>^("opt={opt}\n")     | opt=none
]
```

## `<now>` với kết quả hàm

- Ghi kết quả một lời gọi vào biến đã tồn tại bằng `<now>` là **đúng ý nghĩa khi mục đích là cập nhật tại chỗ cùng một biến**: `<now>(~calculate_power(20))>total` trong chương trình mẫu tính lại `total` ngay trong ô của `total`. Kết quả lời gọi là giá trị tạm (biến phụ) trong lúc đánh giá; sau khi lắp vào ô đích, ô tạm bị giải phóng.
- Nếu mục đích là **thay biến** (địa chỉ ô đổi theo ô kết quả) thì dùng `&=` chứ không dùng `<now>`, và nếu mục đích là sửa biến ở scope gọi thì dùng tham số `$...` - cả hai đối chiếu đều có ví dụ trong MEMORY-ko.md mục Biến phụ qua biên scope. Chọn sai cách không phải lỗi cú pháp mà là sai logic theo mục đích, hệ quả quan sát được duy nhất là địa chỉ/khả năng thấy thay đổi ở scope gọi.

## Ví dụ tổng hợp

```ko
train($target) [
    <now>($target~hp - 15)>$target~hp
]

Monster !class [
    @private [
        int(100)~hp
    ]
]

[
    ~Monster~m1       | tạo instance trong main - ngoài main chỉ khai báo import/hàm/class, không tạo biến thường/object
    int(100)~hp
    int(<memory>^hp)~addr_before
    <now>(hp - 10)>hp
    int(<memory>^hp)~addr_after
    <if>(addr_before == addr_after) [
        <printf>^("<now> giữ nguyên địa chỉ ô\n")
    ]

    ~train($m1)
    int($m1~hp)~m_hp
    <printf>^("hp={hp} m1_hp={m_hp}\n")       | hp=90 m1_hp=85

    (1{'a'})~dic
    <now>('b')>dic{2}                            | thêm khóa 2
    <now>('z')>dic{1}                            | ghi đè khóa 1 tại chỗ
    <printf>^("dic={dic}\n")                  | dic={1: "z", 2: "b"}

    int(0)~age
    <now>("abc")>age
    <catch>(`TypeError`) [
        <printf>^("age giữ nguyên {age} sau khi ghi sai kiểu\n")
    ]
]
```

Kết quả kỳ vọng: in `<now> giữ nguyên địa chỉ ô`, rồi `hp=90 m1_hp=85`, rồi `dic={1: "z", 2: "b"}`, rồi `age giữ nguyên 0 sau khi ghi sai kiểu` (lần `<now>` ghi chuỗi vào ô `int` phát `TypeError` và không đụng tới `age`, lỗi được bắt bởi `<catch>` ngay trong main).

## Lỗi có thể xảy ra

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| Lỗi cú pháp | thiếu `>` hoặc đích; đích không phải lvalue (literal, biểu thức, kết quả gọi hàm); dùng `<now>` trong biểu thức; nhiều đích | biên dịch (không chạy mã) |
| `NameError` | đích (hoặc gốc đường dẫn) chưa khai báo, hoặc đã bị `<memory>dete` hủy | runtime, trước khi đánh giá giá trị mới |
| `MemberError` | trường đích không tồn tại trên instance, hoặc instance đã hủy | runtime |
| `IndexError` | chỉ số phần tử đích ngoài phạm vi | runtime |
| `KeyError` | khóa trung gian của đường dẫn vắng mặt (khóa cuối của dict được tạo mục mới thay vì lỗi) | runtime |
| `TypeError` | đích đang giữ `none`; giá trị mới lệch kiểu đã xác định của ô; `<now>(none)>đích` ở mọi trạng thái đích; mắt xích trung gian đang `null`; lỗi kiểu lan truyền từ biểu thức giá trị | runtime |
| `OutOfMemory` | không cấp phát được nội dung mới khi chuẩn bị lắp vào ô | runtime (đích giữ nguyên nội dung cũ) |

## Hàm/file chịu trách nhiệm (thiết kế đích)

| File đích | Trách nhiệm | Hàm/entrypoint thiết kế |
|-----------|-------------|-------------------------|
| `src/frontend/parser.zig` | Phân tích `<now>(<expr>)><đích>`: biểu thức giá trị và biểu thức đích | `parseNowStmt`, `makeNowStmt` |
| `src/semantic/resolver.zig` | Kiểm tra đích phải là lvalue hợp lệ và đang tồn tại (chưa khai báo/đã hủy -> lỗi đích) | `validateNowTarget` |
| `src/semantic/type_checker.zig` | Kiểm tra tương thích kiểu với kiểu đã xác định của ô đích; chặn ghi lên `none` và chặn `<now>(none)>...` | `checkNowAssignment` |
| `src/backend/codegen.zig` | Phát mã ghi thẳng: phân giải ô đích, đánh giá giá trị mới, thay nội dung trong ô (giải phóng cũ sau khi mới sẵn sàng) | `emitNow` |
| `src/core/value.zig` | Giải phóng nội dung cũ và lắp nội dung mới trong một ô; clone giá trị tạm khi cần | `Value.replaceContent`-style helper trên nền `deinit`/`clone` |
| `src/runtime/builtins.zig` | `<enone>^(<tên>)` - đường chuyển sang `none` duy nhất, đối tác của `<now>` ở mục null/none | `builtinEnone` |

Ghi chú hiện trạng (không phải chuẩn đích): đường hiện tại đã có khung - `parseNowStmt` (`src/parser.zig:807`) phân tích `<now>(expr)>target` với đích đọc dưới dạng biểu thức qua `makeNowStmt` (`src/parser.zig:1334`), và `evaluateNow` (`src/vm_value_ops.zig:1140`) đánh giá biểu thức rồi `assignValue` vào đích. Điểm chưa đạt thiết kế đích: parser hiện tại chưa khóa đích ở dạng lvalue và `evaluateNow` chưa có nhánh chặn `<now>(none)>...` cũng chưa kiểm tra kiểu đích theo mục Kiểu của đích - cả hai phải bổ sung ở tầng semantic/codegen đích như bảng trên.

## Checklist kiểm thử `<now>`

1. Ghi tại chỗ: địa chỉ (`<memory>^`) trước/sau `<now>` bằng nhau với biến thường, phần tử, trường qua `$` và tham số `$`; nội dung cũ bị giải phóng đúng một lần (kiểm bằng bộ đếm cấp phát ở bản debug).
2. Thứ tự và an toàn lỗi: đích không tồn tại/đã hủy phát `NameError` mà biểu thức giá trị không chạy (kiểm bằng tác dụng phụ in ra của biểu thức); biểu thức lỗi (`DivideByZero`...) để đích giữ nguyên; tự gán `<now>(x)>x` là no-op.
3. Kiểu: ghi sai kiểu vào ô đã xác định là `TypeError` và giữ nguyên nội dung; lần `<now>` đầu tiên thoát `null` định hình kiểu và các lần sau bị kiểu đó ràng buộc; ghi lên `none` luôn `TypeError`.
4. `null`/`none`: `<now>(none)>var` phát `TypeError` và không đổi trạng thái đích trong cả hai trường hợp đích đang `null` hay có giá trị; `<enone>^(var)` chuyển sang `none` từ cả hai trạng thái trước đó.
5. Đích đa dạng: phần tử lồng nhau, dict ghi đè khóa sẵn có và tạo khóa mới ở bước cuối (khóa trung gian vắng vẫn `KeyError`), trường qua `$instance~field` từ hàm khác, biến global từ thân hàm không bị che, tham số thường chỉ sửa biến phụ còn tham số `$` sửa ô gốc.
6. Phân biệt với thay biến: `<expr>&=x` đổi địa chỉ của `x`, `<now>(...)>x` giữ địa chỉ; `<now>` không dùng được trong biểu thức và không có giá trị trả về.
