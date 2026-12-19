# Nhập dữ liệu (Input) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần IV.4 (cấu trúc nhập dữ liệu). Đây là **thiết kế đích** cho hệ thống nhập của `.ko` (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**). File tổ chức tổng thể xem `file-organization.md`; hệ thống xuất dữ liệu xem `PRINT.md`; hệ thống kiểu xem `TYPE.md`.

## Tổng quan

Hệ thống nhập đọc **một dòng** từ stdin mỗi lần gọi và luôn gắn kết quả vào một đích tường minh. Có ba dạng cú pháp:

| Dạng | Cú pháp | Prompt trước khi đọc | Đích nhận dữ liệu |
|------|---------|----------------------|-------------------|
| 1. Chỉ prompt | `<input>("<prompt>")` | có | không lưu (đọc và bỏ qua) |
| 2. Đọc vào biến đã khai báo | `<input>(<tên biến>)` | không | biến đã tồn tại, được ghi đè |
| 3. Prompt + đọc vào biến mới | `<input>("<prompt>")&=<kiểu>(<init>)~<tên>` | có | biến mới khai báo ngay tại câu lệnh |

- **Quyết định thiết kế:** `<input>` chỉ là **câu lệnh**, không phải biểu thức. Không có dạng `int(<input>(...))~x` hay gán giá trị trả về của `<input>` - muốn kiểu đích khác `string` thì khai báo đích bằng đúng kiểu đó ở dạng 2 hoặc 3.
- Mỗi lần `<input>` đọc đúng **một dòng**: dữ liệu kết thúc ở ký tự xuống dòng LF; cặp CRLF ở cuối dòng được coi là một dấu kết thúc duy nhất và bị loại bỏ. Nội dung dòng (kể cả khoảng trắng đầu/cuối) được giữ nguyên cho đích `string`.
- Trạng thái đích sau khi đọc thành công: biến giữ giá trị mới đọc (đã phân tích theo kiểu đích), ghi đè giá trị cũ nếu có. Đọc thất bại (`EndOfInput`/`ParseError`) để biến đích **giữ nguyên giá trị trước đó** đối với dạng 2, và không tạo biến đối với dạng 3.

### Ví dụ tối thiểu

```ko
<input>("Enter info: \n")
string("")~x
<input>(x)
<input>("Enter name: \n")&=string("")~name
<printf>^("Hello, {name}\n")
```

Với đầu vào mẫu là ba dòng `abc`, `second line`, `Phong`, đầu ra là `Hello, Phong` (dòng thứ nhất bị dạng 1 đọc và bỏ qua, dòng thứ hai ghi vào `x`, dòng thứ ba vào `name`).

## Dạng 1: chỉ prompt - `<input>("<prompt>")`

### Cú pháp

- Prompt là một literal chuỗi trong ngoặc đơn sau `<input>`, đặt ngay trước dấu đóng của câu lệnh; không có đối số thứ hai.

### Logic thực thi

- In prompt ra stdout (xử lý escape như `<printf>`, xem mục Prompt), flush đầu ra, rồi đọc một dòng từ stdin và **bỏ qua kết quả**.
- Dùng khi chỉ cần hiển thị lời nhắc rồi tiêu thụ một dòng xác nhận (ví dụ màn hình chờ "nhấn Enter"), hoặc đồng bộ luồng nhập trong kịch bản tương tác.
- Gặp EOF trước khi đọc được ký tự nào: phát `EndOfInput` như mọi lần đọc khác (mục EOF).

### Ví dụ

```ko
<input>("Press Enter to continue...\n")
<printf>^("Tiếp tục\n")
```

## Dạng 2: đọc vào biến đã khai báo - `<input>(<tên biến>)`

### Cú pháp

- Đối số là **tên biến** (định danh) đã được khai báo trước đó, không bọc ngoặc kép: `<input>(x)` khác `<input>("x")` (dạng sau là prompt chữ x theo dạng 1).
- Kiểu của biến đích quyết định cách phân tích dữ liệu đọc được (mục Đọc theo từng kiểu đích).

### Ví dụ

```ko
string("")~line
<input>(line)
<printf>^("Bạn vừa nhập: {line}\n")
int(0)~age
<input>(age)
```

