# Vòng lặp (Loop) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần VI.2 (hệ thống vòng lặp), II.2.1 (vùng `@loop`/`@also`) và XVI (dispatch tới loop engine). Đây là **thiết kế đích** cho vòng lặp của `.ko` (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**). File liên quan: điều kiện rẽ nhánh và truthiness xem `IFELSE.md`; ghi thẳng qua địa chỉ xem `NOW.md`; ô nhớ/biến phụ xem `MEMORY-ko.md`. Lưu ý cú pháp hiện hành viết thẳng `<for>...` không còn lớp bọc `**Loop**`.

## Tổng quan: hai dạng vòng lặp

| Dạng | Cú pháp | Điều kiện lặp | Biến vòng lặp |
|------|---------|---------------|---------------|
| Vòng lặp có cận (`for`) | `<for>(~<biến>=<đầu>(<bước>)?&=<cuối>) [ <thân> ]` | So sánh biến với cận cuối theo hướng của bước, kiểm trước mỗi vòng | Khai báo trong header, sống suốt vòng lặp |
| Vòng lặp while | `@loop(<điều kiện>) { <for.f.while>@also [ <thân> ] }` | Truthiness của điều kiện, đánh giá lại trước mỗi vòng kể cả vòng đầu | Không khai báo biến vòng lặp riêng |

Cả hai dạng đều là **câu lệnh** đặt trong main, thân hàm/phương thức hoặc thân của một nhánh/vòng lặp khác; thân luôn là khối `[ ]` bắt buộc. Không có dạng do-while (điều kiện luôn kiểm trước vòng đầu) và không có `break`/`continue` (xem mục Thoát vòng lặp).

## Cú pháp

```text
for_stmt   ::= "<for>(" "~" ident "=" expr [ "(" expr ")" ] "&=" expr ")" block
while_stmt ::= "@loop(" expr ")" "{" "<for.f.while>" [ "@also" ] block "}"
block      ::= "[" stmt* "]"
```

- Phần bước `(<bước>)` là tùy chọn; không có bước thì bước mặc định là `1`. Cả đầu, bước và cuối đều là **biểu thức** (không buộc là literal), đánh giá một lần lúc vào vòng (xem Logic thực thi).
- Vòng while: vùng `@loop(<điều kiện>) { ... }` chứa đúng một `<for.f.while>` (**quyết định thiết kế**); `<for.f.while>` đứng ngoài vùng `@loop` là lỗi cú pháp. Đọc tên thẻ theo từng phần: `for` là dạng vòng lặp nền - chính dạng này mang các điều kiện trong header như khởi tạo/bước/cận ở dạng `<for>(~x=<đầu>(<bước>)&=<cuối>)`; `.f` là phần chọn biến thể vòng lặp; `.while` là biến thể con trong `f` **chỉ** dùng điều kiện (đặt ở `@loop`) để quyết định vòng chạy tiếp hay dừng, không mang điều kiện khởi tạo/bước/cận riêng. Tên thẻ phải đầy đủ cả ba phần `for.f.while` - viết cụt `for.f` (thiếu `.while` ở cuối) là lỗi cú pháp. Hậu tố `@also` đánh dấu vùng tuần tự của vòng while - có hay không `@also` thì thực thi vẫn tuần tự như nhau (**quyết định thiết kế**), `@also` chỉ là chú thích vùng theo II.2.1 chứ không đổi ngữ nghĩa.
- Thiếu khối thân `[ ]`, thiếu `&=` trong header vòng for, hoặc biến vòng lặp không viết `~<tên>` là lỗi cú pháp.

### Ví dụ

```ko
<for>(~x=1&=5) [
    <printf>^("x = {x}\n")
]

<for>(~x=1(2)&=5) [
    <printf>^("Odd: {x}\n")        | 1, 3, 5
]

@loop(hp > 0) {
<for.f.while>@also [
    <printf>^("Fighting...\n")
    <now>(hp - 10)>hp
]
}
```

## Logic thực thi: vòng lặp có cận `<for>`

