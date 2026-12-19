# Rẽ nhánh điều kiện (`<if>`/`<elif>`/`<else>`) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần VI.1 (conditional branching) và II.4 (toán tử logic). Đây là **thiết kế đích** cho cấu trúc rẽ nhánh của `.ko` (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**). File liên quan: hệ thống kiểu và truthiness xem `TYPE.md`; phạm vi biến/tham số xem `FUNC.md`; mô hình ô nhớ xem `MEMORY-ko.md`. Tên file viết liền `IFELSE` theo cặp tag chính.

## Tổng quan: một chuỗi rẽ nhánh

Một **chuỗi rẽ nhánh** gồm một `<if>` mở đầu, không hoặc nhiều `<elif>`, và không hoặc một `<else>` kết thúc - viết liên tiếp nhau trong cùng một khối, mỗi nhánh là một khối `[ ]`:

```ko
<if>(hp > 0 && is_active == \True\) [
    <printf>^("Character is alive!\n")
]
<elif>(hp <= 0 %% is_active == \False\) [
    <printf>^("Character is exhausted!\n")
]
<else> [
    <printf>^("Status unknown!\n")
]
```

Chuỗi thực thi theo nguyên tắc **chọn đúng một nhánh đầu tiên thỏa mãn** (hoặc `<else>` nếu không nhánh nào thỏa) rồi bỏ qua toàn bộ phần còn lại của chuỗi - xem Logic thực thi. Chuỗi rẽ nhánh là **câu lệnh**, không phải biểu thức: nó không tạo giá trị, không đặt được trong khai báo/phép toán/nội suy. Muốn dùng kết quả rẽ nhánh làm giá trị thì rẽ nhánh bên trong thân hàm rồi `<return>`, hoặc đặt một biến trước chuỗi và `<now>` nó trong từng nhánh.

## Cú pháp

```text
chain      ::= if_stmt elif_part* else_part?
if_stmt    ::= "<if>(" expr ")[" stmt* "]"
elif_part  ::= "<elif>(" expr ")[" stmt* "]"
else_part  ::= "<else>" "[" stmt* "]"
```

- Điều kiện nằm trong cặp ngoặc đơn ngay sau thẻ; thân nhánh **bắt buộc** là khối `[ ]` - không có dạng một câu lệnh trần không ngoặc (**quyết định thiết kế**).
- `<elif>` chỉ hợp lệ ngay sau một `<if>` hoặc `<elif>` trước đó trong cùng khối; `<else>` chỉ hợp lệ ở cuối chuỗi, sau nó không có thêm `<elif>`/`<else>` nào thuộc chuỗi đó. `<elif>`/`<else>` đứng độc lập, `<else>` ở giữa chuỗi, hoặc hai `<else>` liên tiếp là lỗi cú pháp.
- Nhánh rỗng `[ ]` hợp lệ và là no-op (**quyết định thiết kế**) - hữu ích làm chỗ neo cho `<elif>`/`<else>` phía sau hoặc cho rõ chủ đích "không làm gì".
- Không có `<then>`, không có `else if` viết liền bằng chữ, và không có toán tử điều kiện ba ngôi trong SPEC - mọi rẽ nhánh đều qua chuỗi này.

## Điều kiện và truthiness

Điều kiện của `<if>`/`<elif>` là một biểu thức bất kỳ; giá trị của nó được đưa về đúng/sai duy nhất qua **truthiness**, dùng chung hàm `toBool` ở `core/value.zig` (định nghĩa đầy đủ ở TYPE.md). Không bắt buộc điều kiện phải là `booling`:

| Giá trị điều kiện | Đúng khi |
|-------------------|----------|
| `booling` | chính nó là `\True\` |
| `int` | khác 0 |
| `freal` | khác `0.0` |
| `string` / `bytes` | độ dài > 0 (rỗng là sai) |
| `byte` | khác 0 |
| Tuple / List | độ dài > 0 (dãy rỗng là sai) |
| Dict | số mục > 0 |
| `none` | luôn sai |
| Giá trị `null` do biểu thức trả về (phần tử null, hàm không `<return>`) | sai |
| Class instance | **Quyết định thiết kế:** luôn đúng khi instance tồn tại (bản hiện tại của `toBool` chưa có nhánh này và phát `TypeError` - xem Ghi chú hiện trạng) |
| Giá trị hàm, đối tượng lỗi | `TypeError` - không có truthiness |

Hai trường hợp `null` cần phân biệt: đọc một **biến `null` chưa gán** trong điều kiện phát `TypeError` ngay khi đọc tên (như mọi lần đọc biến `null`, xem TYPE.md), trong khi biểu thức trả về **giá trị `null`** (đọc phần tử đang `null`, gọi hàm rơi khỏi thân) đưa vào `toBool` thành sai mà không lỗi.

Điều kiện dùng phép so sánh/toán tử tuân thủ strict typing của TYPE.md: so sánh khác kiểu (trừ các cặp equality được phép cho list/dict/none) phát `TypeError` trong lúc đánh giá điều kiện, không tự ép kiểu.

## Toán tử `&&`, `%%` và short-circuit

Trong điều kiện, `&&` là AND logic và `%%` là OR logic. Thứ tự ưu tiên (SPEC XII): `%%` thấp nhất, rồi `&&`, rồi so sánh bằng nhau, so sánh thứ tự, cộng/trừ, nhân/chia/dư; ngoặc đơn ghi đè thứ tự này.

**Quyết định thiết kế - short-circuit bắt buộc:** `&&` ngừng ngay khi toán hạng trái là sai, `%%` ngừng ngay khi toán hạng trái là đúng; toán hạng còn lại **không được đánh giá** - không có tác dụng phụ (gọi hàm, `<now>` trong biểu thức con không tồn tại, đọc input) và không phát lỗi. Đánh giá diễn ra trái sang phải, và một chuỗi `a && b && c` dừng ở toán hạng sai đầu tiên.

Short-circuit là cơ chế bảo vệ (guard) chuẩn của `.ko`:

```ko
<if>(x != 0 && 10 / x > 1) [
    <printf>^("x khác 0 và thương lớn hơn 1\n")
]
<if>(i < <len>^(items) %% skip_check) [
    <printf>^("hợp lệ hoặc bỏ qua kiểm tra\n")
]
```

Ở câu thứ nhất với `x = 0`, vế phải `10 / x` không bao giờ chạy nên không có `DivideByZero`. Lưu ý `<len>^` trong ví dụ thứ hai là phép đo độ dài thuộc biểu thức điều kiện - vẫn tuân thủ thứ tự trái sang phải như mọi toán hạng khác.

## Logic thực thi của chuỗi

1. Đánh giá điều kiện của `<if>` rồi truthiness. Đúng -> chạy thân `<if>`, **bỏ qua toàn bộ** `<elif>`/`<else>` còn lại (điều kiện của chúng không được đánh giá).
2. Sai -> lần lượt đánh giá điều kiện từng `<elif>` theo thứ tự viết; nhánh `<elif>` đầu tiên đúng được chạy, các điều kiện sau nó không được đánh giá.
3. Không nhánh nào đúng -> chạy `<else>` nếu có; không có `<else>` thì toàn chuỗi là no-op.
4. Sau khi một nhánh đã chạy xong, thực thi tiếp tục ở câu lệnh ngay sau chuỗi trong cùng khối. Chỉ đúng **một** nhánh chạy trong mỗi lần chuỗi được thực thi.

Tác dụng phụ trong điều kiện (gọi hàm thay đổi trạng thái, đọc đầu vào qua các tag trong biểu thức con) xảy ra đúng một lần cho mỗi điều kiện được chạm tới, theo thứ tự viết - và không xảy ra cho các điều kiện bị bỏ qua ở bước 1–2.

## Lồng nhau và `<else>` thuộc nhánh nào

Chuỗi rẽ nhánh lồng nhau bằng cách đặt một chuỗi trọn vẹn bên trong khối `[ ]` của một nhánh:

```ko
<if>(a) [
    <if>(b) [
        <printf>^("a và b\n")
    ]
    <else> [
        <printf>^("a nhưng không b\n")
    ]
]
<else> [
    <printf>^("không a\n")
]
```

`<else>` đầu tiên thuộc `<if>(b)` vì nó nằm ngay sau khối của `b` và còn ở trong khối ngoài; `<else>` thứ hai thuộc `<if>(a)` vì nằm ngay sau dấu `]` đóng khối ngoài. **Quyết định thiết kế:** không có mơ hồ dangling-else - một `<elif>`/`<else>` luôn thuộc chuỗi gần nhất ở **cùng mức khối** mà nó xuất hiện; muốn đổi liên kết thì phải đặt khối `[ ]` tường minh.

## Phạm vi biến trong nhánh

Mỗi khối `[ ]` của một nhánh là một **khối có scope riêng**:

- Biến khai báo trong thân nhánh chỉ tồn tại trong nhánh đó và chỉ khi nhánh được chạy; rời khỏi nhánh (chạy xong hoặc không chạy) mọi biến của nhánh bị giải phóng (theo vòng đời scope ở MEMORY-ko.md). Đọc tên đó ở `<elif>`/`<else>` còn lại hay sau chuỗi là `NameError` như biến chưa khai báo.
- Gán qua `<now>` vào biến của scope ngoài (biến toàn cục/global, biến của main bao quanh, biến vòng lặp) từ trong nhánh sửa thẳng ô của biến đó và bền sau chuỗi - đây là cách chuẩn để một nhánh giao kết quả ra ngoài.
- Khai báo trong nhánh một tên trùng biến ngoài tạo binding che khuất chỉ trong nhánh; các nhánh `<elif>`/`<else>` còn lại không nhìn thấy binding đó lẫn nhau.

```ko
[
    int(0)~x
    <if>(x == 0) [
        int(1)~bonus
        <now>(bonus + 1)>x
        <printf>^("trong nhánh: bonus={bonus}\n")
    ] <else> [
        <printf>^("nhánh khác không thấy bonus\n")
    ]
    <printf>^("x={x}\n")   | x=2 - bonus không còn tồn tại ở đây
]
```

## Kết hợp với `<return>`, `<catch>` và vòng lặp

- **`<return>` trong nhánh** (khi chuỗi nằm trong thân hàm/phương thức): dừng hàm ngay tại điểm đó như mọi `<return>` khác, toàn bộ phần còn lại kể cả các nhánh sau không chạy - mẫu phân loại nhiều nhánh ở ví dụ tổng hợp bên dưới dùng đúng cách này.
- **`<catch>` trong nhánh:** lỗi phát sinh trong thân nhánh được quét theo scope chứa nó trước (SPEC Phần IX): `<catch>` đặt trong cùng khối/nhánh bắt trước, sau đó mới tới `<catch>` của hàm rồi global. Bản thân `<else>` **không** bắt lỗi gì - lỗi trong điều kiện hoặc trong một nhánh đang chạy sẽ hủy chuỗi và lan truyền ra ngoài, không rơi xuống `<else>` hay `<elif>` kế tiếp.
- **Trong vòng lặp:** mỗi lần lặp, chuỗi được xét lại từ đầu với điều kiện hiện tại. `<now>` lên biến điều khiển vòng lặp dạng while (`<for.f.while>`) trong một nhánh ảnh hưởng trực tiếp lần kiểm tra điều kiện kế tiếp (ví dụ hạ `hp` xuống <= 0 để thoát). Biến điều khiển của `<for>` sống suốt vòng lặp nên `<now>` lên nó trong nhánh cũng bền qua các vòng sau; biến khai báo trong thân vòng lặp tạo/hủy **mỗi lần lặp** như mọi khối khác.
- **Không có `break`/`continue`:** SPEC không định nghĩa tag thoát vòng lặp/rẽ nhánh nào khác. Thoát vòng lặp bằng cách làm điều kiện sai, bằng `<return>` (trong hàm), hoặc để lỗi lan truyền ra `<catch>` bao quanh.

## Ví dụ tổng hợp

```ko
classify(int~hp, booling~active) [
    <if>(hp > 0 && active == \True\) [
        <return>("alive")
    ]
    <elif>(hp <= 0 %% active == \False\) [
        <return>("exhausted")
    ]
    <else> [
        <return>("unknown")
    ]
]