### Logic thực thi

- Đọc một dòng, phân tích theo kiểu hiện tại của biến đích, rồi ghi đè biến đó. Ghi đè không cần `<now>` vì `<input>(...)` tự nó là phép gán có điều kiện đọc.
- Biến chưa được khai báo (tên đối số không tồn tại trong scope): lỗi tên `NameError` như đọc biến chưa tồn tại, không tạo biến mới ngầm.
- Biến đang là `null`/`none`: **Quyết định thiết kế:** đích phải giữ một **kiểu cụ thể** để phân tích dữ liệu - đọc vào biến `null` là `TypeError`, đọc vào biến `none` là `TypeError` (bất biến, xem TYPE.md). Muốn đọc vào biến chưa có kiểu, khai báo trước bằng giá trị mặc định theo đúng kiểu đích: `int(0)~age` rồi `<input>(age)`, hoặc dùng dạng 3.

### Lỗi có thể xảy ra

- `NameError`: tên biến đích không tồn tại.
- `TypeError`: đích là `null`/`none`, hoặc đích thuộc kiểu không đọc trực tiếp được (tuple/dict/class instance - xem mục Đọc theo từng kiểu).
- `EndOfInput` / `ParseError`: xem mục EOF và bảng lỗi.

## Dạng 3: prompt + đọc vào biến mới - `<input>("<prompt>")&=<kiểu>(<init>)~<tên>`

### Cú pháp

- Prompt nằm trong `<input>(...)`; ngay sau dấu `)` là toán tử `&=` rồi một khai báo biến đầy đủ `<kiểu>(<init>)~<tên>` - đây là một câu lệnh khai báo hoàn chỉnh, biến được tạo mới tại điểm này.
- Phần `<init>` trong cặp ngoặc của khai báo là **giá trị giữ chỗ** (theo mẫu `string("")` trong SPEC IV.4): giá trị này không được dùng làm dữ liệu, chỉ mang kiểu khai báo. **Quyết định thiết kế:** giá trị giữ chỗ vẫn phải đúng cú pháp biểu thức của kiểu đó (`string("")`, `int(0)`, `freal(0.0)`, `booling(\False\)`), nhưng kết quả cuối cùng của biến luôn là dữ liệu đọc được.
- Thiếu `&=` khi muốn khai báo mới kèm prompt là lỗi cú pháp; đặt `&=` sau dạng 2 (`<input>(x)&=...`) cũng là lỗi cú pháp.

### Ví dụ

```ko
<input>("Enter name: \n")&=string("")~name
<input>("Age: ")&=int(0)~age
<input>("Score: ")&=freal(0.0)~score
<printf>^("{name} - {age} - {score}\n")
```

Với đầu vào mẫu `Phong` / `42` / `9.5`, dòng in cuối là `Phong - 42 - 9.5`.

### Logic thực thi

1. In prompt và flush (mục Prompt).
2. Đọc một dòng; nếu `EndOfInput`/`ParseError` xảy ra thì dừng tại đây - biến đích **không được tạo**.
3. Phân tích dòng theo `<kiểu>` đã ghi; thành công thì tạo biến `<tên>` trong scope hiện tại với giá trị đó (đúng vòng đời như khai báo biến thường ở TYPE.md).

### Lỗi có thể xảy ra

- Lỗi cú pháp: thiếu `&=` hoặc khai báo đích không đúng mẫu `<kiểu>(<init>)~<tên>`.
- `EndOfInput` / `ParseError`: biến không được tạo; các câu lệnh sau trong cùng khối không chạy trừ khi lỗi được `<catch>` xử lý ở scope bao quanh.

## Đọc theo từng kiểu đích

Phần phân tích dữ liệu dùng kiểu của biến đích. Dòng đọc vào luôn là một dòng văn bản thô; việc "dịch" dòng thô thành giá trị thuộc kiểu đích như sau:

### Đích `string`

- Nhận nguyên văn cả dòng (đã loại dấu kết thúc LF/CRLF), không cắt khoảng trắng đầu/cuối, không xử lý escape: dòng `a\nb` gõ vào terminal là sáu ký tự như đã gõ. Dòng rỗng (chỉ có LF) cho chuỗi rỗng `""` hợp lệ.