1. **Vào vòng:** đánh giá đầu, bước (mặc định 1) và cuối **một lần duy nhất** theo thứ tự viết, trong scope bao quanh vòng lặp. Ba giá trị đều phải là `int` - sai kiểu là `TypeError` trước vòng đầu tiên. Bước bằng 0 là **`LoopError`** (**lỗi mới định nghĩa trong tài liệu này**, bắt bằng `<catch>(`LoopError`)`) phát ngay lúc vào vòng, thân không chạy.
2. Tạo ô của biến vòng lặp trong scope của vòng lặp với giá trị đầu. Ba giá trị đầu/bước/cuối được giữ trong các ô ẩn của vòng lặp - sửa biến từng được dùng trong biểu thức cuối/bước ở trong thân **không** đổi cận đã chốt.
3. **Kiểm tra trước mỗi vòng:** bước dương thì chạy khi biến `<=` cuối; bước âm (**quyết định thiết kế:** bước âm hợp lệ để đếm ngược) thì chạy khi biến `>=` cuối. Đầu đã vượt cuối theo hướng bước thì vòng chạy **không lần nào** (không phải lỗi).
4. Chạy thân `[ ]`. Nếu thân `<return>` hoặc phát lỗi chưa bắt được thì vòng dừng và kiểm soát/lỗi lan ra ngoài như ở IFELSE.md.
5. Cộng bước vào biến vòng lặp bằng phép cộng `int` có kiểm tra tràn (TYPE.md): tràn là `OverflowError`, biến giữ giá trị trước phép cộng và vòng dừng bằng lỗi đó. Quay lại bước 3 với giá trị mới.

Vì bước 5 đọc giá trị biến **sau khi thân đã chạy**, mọi `<now>` lên biến vòng lặp trong thân đều có hiệu lực: nó ảnh hưởng cả phép kiểm tra ở bước 3 vòng sau lẫn kết quả cộng bước. Giá trị biến khi ra khỏi vòng (điều kiện sai tại bước 3) vẫn đọc được **bên trong** thân của lần lặp cuối - ra ngoài vòng lặp thì biến không còn tồn tại (mục Phạm vi).

### Ví dụ

```ko
<for>(~i=5(-1)&=1) [
    <printf>^("{i} \n")       | 5 4 3 2 1
]
<for>(~i=10&=5) [
    <printf>^("không in\n")    | 0 vòng: đầu đã vượt cuối theo bước dương mặc định
]
<for>(~i=1&=3) [
    <now>(i + 1)>i               | thân tự tăng i: cộng bước mặc định sau thân áp lên giá trị mới
    <printf>^("i={i}\n")      | chỉ in 2 rồi dừng
]
```

## Logic thực thi: vòng while `<for.f.while>`

1. Đánh giá điều kiện trong `@loop(...)` (truthiness theo IFELSE.md) trước vòng đầu tiên; sai thì thân không chạy lần nào.
2. Chạy thân `[ ]`; `<return>`/lỗi chưa bắt được dừng vòng như vòng for.
3. Đánh giá lại điều kiện - điều kiện đọc trạng thái hiện tại nên `<now>` trong thân lên các biến của điều kiện là cách chuẩn để tiến tới điểm dừng (ví dụ `hp` giảm dần ở ví dụ cú pháp). Lặp lại chừng nào điều kiện còn đúng.

Vòng while không có biến vòng lặp và không có bước tự động - tiến triển hoàn toàn do thân tự đảm bảo. **Quyết định thiết kế:** ngôn ngữ không đặt giới hạn số vòng mặc định cho cả hai dạng; vòng lặp không bao giờ thỏa điều kiện dừng là chương trình không kết thúc, runtime không tự cắt bằng timeout.

## Phạm vi biến

- **Biến vòng lặp** của `<for>` thuộc scope của vòng lặp: tồn tại từ trước vòng đầu tiên tới sau vòng cuối cùng **ở trong** thân, nhưng ra ngoài vòng lặp tên đó không còn (đọc sau vòng là `NameError` trừ khi có biến ngoài cùng tên không bị che - khi đó thấy biến ngoài).
- **Biến khai báo trong thân** tạo mới mỗi lần lặp và bị hủy khi thân kết thúc lần lặp đó (kể cả khi thân dừng giữa chừng bằng `<return>`/lỗi - phần dọn dẹp của khối vẫn chạy):

```ko
<for>(~i=1&=3) [
    int(i * 10)~scaled       | ô mới mỗi vòng, không sống sang vòng sau
    <printf>^("scaled={scaled}\n")
]
```

- **Lồng nhau:** vòng trong khai báo biến cùng tên thì che biến vòng ngoài chỉ trong thân vòng trong; vòng ngoài vẫn nguyên sau khi vòng trong kết thúc. Vòng while lồng đặt trọn vùng `@loop(...) { ... }` trong thân của vòng ngoài.
- Đích `<now>` lên biến vòng lặp từ thân là ghi thẳng vào ô vòng lặp (NOW.md) - bền qua các vòng sau như Logic thực thi mô tả.

## Thoát vòng lặp và kết hợp khác