[
    int(100)~hp
    booling(\True\)~active
    string(~classify(hp, active))~status
    <printf>^("status={status}\n")              | status=alive

    int(0)~x
    <if>(x != 0 && 10 / x > 1) [
        <printf>^("thương lớn hơn 1\n")
    ] <else> [
        <printf>^("an toàn nhờ short-circuit\n")
    ]

    <if>(hp >= 80) [
        int(5)~bonus
        <printf>^("bonus={bonus}\n")
    ]
    <printf>^("hp={hp}\n")                      | hp=100
]
```

Kết quả kỳ vọng theo thứ tự: `status=alive` (nhánh `<if>` đầu tiên đúng, `<elif>` không được đánh giá), `an toàn nhờ short-circuit` (`x=0` sai vế trái của `&&` nên `10 / x` không chạy), `bonus=5`, rồi `hp=100`.

## Lỗi có thể xảy ra

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| Lỗi cú pháp | thiếu cặp ngoặc điều kiện, thân nhánh không phải khối `[ ]`, `<elif>`/`<else>` không thuộc chuỗi nào, `<else>` ở giữa chuỗi hoặc xuất hiện hai lần, `<elif>` sau `<else>` | biên dịch (không chạy mã) |
| `TypeError` | điều kiện là giá trị hàm/đối tượng lỗi; so sánh/so sánh thứ tự khác kiểu trong điều kiện; mắt xích điều kiện đọc biến `null` chưa gán | runtime khi đánh giá điều kiện được chạm tới |
| Lỗi lan truyền từ điều kiện (ví dụ `DivideByZeroError`, `IndexError`, `KeyError`) | biểu thức điều kiện tự phát lỗi - toàn chuỗi hủy, `<elif>`/`<else>` không chạy thay thế | runtime, bắt bằng `<catch>` theo scope bao quanh |
| Lỗi lan truyền từ thân nhánh đang chạy | lỗi trong nhánh đã chọn không có `<catch>` khớp trong nhánh/hàm | runtime như trên |
| `NameError` | điều kiện/thân nhánh đọc tên chưa khai báo, hoặc đọc biến của một nhánh khác đã kết thúc | runtime |

Các lỗi ở điều kiện đã bị bỏ qua nhờ short-circuit hoặc nhờ nhánh trước đã đúng thì không phát sinh - điều kiện đó đơn giản là không được đánh giá.

## Hàm/file chịu trách nhiệm (thiết kế đích)

| File đích | Trách nhiệm | Hàm/entrypoint thiết kế |
|-----------|-------------|-------------------------|
| `src/frontend/parser.zig` | Phân tích `<if>`/`<elif>`/`<else>` và thân khối `[ ]`; khóa cấu trúc chuỗi (thứ tự elif/else) | `parseIfStmt`, `parseElifStmt`, `parseElseStmt` |
| `src/frontend/ast.zig` | Node điều khiển rẽ nhánh: điều kiện, thân từng nhánh, danh sách elif, thân else | `ControlFlow` |
| `src/semantic/type_checker.zig` | Kiểm tra cấu trúc chuỗi và biểu thức điều kiện (không bắt buộc kiểu `booling`) | `checkIfChain` |
| `src/backend/codegen.zig` | Phát mã rẽ nhánh: jump theo điều kiện đã chọn, short-circuit cho `&&`/`%%`, bỏ qua có cấu trúc phần còn lại của chuỗi | `emitIfChain`, `emitLogicalAnd`/`emitLogicalOr` |
| `src/core/value.zig` | Truthiness dùng chung cho mọi điều kiện và toán tử logic | `Value.toBool` |

Ghi chú hiện trạng (không phải chuẩn đích): repo hiện tại đã có khung - parser phân tích ba thẻ ở `parseIfStmt` (`src/parser.zig:671`), `parseElifStmt` (683), `parseElseStmt` (695); tầng thực thi ở `src/vm.zig:474` đánh giá điều kiện bằng `cond.toBool()` và phối hợp các nhánh rời bằng một cờ toàn cục `skip_elif_else`, còn `evaluateBinary` (`src/vm_value_ops.zig:128`) luôn đánh giá **cả hai** toán hạng trước khi `operator.applyBinary` tính `&&`/`%%` qua `toBool` (`src/operator.zig:15`). Ba điểm phải làm ở bản đích: (1) short-circuit cho `&&`/`%%` (hiện `x != 0 && 10/x > 1` với `x=0` vẫn phát `DivideByZero`), (2) thay cờ toàn cục bằng jump có cấu trúc theo khối (cờ đơn dễ vỡ với chuỗi lồng nhau), (3) bổ sung nhánh class instance trong `toBool` theo bảng truthiness ở trên.

## Checklist kiểm thử

1. Chọn nhánh: chỉ nhánh đầu tiên thỏa mãn chạy; điều kiện của các `<elif>` sau nhánh đã đúng không được đánh giá (kiểm bằng tác dụng phụ in/ghi trong điều kiện); không nhánh nào đúng thì chạy `<else>`, thiếu `<else>` thì no-op.
2. Short-circuit: `&&` dừng ở vế sai đầu tiên và `%%` dừng ở vế đúng đầu tiên - biểu thức nguy hiểm ở vế dư (`10 / x` với `x=0`, truy cập chỉ số ngoài phạm vi) không phát lỗi khi bị bỏ qua, và vẫn phát lỗi khi thực sự được đánh giá.
3. Truthiness từng kiểu theo bảng: `0`, `0.0`, chuỗi/dãy/dict rỗng, `none` và giá trị `null` do biểu thức trả về đều sai; biến `null` chưa gán đọc trong điều kiện là `TypeError`; giá trị hàm trong điều kiện là `TypeError`.
4. Lồng nhau và liên kết: `<else>` thuộc chuỗi gần nhất cùng mức khối trong cả hai vị trí ở ví dụ dangling-else; chuỗi lồng trong nhánh của chuỗi ngoài chọn nhánh độc lập.
5. Phạm vi: biến khai báo trong nhánh không tồn tại ở nhánh chị em và sau chuỗi; `<now>` từ trong nhánh sửa bền biến ngoài; `<return>` trong nhánh dừng hàm; lỗi trong điều kiện hủy chuỗi và không rơi xuống `<else>`.
6. Cấu trúc: `<elif>`/`<else>` lạc chỗ, `<else>` hai lần, `<elif>` sau `<else>`, thân nhánh thiếu `[ ]` đều là lỗi cú pháp lúc biên dịch.