### Đích `int`

- **Quyết định thiết kế:** bỏ khoảng trắng bao quanh, phần còn lại phải là số nguyên thập phân có dấu tùy chọn (`-`/`+`), không chứa ký tự khác; kết quả phải nằm trong miền `int` (xem TYPE.md) nếu không là `ParseError`. Ví dụ ` 42 ` -> `42`; `4.5`, `abc`, dòng rỗng -> `ParseError`.

### Đích `freal`

- **Quyết định thiết kế:** bỏ khoảng trắng bao quanh, phân tích theo cú pháp số thực của lexer (thập phân có/thiếu phần lẻ, số mũ `e`); `inf`/`-inf`/`nan` viết thường cũng được chấp nhận. Không phân tích được hoặc rỗng -> `ParseError`.

### Đích `booling`

- **Quyết định thiết kế:** chấp nhận `True`/`False` (không hoa thường tùy biến), `1`/`0`, `yes`/`no` (không hoa thường tùy biến); mọi nội dung khác -> `ParseError`. Khoảng trắng bao quanh được bỏ.

### Đích `byte` / `bytes`

- **Quyết định thiết kế:** đọc cả dòng; `bytes` nhận các byte UTF-8 nguyên văn của dòng làm vùng đệm (không loại trừ nội dung), `byte` chỉ nhận khi dòng đúng một ký tự đơn và lấy byte đầu tiên của ký tự đó - dòng dài hơn một ký tự là `ParseError` đối với `byte`. Muốn nhập dữ liệu nhị phân thật, dùng đọc `string`/`bytes` rồi xử lý bằng `<encode>`/`<len>` (xem PRINT.md), terminal không truyền được byte NUL qua dòng nhập thông thường.

### Đích không đọc trực tiếp được

- Tuple/list, dict, class instance, hàm: `<input>` vào các đích này là `TypeError` trong mọi trường hợp. Đọc từng phần tử bằng nhiều lần `<input>` vào biến rời rồi tự ghép, ví dụ đọc số lượng trước rồi lặp đọc từng phần tử vào biến tạm trong vòng lặp.

### Ví dụ

```ko
<input>("Age: ")&=int(0)~age
<input>("Score: ")&=freal(0.0)~score
<input>("Member (yes/no): ")&=booling(\False\)~member
<printf>^("age={age} score={score} member={member}\n")
```

Với đầu vào `42` / `9.5` / `yes`, dòng in là `age=42 score=9.5 member=True`.

## Prompt và flush

- Prompt của dạng 1 và dạng 3 xử lý escape như `<printf>` (`\n`, `\t`, `\\`, `\"`...) và được flush ra stdout **trước** khi bắt đầu đọc, nên người dùng luôn thấy lời nhắc trước khi chương trình chờ nhập.
- **Quyết định thiết kế:** prompt **không** nội suy `{...}`. Muốn chèn giá trị vào lời nhắc, in bằng `<printf>` riêng ngay trước rồi mới gọi `<input>` - ví dụ `<printf>^("HP hiện tại: {hp}. Nhập điểm: ")` rồi `<input>(score)`.
- Prompt không tự thêm ký tự xuống dòng ở cuối; muốn xuống dòng sau prompt thì tự ghi `\n` trong chuỗi prompt.
- Ngay cả dạng 2 (không prompt) cũng flush toàn bộ stdout đệm trước khi đọc, để thứ tự giữa log đã in vàdòng người dùng nhập không bị đảo khi stdout bị đệm (xem PRINT.md mục Đệm xuất).
- Câu lệnh `<input>` nào cũng ghi prompt theo nguyên tắc nguyên tử của `<printf>`: prompt dựng xong mới ghi ra một lượt.

## EOF và dòng cuối không có LF