- **Không có `break`/`continue`** trong SPEC: thoát vòng lặp sớm chỉ bằng làm điều kiện sai (while), bằng `<return>` khi vòng nằm trong hàm, hoặc bằng lỗi lan ra `<catch>` bao quanh. Nhảy qua một vòng bằng cách tự đặt điều kiện của nhánh bao quanh nội dung thân là lựa chọn thay thế khi cần bỏ qua có điều kiện.
- **`<if>` trong thân** xét lại mỗi lần lặp theo trạng thái hiện tại; `<return>` trong nhánh dừng cả hàm (ngay cả khi đang ở vòng trong cùng).
- **`<catch>` trong thân:** lỗi trong thân lần lặp được catch của thân bắt trước theo scope (IFELSE.md); lỗi ở bước 1 vào vòng (đánh giá đầu/bước/cuối, bước 0) hoặc lỗi tràn khi cộng bước lan ra `<catch>` bao quanh vòng lặp - thân không chạy nữa sau lỗi đó.
- **`<now>` và vòng lặp:** ghi lên biến ngoài từ trong thân sửa thẳng ô gốc như mọi scope khác (kể cả qua `$instance~field` và tham số `$...` - MEMORY-ko.md), bền qua các vòng sau và sau vòng lặp.
- **Thứ tự ưu tiên `{n}`** trong thân áp dụng trong phạm vi khối thân của từng lần lặp (các câu lệnh được sắp lại mỗi lần lặp theo cùng thứ tự đó).

## Tối ưu hóa vòng lặp (`loop.zig`)

Theo SPEC XVI, thân vòng lặp được đóng gói thành IR và bàn giao cho loop engine ở tầng tối ưu lúc biên dịch. **Quyết định thiết kế:** tối ưu (unroll, gộp phép tính, gợi ý thanh ghi/cache) phải **bảo toàn ngữ nghĩa quan sát được** - thứ tự tác dụng phụ của từng lần lặp, giá trị biến vòng lặp tại mỗi vòng khi thân đọc nó, và các lỗi phát sinh đúng vòng lặp của chúng. Vòng lặp mà thân đọc/sửa biến vòng lặp hoặc biến ngoài theo cách phụ thuộc vòng không được tối ưu theo cách phá vỡ các quan sát đó.

## Ví dụ tổng hợp

```ko
[
    <for>(~i=1&=5) [
        <printf>^("i={i} ")
    ]
    <printf>^("\n")

    <for>(~i=5(-1)&=1) [
        <printf>^("i={i} ")
    ]
    <printf>^("\n")

    int(25)~hp
    @loop(hp > 0) {
    <for.f.while>@also [
        <now>(hp - 10)>hp
        <if>(hp <= 10) [
            <printf>^("HP thấp: {hp}\n")
        ]
    ]
    }

    <for>(~r=1&=2) [
        <for>(~c=1&=3) [
            <printf>^("({r},{c}) ")
        ]
    ]
    <printf>^("\n")
]
```

Kết quả kỳ vọng: `i=1 i=2 i=3 i=4 i=5` rồi `i=5 i=4 i=3 i=2 i=1` trên hai dòng (mỗi `<printf>` trong thân không tự xuống dòng), vòng while in `HP thấp: 5` đúng một lần (lần lặp thứ hai đưa `hp` từ 15 xuống 5) rồi dừng ở `hp=-5` sau lần thứ ba, cuối cùng là `(1,1) (1,2) (1,3) (2,1) (2,2) (2,3)`.

## Lỗi có thể xảy ra

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| Lỗi cú pháp | thiếu khối thân `[ ]`; header thiếu `~tên`/`&=`; `<for.f.while>` ngoài vùng `@loop`; thẻ cụt `<for.f>` thiếu `.while`; vùng `@loop` chứa nhiều hơn một vòng while | biên dịch (không chạy mã) |
| `LoopError` (**lỗi mới định nghĩa trong tài liệu này**) | bước của vòng for bằng 0 | runtime lúc vào vòng, bắt bằng `<catch>(`LoopError`)` |
| `TypeError` | đầu/bước/cuối không phải `int`; điều kiện while là giá trị không có truthiness (hàm, đối tượng lỗi) | runtime |
| `OverflowError` | cộng bước tràn miền `int` | runtime, biến giữ giá trị trước phép cộng |
| `NameError` | đọc biến vòng lặp sau khi vòng kết thúc; đọc biến thân của vòng lặp đã qua | runtime khi tên được chạm tới |
| Lỗi lan truyền | lỗi trong đầu/bước/cuối lúc vào vòng, trong điều kiện while, hoặc trong thân không được `<catch>` khớp bắt | runtime theo scope bao quanh |

## Hàm/file chịu trách nhiệm (thiết kế đích)

| File đích | Trách nhiệm | Hàm/entrypoint thiết kế |
|-----------|-------------|-------------------------|
| `src/frontend/parser.zig` | Phân tích header vòng for, vùng `@loop`/`<for.f.while>`/`@also`, thân khối | `parseLoopStmt` |
| `src/frontend/ast.zig` | Node vòng lặp: loại vòng, điều kiện, init/bước/biến vòng lặp, thân | `ControlFlow` (`for_loop`/`while_loop`) |
| `src/semantic/type_checker.zig` | Kiểm tra cấu trúc vùng `@loop` và biểu thức đầu/bước/cuối (bước 0 dạng literal bắt ngay lúc biên dịch khi tĩnh được) | `checkLoopHeader` |
| `src/backend/codegen.zig` | Phát mã vòng lặp: chốt cận lúc vào, kiểm tra điều kiện mỗi vòng, cộng bước lên biến vòng lặp | `emitForLoop`, `emitWhileLoop` |
| `src/loop_engine/loop.zig` + `loop_codegen.zig` | Tối ưu IR vòng lặp và phát mã thân đã tối ưu, bảo toàn ngữ nghĩa quan sát được | pass interface trên `ir/ir.zig` |
| `src/core/value.zig` | Phép cộng bước kèm kiểm tra tràn dùng chung | `Value.add` |

Ghi chú hiện trạng (không phải chuẩn đích): parser đã phân tích vòng lặp ở `parseLoopStmt` (`src/parser.zig:559`) sinh `ControlFlow` qua `makeLoopStmt` (1342) với kind `for_loop`/`while_loop` kèm init/step/loop_var; đường fallback trong `src/vm.zig` (khối `.for_loop`/`.while_loop`) đã chạy đúng mô hình cốt lõi - gán init, đánh giá lại điều kiện bằng `toBool` trước mỗi vòng, đọc biến vòng lặp sau thân rồi cộng bước (mặc định 1). Điểm khác bản đích: đường thư viện vòng lặp native hiện tại truyền giới hạn `1_000_000_000` vòng vào engine (`src/vm.zig` khối `.for_loop`/`.while_loop`) trong khi thiết kế đích đặt ở `loop_engine/` lúc biên dịch không giới hạn số vòng theo ngữ nghĩa, và bước âm/hạn chế vùng `@loop` ở trên là quy tắc đích chưa được khóa ở parser hiện tại. Tên thẻ chấm đầy đủ `for.f.while` cũng chưa được parser hiện tại nhận (tên thẻ hiện đọc một token đơn `for`/`while`, gặp `.f` sẽ lỗi cú pháp) - phải bổ sung nhận diện tên thẻ có dấu chấm khi cài đặt đích.

## Checklist kiểm thử

1. Vòng for: cận gồm cả hai đầu; bước mặc định 1 và bước tùy chọn; bước âm đếm ngược; đầu vượt cuối chạy 0 vòng không lỗi; đầu/bước/cuối chỉ đánh giá một lần (đổi biến được dùng trong biểu thức cận ở trong thân không đổi số vòng).
2. Biến vòng lặp: cùng một ô qua các vòng (địa chỉ `<memory>^` không đổi), `<now>` lên nó trong thân ảnh hưởng vòng sau kể cả sau khi cộng bước; đọc sau vòng là `NameError`; tràn khi cộng bước là `OverflowError` và giữ giá trị trước cộng.
3. Vòng while: điều kiện sai ngay từ đầu thì thân không chạy; điều kiện đánh giá lại trước mỗi vòng kể cả vòng đầu; `<now>` giảm biến điều kiện là cách dừng chuẩn; bước 0 của vòng for là `LoopError` trước vòng đầu.
4. Phạm vi: biến thân tạo/hủy mỗi vòng (kiểm bằng không rò rỉ bộ nhớ sau nhiều vòng ở bản debug); biến vòng trong che biến vòng ngoài cùng tên rồi biến mất đúng lúc; vòng lồng chạy theo thứ tự từ ngoài vào trong.
5. Thoát và lỗi: `<return>` trong vòng dừng cả hàm; lỗi thân/cận lan đúng scope `<catch>` bao quanh và không chạy các vòng sau; không có `break`/`continue` - mọi đường thoát qua điều kiện đã kiểm.
6. Cấu trúc: `<for.f.while>` ngoài `@loop`, thẻ cụt `<for.f>` thiếu `.while`, vùng `@loop` chứa hai vòng while, header thiếu `&=` và thân thiếu `[ ]` đều là lỗi cú pháp lúc biên dịch.