- Mỗi lần đọc tích lũy byte cho tới khi gặp LF: LF bị loại khỏi dữ liệu trả về (kèm CR ngay trước nó nếu có - dữ liệu kết thúc CRLF).
- Gặp EOF **ngay từ đầu dòng** (chưa đọc được ký tự nào): phát `EndOfInput`. Bắt được bằng `<catch>(`EndOfInput`)`; biến đích dạng 2 giữ nguyên giá trị cũ, dạng 3 không tạo biến.
- Gặp EOF **sau khi đã đọc ít nhất một ký tự** (dòng cuối thiếu LF): dòng đó vẫn hợp lệ và được trả về như một dòng bình thường (kể cả khi chỉ có khoảng trắng). CR ở cuối trường hợp này được giữ nguyên vì không đi kèm LF.
- Dòng rỗng kết thúc bằng LF là dữ liệu hợp lệ: đích `string` nhận `""`; đích số/booling nhận dòng rỗng là `ParseError`.
- Sau khi EOF đã xảy ra, mọi lần đọc tiếp theo đều phát lại `EndOfInput` (stdin không hồi phục được). Lỗi đầu vào không được `<catch>` xử lý sẽ dừng chương trình với mã thoát 4 (nhóm lỗi đầu vào).

### Ví dụ bắt `EndOfInput`

```ko
[
    <input>("Name: ")&=string("")~name
    <printf>^("Hello, {name}\n")

    <catch>(`EndOfInput`) [
        <printf>^("Hết dữ liệu đầu vào\n")
    ]
]
```

## Nhiều lần đọc trong một chương trình

- **Quyết định thiết kế:** chương trình được đọc stdin **không giới hạn số lần**, mỗi lần `<input>` lấy dòng tiếp theo theo thứ tự. Đây là yêu cầu thiết kế đích: SPEC Phần XI ghi bản hiện tại chưa hỗ trợ `<input>` thứ hai trong một chương trình - giới hạn đó không thuộc thiết kế đích trong file này.
- Toàn bộ tiến trình dùng **một reader dùng chung** trên stdin (`runtime/input.zig` đề xuất ở mục Trách nhiệm): mỗi lần đọc chỉ tiêu thụ đúng một dòng và không đọc thừa sang dòng sau; phần dư nếu có (do cơ chế đệm theo khối của hệ điều hành/thư viện) được giữ lại nguyên vẹn cho lần đọc kế tiếp. Mỗi lần gọi tự bọc một bộ đệm mới quanh stdin là cấm vì sẽ làm mất dữ liệu đã đọc thừa.
- Đọc xen kẽ in/đọc trong vòng lặp, hàm và phương thức đều lấy dòng tiếp theo theo đúng thứ tự thực thi; flush trước khi đọc đảm bảo lời nhắc luôn xuất hiện trước dòng được nhập.

### Ví dụ đọc nhiều dòng trong vòng lặp

```ko
<for>(~i=1&=3) [
    string("")~line
    <input>(line)
    <printf>^("{i}: {line}\n")
]
```

Ba dòng nhập lần lượt được in ra kèm số thứ tự. Lưu ý `line` được khai báo lại trong mỗi vòng lặp (mỗi lần lặp là một scope mới của khối lặp).

## Lỗi có thể xảy ra khi nhập

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| Lỗi cú pháp | prompt không phải literal chuỗi; đặt `&=` sai vị trí; đích của dạng 3 không đúng mẫu `<kiểu>(<init>)~<tên>` | biên dịch (không chạy mã) |
| `EndOfInput` | EOF ngay đầu dòng cần đọc | runtime, bắt được bằng `<catch>(`EndOfInput`)` |
| `ParseError` (**lỗi mới định nghĩa trong tài liệu này**) | dòng đọc được không phân tích được theo kiểu đích (`int`/`freal`/`booling`/`byte`), kể cả số nguyên ngoài miền `int` | runtime, bắt được bằng `<catch>(`ParseError`)` |
| `TypeError` | đích là `null`/`none`; đích thuộc kiểu không đọc trực tiếp được (tuple/dict/class/hàm) | runtime |
| `NameError` | dạng 2 với tên biến chưa được khai báo | runtime |
| `IOError` | đọc từ stdin thất bại ở tầng hệ thống | runtime |
| `OutOfMemory` | dòng nhập quá dài không cấp phát được bộ nhớ | runtime |

Nhận diện dạng theo đối số: đối số **không có ngoặc kép** là biến đích (dạng 2); đối số là **literal chuỗi** là prompt (dạng 1 hoặc 3). Muốn đọc vào biến mà tên của nó nằm trong một chuỗi biến nào đó thì không có cơ chế gián tiếp qua tên chuỗi - đích luôn là định danh biến viết trực tiếp trong mã.

## Hàm/file chịu trách nhiệm (thiết kế đích)

| File đích | Trách nhiệm | Hàm/entrypoint thiết kế |
|-----------|-------------|-------------------------|
| `src/runtime/input.zig` (**file mới đề xuất**) | Reader dùng chung duy nhất cho cả tiến trình; đọc một dòng theo quy tắc LF/CRLF/EOF ở trên; phân tích dòng theo kiểu đích | `readLine`, `parseIntText`, `parseFrealText`, `parseBoolText` |
| `src/runtime/builtins.zig` | Handler `<input>` nối ba dạng cú pháp tới `input.zig`; phối hợp flush với `output.zig` trước khi đọc | `builtinInput` |
| `src/runtime/output.zig` | Flush stdout trước mọi lần đọc (xem PRINT.md) | `flushOutput` |
| `src/frontend/parser.zig` | Phân tích ba dạng `<input>`: prompt literal, biến đích, và mẫu `&=<kiểu>(<init>)~<tên>` kèm kiểm tra cú pháp | `parseInputStmt` |
| `src/core/value.zig` | Tạo `Value` kết quả từ bản đã phân tích và kiểm tra miền `int` khi parse `int` | `Value.parseInt`-style constructors |
| `src/backend/codegen.zig` | Phát mã gọi handler đọc, gắn lỗi (`EndOfInput`/`ParseError`...) vào cơ chế `<catch>` theo scope | `emitInput` |

Ghi chú hiện trạng (không phải chuẩn đích): repo hiện tại phân tích `<input>` bằng `parseInputStmt` (`src/parser.zig:884`) và đọc bằng `evaluateInput` (`src/vm_value_ops.zig:1122`), cùng helper phân tích số nguyên dùng riêng `parseSignedInt` (`src/vm_value_ops.zig:137`) - thiết kế ở file này thay thế đường đó bằng reader dùng chung và bộ phân tích theo kiểu ở `runtime/input.zig`, đồng thời bỏ giới hạn một-lần-đọc của bản hiện tại.

## Ví dụ tổng hợp

```ko
read_age() [
    <input>("Age: ")&=int(0)~age
    <return>(age)
]

safe_age() [
    int(0)~age
    <input>(age)

    <catch>(`ParseError`) [
        <printf>^("Tuổi không hợp lệ\n")
        <return>(-1)
    ]
    <return>(age)
]

[
    <input>("Name: ")&=string("")~name
    int(~read_age())~age
    int(~safe_age())~checked_age
    freal(0.0)~total
    <for>(~i=1&=2) [
        <input>("Score: ")&=freal(0.0)~score
        <now>(total + score)>total
    ]
    <printf>^("{name}: age={age} checked={checked_age} total={total}\n")
]
```

## Checklist kiểm thử hệ thống nhập

1. Ba dạng cú pháp: prompt-la-literal vs biến-đích-không-ngoặc-kép phân biệt đúng; `&=` sai vị trí là lỗi cú pháp.
2. Mỗi kiểu đích (`string`/`int`/`freal`/`booling`/`byte`/`bytes`): dòng hợp lệ, dòng rỗng, khoảng trắng bao quanh, nội dung rác gây `ParseError`, số nguyên ngoài miền là `ParseError`.
3. EOF ngay đầu dòng -> `EndOfInput` (đích dạng 2 giữ nguyên giá trị cũ, dạng 3 không tạo biến); dòng cuối thiếu LF vẫn đọc được; CRLF được xử lý, CR đơn giữa dòng được giữ.
4. Đọc nhiều dòng liên tiếp (kể cả xen kẽ printf/hàm/vòng lặp) không mất dòng nào; prompt luôn hiện trước khi chờ nhập kể cả khi stdout bị đệm.
5. Đích sai kiểu (`null`/`none`/tuple/dict/class) là `TypeError`; đích chưa khai báo ở dạng 2 là `NameError`; chương trình không bắt `EndOfInput` thì thoát với mã 4.
