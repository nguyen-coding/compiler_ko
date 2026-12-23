# Ngôn ngữ .ko - Đặc tả Kỹ thuật Chính thức & Sổ tay Kiến trúc

> Tài liệu này là đặc tả chuẩn hóa của ngôn ngữ `.ko` và kiến trúc trình biên dịch của nó, được triển khai hoàn toàn bằng Zig.  
> Mục tiêu: hướng tới tương lai, độc lập với cấu trúc repository hiện tại. Trình biên dịch và runtime là một codebase Zig đơn ngôn ngữ; hai subsystem được nêu rõ ràng: subsystem import (`import.zig`) và loop engine (`loop.zig`), cả hai đều viết bằng Zig.

---

## I. KIẾN TRÚC RUNTIME & ÁNH XẠ ENGINE TARGET

Ngôn ngữ `.ko` hoạt động theo mô hình **Hybrid Execution Target Engine**.

Trình biên dịch (the conductor) nhận mã nguồn, phân tích cú pháp và phân tích nó, rồi xuất ra mã máy native. Các subsystem import và loop là các thành phần của trình biên dịch (nạp module lúc compile-time và tối ưu vòng lặp) mà kết quả của chúng được đóng gói vào binary được tạo ra, sau đó binary này thực thi trực tiếp trên CPU. Không có máy ảo và không có thực thi thông dịch tại thời điểm runtime.

### 1. Mô hình Pipeline Toán học và Sơ đồ Thực thi

$$\mathcal{P}: \text{SourceCode}_{.ko} \xrightarrow{\text{Lexer/Parser}} \text{AST} \xrightarrow{\text{ScopeResolver}} \text{EngineTarget} \xrightarrow{\text{Execution}} \text{State}'$$

```
+-------------------------------------------------------------------+
|                     High-Level Source Code (.ko)                   |
+-------------------------------------------------------------------+
                                   |
                                   v
+-------------------------------------------------------------------+
|        Abstract Syntax Analysis (Conductor / Compiler Core)        |
+-------------------------------------------------------------------+
                    /                                   \
                   /                                     \
                  v                                       v
+--------------------------+           +----------------------------+
|   Subsystem Import Engine|           |    Subsystem Loop Engine   |
|      (import.zig)       |           |         (loop.zig)         |
+--------------------------+           +----------------------------+
| - Dynamic Path Resolution|           | - Low-level Loop Unrolling |
| - Scope Table Ingestion  |           | - Cache Line Optimization  |
| - Module Signature Check |           | - CPU Counter Registers    |
+--------------------------+           +----------------------------+
```

### 2. Ánh xạ Từ khóa Đặc biệt tới Các File Thực thi Hệ thống

#### A. Thư viện Import Module: Mục tiêu Import Subsystem

- **Chỉ thị Ngôn ngữ:** `@import($<module>)~<var>`
- **File Nguồn Chịu Trách Nhiệm:** `src/installer.zig` (cài đặt) + subsystem import của Zig (`import.zig`)
- **Giải thích Đơn giản:** Hãy nghĩ subsystem import của Zig như một "Thủ thư". Khi bạn dùng từ khóa `Import` hoặc lệnh `ko module install`, nó sẽ tìm gói thư viện, xác minh tính hợp lệ của nó, biên dịch nó, và đặt vào workspace của bạn.

**Ngữ nghĩa Toán học & Kỹ thuật:**

$$\text{Import}_{\text{subsystem}}: \text{ModuleName} \times \text{VarName} \to \mathcal{S}_{\text{updated\_scope\_table}}$$

- Phân giải đường dẫn file động
- Xác minh chữ ký mã nguồn
- Nạp module động và chèn các định danh vào Scope Table

#### B. Loop Engine Hiệu năng Cao: Mục tiêu Loop Subsystem

- **Chỉ thị Ngôn ngữ:** các câu lệnh vòng lặp `<for>`, viết trực tiếp (không có cú pháp wrapper)
- **File Nguồn Chịu Trách Nhiệm:** `loop.zig` (loop engine của Zig)
- **Giải thích Đơn giản:** Hãy nghĩ `loop.zig` như một "Xe đua F1". Việc lặp lại một hành động hàng triệu lần được giao cho mã Zig biên dịch native chạy trực tiếp ở mức phần cứng CPU.

**Ngữ nghĩa Toán học & Kỹ thuật:**

$$\text{Loop}_{\text{subsystem}}: \text{IterCondition} \times \text{BodyBlock} \xrightarrow{\text{Native Zig}} \Delta \text{State}$$

- Cấp phát và tối ưu thanh ghi phần cứng CPU
- Thực thi native trực tiếp, tối ưu instruction cache line

---
## II. MÔ HÌNH LÝ THUYẾT VÀ TỪ VỰNG CÚ PHÁP CHUNG

### 1. Nguyên tắc Tách biệt Lệnh và Dữ liệu

- **Không gian Lệnh / Khối Phạm vi ($\mathcal{B}_E$):** Chỉ dùng dấu ngoặc vuông `[ ]`.
- **Không gian Dữ liệu & Tham số ($\mathcal{D}_P$):** Dùng dấu ngoặc tròn `( )` cho các tập/tham số và dấu ngoặc nhọn `{ }` cho ánh xạ Key-Value.

**Tiên đề:**

$$\mathcal{B}_E \cap \mathcal{D}_P = \emptyset$$

### 2. Các Ký hiệu Nhận dạng Đặc biệt

| Ký hiệu | Tên | Ý nghĩa | Ví dụ |
|--------|------|---------|---------|
| `~` | Sigil Định danh | Đánh dấu tên biến/hàm/lớp | `int(10)~age` |
| `< >` | Thẻ Hệ thống | Bao quanh các lệnh hệ thống | `<printf>`, `<input>`, `<len>` |
| `$` | Con trỏ Tham chiếu | Truy cập thuộc tính/phương thức trong lớp | `$p1~take_damage()` |
| `"\n"` | Ký tự Thoát Xuống dòng | Xuống dòng trong chuỗi đặt trong dấu ngoặc kép | `"Hello\n"` |
| `| |` | Phân tách Bình luận | Bị bỏ qua khi biên dịch | `| comment |` |

### 2.1 Chú thích Loại Vùng (`@`)

Ký hiệu `@` là một **sigil chỉ vai trò vùng/loại**. Nó không phải tên biến; nó khai báo một block thuộc loại vùng hay thành viên nào. `@` có nhiều vai trò tùy theo ngữ cảnh:

- `@also` — ví dụ: đánh dấu vùng vòng lặp là tuần tự.
- `@private` — ví dụ trong OOP: đánh dấu thành viên lớp là truy cập riêng tư/bị hạn chế.
- Có thể định nghĩa thêm các vai trò `@` cho các vùng khác mà không thay đổi ý nghĩa cơ bản: chú thích vai trò, không phải lưu trữ.

`@also` chỉ là ví dụ trực quan cho các vòng lặp tuần tự, không phải quy tắc rằng `@` có nghĩa là "vòng lặp". Một vòng lặp `while` được xử lý bởi quy tắc luồng điều khiển riêng của nó; các câu lệnh được đánh số như `{0}`, `{1}` có thể được dùng khi cần thứ tự thực thi rõ ràng.

**Ví dụ:**

```ko
@loop(hp > 0) {
<for.f.while>@also [
    <printf>^("Fighting...\n")
    <now>(hp - 10)>hp
]
}
```

**Ví dụ OOP:**

```ko
class Player [ 
    @private [
        int(100)~hp
    ]
]
```

### 3. Cú pháp EBNF

```
Statement          ::= VarDecl | Assignment | FuncDecl | ClassDecl | ControlFlow | MemoryOp | EncodingOp | LenOp | ExceptionHandler ;

Sigil              ::= "~" ;
SystemTagOpen      ::= "<" ;
SystemTagClose     ::= ">" ;
Comment            ::= "|" [^|]* "|" ;
NewlineEscape      ::= '"\n"' ;

Identifier         ::= [a-zA-Z_][a-zA-Z0-9_]* ;
VarDecl            ::= PrimitiveType "(" Expression ")" Sigil Identifier ;
PrimitiveType      ::= "int" | "freal" | "string" | "booling" | "byte" | "bytes" ;
EncodingOp         ::= SystemTagOpen "encode(" EncodingType ")" SystemTagClose "^(" Expression ")" ;
EncodingType       ::= "`ASCII`" | "`UTF-8`" | "`UTF-16`" ;
LenOp              ::= SystemTagOpen "len" SystemTagClose "^(" Expression ")" ;
```

Khối trên chỉ gồm các ký hiệu nền và khai báo cốt lõi; ngữ pháp tóm tắt (gồm rẽ nhánh, bắt lỗi và dạng vòng lặp rút gọn) nằm ở Phần XII, còn cú pháp chi tiết của từng cấu trúc xem các file detail tương ứng.

### 4. Hệ thống toán tử

- **Toán tử số học:** `+`, `-`, `*`, `/`, `%`
- **Toán tử logic:**
  - `&&` : AND logic
  - `%%` : OR logic

### 5. Tiên đề Phạm vi thực thi toàn cục

Các câu lệnh thực thi không được nằm tự do bên ngoài phạm vi toàn cục. Chúng bắt buộc phải nằm bên trong một Function hoặc Main Execution Block `[ ]`. Phạm vi toàn cục chỉ chấp nhận: câu lệnh Import, khai báo Function, và khai báo Class.

---

## III. HỆ THỐNG KIỂU DỮ LIỆU

### 1. Kiểu dữ liệu nguyên thủy

| Kiểu | Miền giá trị | Ví dụ |
|------|---------------|---------|
| `int` | $\mathbb{Z} \cap [-2^{63}, 2^{63}-1]$ | `int(100)~hp` |
| `freal` | $\mathbb{R}$ Độ chính xác kép | `freal(3.14159)~pi` |
| `string` | Chuỗi ký tự UTF-8 | `string("Phong\n")~name` |
| `booling` | $\mathbb{B} = \{\mathtt{\backslash True\backslash}, \mathtt{\backslash False\backslash}\}$ | `booling(\True\)~is_active` |
| `byte` | Biểu diễn nhị phân | `byte("A")~b_val` |
| `bytes` | Vùng bộ đệm Hex | `bytes(16)~empty_buf` |

### 2. Cấu trúc dữ liệu hợp thành

- Tuple / Mảng số: `(1, 2)~a`
- Mảng chuỗi: `('a', 'b')~b`
- Danh sách lồng nhau: `(1('a', 'b'))~list`
- Từ điển: `(1{'a'})~dic`

### 3. Kiểu Null và None

- **Null** là một placeholder tạm thời cho một biến **chưa được gán** giá trị:

```ko
()~var
```

  **Quy tắc cho Null:**
  - Một biến `null` **bắt buộc** phải được gán giá trị hoặc chuyển đổi sang `none` trước khi có thể được dùng trong bất kỳ thao tác nào.
  - Khi vẫn còn là `null`, biến đó **không dùng được**: không thể so sánh (`==`, `!=`, `<`, `>`, ...), không thể tham gia phép tính số học, không thể in ra dưới dạng một giá trị, và không thể truyền vào các hàm.
  - Bất kỳ nỗ lực nào dùng một `null` chưa được gán sẽ gây ra lỗi runtime `TypeError`.

  - Nếu một biến có giá trị null và vẫn chưa được gán cho tới cuối chương trình, hệ thống sẽ ném lỗi `NullUnassigned`.
- Gán giá trị phải tường minh qua `<now>`; chuyển một biến thành `none` dùng `<enone>^(<tên>)`:

```ko
<now>(value)>var        | assign a value
<enone>^(var)          | chuyển var thành none
```

- **Quyết định thiết kế:** `<now>(none)>var` không chuyển được sang `none` trong mọi trường hợp - kể cả khi `var` đang là `null` nó cũng phát sinh `TypeError` và để biến ở trạng thái `null`. Muốn chuyển một giá trị (hoặc chính biến đang `null`) thành `none` thì dùng `<enone>^(var)`.
- **None** là một giá trị rỗng bất biến **không thể được gán lại** sang một giá trị khác:

```ko
none~a
```

  **Quy tắc cho None:**
  - `none` là một sentinel cuối cùng, bất biến; một khi đã được gắn kết, nó không thể bị ghi đè.
  - `none` hỗ trợ so sánh bằng nhau (`none == none` là đúng; `none == <other>` là sai) nhưng không hỗ trợ phép tính số học hay phép so sánh thứ tự.

### 4. Cú pháp truy cập chỉ mục

Việc lập chỉ mục đọc một giá trị từ một container mà không làm thay đổi nó. Loại dấu ngoặc sẽ quyết định loại container:

- **List / tuple / string** — dấu ngoặc nhọn `< >`, chỉ mục số nguyên bắt đầu từ 0:
  - `list<0>` — phần tử đầu tiên
  - `list<i>` — phần tử tại chỉ số `i`
  - `list<1<0>>` — phần tử `0` của danh sách con được lưu tại chỉ số `1`
  - Chỉ số vượt quá phạm vi hoặc âm sẽ gây lỗi `IndexError`
  - **Lát cắt** `list<start:end:step>` — view gồm các phần tử tại `start, start+step, ... < end` (thiếu `step` mặc định 1, thiếu `start`/`end` mặc định 0/`len`); lát cắt dùng chung bộ nhớ với list gốc như slice của Zig nên sửa qua lát cắt sửa list gốc. Biên ngoài `[0, len]` là `IndexError`, `step < 1` là `RangeError`. Chỉ áp dụng cho list/tuple ở v1. Chi tiết xem `detail/vi/LIST.md`.

- **Dictionary** — dấu ngoặc nhọn `{ }`, biểu thức khóa:
  - `dic{'key'}` — giá trị được lưu dưới khóa chuỗi `"key"`
  - `dic{1}` — giá trị được lưu dưới khóa số nguyên `1` (đối với dict được khai báo là `(1{'a'})~dic`, biểu thức này cho kết quả `'a'`)
  - Khóa không tồn tại sẽ gây lỗi `KeyError`; kiểu của khóa phải khớp với kiểu khóa của dict

- **Lồng nhau / nối chuỗi** (từ trái sang phải):
  - `matrix<row<col>>` — truy cập danh sách lồng nhau
  - `table{'users'}{'name'}` — truy cập dict lồng nhau
  - `records<0>{'id'}` — list rồi đến dict

- **Dạng rút gọn legacy** `dic{1{'a'}}` là cách viết tắt cho mục ở trên; dạng chuẩn là `dic{1}`.

```ko
('a', 'b', 'c')~letters
letters<0>                       | 'a'
letters<2>                       | 'c'

(1{'a'}, 2{'b'})~dic
dic{1}                           | 'a'
dic{2}                           | 'b'
dic{'missing'}                   | KeyError

matrix = ( (1, 2), (3, 4) )
matrix<1<0>>                     | 3

(1, 2, 3, 4, 5, 6)~n
int(n<0:3>)~sub                    | (1, 2, 3) — view, ghi qua sub sửa n
n<0:6:2>                           | (1, 3, 5)
```

### 5. Kiểm tra kiểu dữ liệu

- `type(format)` đánh giá kiểu runtime của một giá trị và tự động in ra.

```ko
type("Hello")          # output: string
type(123)~a
<printf>^(a)            # output: int
```

---

## IV. HỆ THỐNG INPUT/OUTPUT, BỘ NHỚ, MÃ HÓA, ĐỘ DÀI

### 1. Cấu trúc xuất dữ liệu

```ko
<print>string^("Xin chao")f"n"
<print>[data_type]^
<printf>^("Player HP: {hp}\n")
```

### 2. Thẻ mã hóa hệ thống (`<encode>`)

```ko
<encode(`ASCII`)>^("Hello World\n")
<encode(`UTF-8`)>^("Xin chào .ko\n")
bytes(<encode(`UTF-8`)>^("Secure data\n"))~encoded_data
```

### 3. Thẻ độ dài hệ thống (`<len>`)

```ko
int(<len>^("Xin chào .ko\n"))~str_length
int(<len>^(buffer))~buf_size
int(<len>^(inventory))~item_count
```

### 4. Cấu trúc nhập dữ liệu (`<input>`)
```ko
<input>("Enter info: \n")

string("")~x
<input>(x)

<input>("Enter name: \n")&=string("")~name
```

### 5. Thao tác bộ nhớ cấp thấp (`<memory>`)

```ko
int(0)~h
<memory>^h              | Returns memory cell address

<memory>dete(h)         | Frees memory
```

### 6. Thay đổi trạng thái tức thời (`<now>`)

```ko
<now>(100)>hp
<now>(hp - damage)>hp
```

`<now>(<giá trị>)><tên>` không tạo thêm một biến mới: nó **ghi thẳng qua địa chỉ của biến đã tồn tại** - `<tên>` phải đã được khai báo, phép gán thay nội dung ngay trong ô nhớ của biến đó (handle không đổi) sau khi đánh giá xong giá trị mới. Tên chưa khai báo hoặc đã bị `<memory>dete` hủy thì phát `NameError`; `<now>` không tự tạo biến thay thế (xem `documentation/detail/vi/MEMORY-ko.md`).

`<now>` không chuyển được biến thành `none`: `<now>(none)><tên>` phát sinh `TypeError` và để biến ở trạng thái `null` - kể cả khi biến đang là `null`. Dùng `<enone>^(<tên>)` để chuyển (xem III.3).

### 7. Lõi thuật toán và mô hình bộ nhớ (Thiết kế tối ưu, Độc lập với repo)

Mục này mô tả **thiết kế thuật toán và quản lý bộ nhớ tối ưu** cho runtime `.ko`. Nó cố ý **không** phải là bản sao 1:1 của bố cục repo hiện tại; nó nêu mô hình lý tưởng hóa rồi ánh xạ mỗi khái niệm tới vị trí đích trong cây thư mục dự án (Section XVII.2) để tham khảo.

#### 7.1 Danh mục thuật toán và hiệu quả

| # | Thuật toán / Cơ chế | Mục đích (Hiệu quả) | Độ phức tạp tối ưu | Vị trí đích |
|---|------------------------|------------------|--------------------|------------------------------|
| 1 | **Quét từ vựng (dựa trên DFA)** | Chuyển đổi văn bản nguồn thành chuỗi token; phân loại sigil, system tag, comment, ký tự escape. | O(n) thời gian, O(n) token | `src/frontend/lexer.zig` (`tokenize`) |
| 2 | **Phân tích cú pháp Recursive-Descent** | Xây dựng AST từ chuỗi token theo EBNF và quy tắc độ ưu tiên; leo độ ưu tiên cho biểu thức. | O(n) thời gian, O(depth) stack | `src/frontend/parser.zig` (`parse`, `parseExpr`) |
| 3 | **Giải quyết phạm vi (Bảng ký hiệu Hash-Table)** | Đăng ký định danh vào các phạm vi lồng nhau (global/main/func/class); giải quyết tên qua tìm kiếm theo chuỗi cha. | O(1) tra cứu trung bình, O(scope depth) trường hợp xấu nhất | `src/semantic/symbol_table.zig` (`Scope`, `getVariable`) |
| 4 | **Tạo mã native (AOT)** | Hạ IR trực tiếp xuống mã máy đích; binary tạo ra thực thi trực tiếp trên CPU, liên kết với thư viện runtime native. Không thực thi qua phiên dịch lúc runtime. | Biên dịch O(n); thực thi tốc độ native | `src/backend/codegen.zig` (`emitNative`) |
| 5 | **Đại số giá trị (Thao tác nhị phân thống nhất)** | Nguồn chân lý duy nhất cho mọi phép toán nhị phân: số học, so sánh, bằng nhau, logic. Kiểm tra tràn số cho phép toán số nguyên; gõ kiểu nghiêm ngặt (không ép ngầm int↔freal). | O(1) mỗi phép toán (O(n) cho nối chuỗi) | `src/core/value.zig` (`add`, `sub`, `mul`, `div`, `rem`, `equals`, `less`, `greater`, `lessOrEqual`, `greaterOrEqual`) |
| 6 | **Ép kiểu truthiness (`toBool`)** | Chuyển đổi mọi giá trị thành boolean cho ngữ cảnh logic/luồng điều khiển (không nghiêm ngặt, khớp hành vi AST). | O(1) (O(n) cho các cấu trúc chứa) | `src/core/value.zig` (`toBool`) |
| 7 | **Quyền sở hữu bộ nhớ (Arena + GPA)** | Arena cho cấp phát lúc parse/ngắn hạn; GeneralPurposeAllocator cho giá trị sở hữu lâu dài; chuỗi `deinit` rõ ràng. | Cấp phát O(1), giải phóng hàng loạt O(n) | `src/main.zig` (arena), `src/core/value.zig`/`src/core/arena.zig` (bộ cấp phát) |
| 8 | **Sao chép giá trị** | Sao chép sâu các giá trị sở hữu (chuỗi, danh sách, dict, thực thể lớp) khi vượt qua ranh giới phạm vi. | O(size of value) | `src/core/value.zig` (`clone`) |
| 9 | **Liên kết native** | Liên kết mã máy đã tạo với thư viện runtime native (`runtime/`) thành một executable độc lập thông qua Zig build. | Liên kết O(n) | `src/backend/codegen.zig`, `build.zig` |
| 10 | **Quét ngoại lệ theo phạm vi** | Quét ngược trong phạm vi hàm/main/global để tìm handler `<catch>` khớp; thứ tự ưu tiên chuỗi từ trên xuống dưới. | O(handlers) mỗi lần throw | `src/backend/codegen.zig` (bảng handler đã tạo), `src/runtime/dispatch.zig` (hàm hỗ trợ catch native) |
| 11 | **Truy cập chỉ số/khóa** | Truy cập ngẫu nhiên vào tuple/list/chuỗi và tra dict theo khóa. | O(1) trung bình (dict), O(1) (chỉ số list) | `src/backend/codegen.zig` (mã truy cập đã tạo kèm kiểm tra biên/khóa) |
| 12 | **Nội suy chuỗi** | Thay thế các placeholder `{var}` trong template printf bằng giá trị runtime. | O(n + m) | `src/runtime/interpolation.zig` (`printInterpolated`), được gọi từ mã đã tạo |

#### 7.2 Chiến lược quản lý bộ nhớ (Tối ưu)

**Nguyên tắc:** Bộ nhớ được **sở hữu rõ ràng**; không có trạng thái global ẩn. Mọi cấp phát đều gắn với allocator được truyền xuống chuỗi lời gọi.

- **Arena Allocator (ngắn hạn):** Dùng cho toàn bộ giai đoạn parse. Mọi nút AST, dữ liệu suy ra từ token, và chuỗi tạm thời đều được cấp phát trong một arena duy nhất; `arena.deinit()` giải phóng mọi thứ theo khối O(1) ở cuối biên dịch/thực thi. Điều này loại bỏ `free` cho từng nút và ngăn rò rỉ trong các đường lỗi.
- **GeneralPurposeAllocator (giá trị lâu dài):** Các giá trị runtime sống lâu hơn arena parse (biến trong phạm vi, giá trị đã clone, thực thể lớp) được cấp phát bằng GPA. Mỗi `Value` cài đặt `deinit(allocator)` để đệ quy giải phóng bộ nhớ sở hữu.
- **Quy định sở hữu:**
  - **Người tạo sở hữu:** Hàm cấp phát một giá trị sẽ sở hữu nó; chuyển giao xảy ra qua `clone` rõ ràng hoặc move.
  - **Không chia sẻ ngầm:** Chuỗi, danh sách và dict không bao giờ được chia sẻ theo tham chiếu qua ranh giới phạm vi mà không clone.
  - **Tiêm allocator:** Mọi hàm cấp phát đều nhận `allocator: std.mem.Allocator` làm tham số; không có allocator global ở mức module.
  - **An toàn lỗi:** `errdefer` được dùng để rollback các cấp phát dở dang khi thất bại (ví dụ khai báo lớp, tạo hàm).
- **Gắn thẻ bộ nhớ cho Debug:** Trong bản build debug, GPA phát hiện rò rỉ và giải phóng trùng; việc giải phóng arena được kiểm tra theo khối.

#### 7.3 Cấu trúc dữ liệu thuật toán (Tối ưu)

| Cấu trúc | Dùng cho | Lý do |
|-----------|----------|-----------|
| **Hash Map (`StringHashMap`)** | Biến phạm vi, trường/phương thức của lớp, giá trị dict | Tra cứu trung bình O(1); truy cập tự nhiên theo khóa |
| **Mảng động (`[]Value`, ArrayList)** | Tuple, list, khối IR, buffer mã đã tạo | Bộ nhớ liên tục, thân thiện với cache, thêm vào cuối khấu hao O(1) |
| **Tagged Union (`union(enum)`)** | Kiểu `Value` | Một kiểu duy nhất đại diện mọi giá trị runtime; switch exhaustive đảm bảo an toàn kiểu |
| **Nút AST cấp phát bằng Arena** | Cây parse | Cấp phát/giải phóng theo khối; không theo dõi vòng đời từng nút |
| **Cấp phát thanh ghi/stack native (nội bộ trình biên dịch)** | Mã đã tạo dùng trực tiếp thanh ghi máy/khe stack | Được cấp phát bởi `codegen.zig` theo ABI đích |

#### 7.4 Phân tích hiệu ứng (Mỗi thuật toán đạt được điều gì)

- **Lexer/Parser:** Biến văn bản không có cấu trúc thành AST có cấu trúc, đã kiểm tra kiểu; cho phép tất cả phân tích phía sau.
- **Giải quyết phạm vi:** Đảm bảo biến được khai báo trước khi dùng và được cách ly theo phạm vi; ngăn xung đột tên.
- **Thực thi native:** Mã máy được sinh ra thực thi trực tiếp trên CPU; thư viện runtime native được liên kết cung cấp các hàm tích hợp sẵn và xử lý catch, không có bước thực thi thông dịch.
- **Đại số giá trị:** Tập trung tất cả các phép toán nhị phân; đảm bảo hành vi nhất quán trên cả hai đường thực thi; kiểm tra tràn số ngăn wraparound âm thầm; kiểu chặt chẽ bắt lỗi không khớp kiểu tại runtime.
- **Mô hình bộ nhớ:** Ngăn use-after-free và rò rỉ bộ nhớ thông qua quyền sở hữu tường minh; giải phóng hàng loạt theo arena giúp các đường lỗi an toàn và nhanh.
- **Xử lý ngoại lệ:** Cung cấp khôi phục lỗi theo phạm vi; cho phép suy giảm mềm mại.

#### 7.5 Vị trí (Tham chiếu repo hiện tại, Không phải bố cục tối ưu)

Repo hiện tại đặt tất cả logic cốt lõi trong `src/`:
- `src/lexer.zig` — phân tích từ vựng
- `src/parser.zig` — phân tích cú pháp
- `src/ast.zig` — định nghĩa AST
- `src/vm.zig` — công cụ thực thi trong repo hiện tại (đã bị thay thế trong thiết kế đích bởi sinh mã native trực tiếp, Section XVII.2)
- `src/value.zig` — đại số giá trị và quyền sở hữu bộ nhớ
- `src/compiler.zig` — backend trình biên dịch của repo hiện tại (đã bị thay thế trong thiết kế đích, Section XVII.2)
- `src/bytecode.zig` — định dạng lệnh của repo hiện tại (đã bị thay thế trong thiết kế đích, Section XVII.2)
- `src/main.zig` — điểm vào, thiết lập arena, điều phối
- `src/builtins.zig` — các hàm tích hợp sẵn
- `src/installer.zig` — cài đặt module
- `src/module/` — các module Zig native

**Bố cục đích (tương lai):** một cây project trình biên dịch chuyên nghiệp chỉ dùng Zig, với các file cụ thể và các điểm cắm (chèn thêm), được quy định trong Section XVII.2. Tiểu mục này và Section XVII.2 chỉ là một **tổng quan**; cách tổ chức chi tiết theo từng file (trách nhiệm, giao diện chính, và vị trí chèn mã mới, cho mỗi file) được duy trì trong `documentation/detail/vi/file-organization.md`.

---
## V. CẤU TRÚC HÀM, GIÁ TRỊ TRẢ VỀ, VÀ KHỐI THỰC THI CHÍNH

### 1. Định nghĩa và gọi hàm

```ko
calculate_power(int~base) [
    <return>(base * 2)
]

int(~calculate_power(10))~total
<now>(~calculate_power(20))>total
```

### 2. Khối thực thi chính

Mỗi file `.ko` độc lập phải có đúng một Khối Chính (Main Block) `[ ]`.

---

## VI. CẤU TRÚC ĐIỀU KHIỂN LUỒNG

### 1. Rẽ nhánh có điều kiện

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

### 2. Hệ thống vòng lặp



```ko
<for>(~x=1&=5) [
    <printf>^("x = {x}\n")
]

<for>(~x=1(2)&=5) [
    <printf>^("Odd: {x}\n")
]

@loop(hp > 0) {
<for.f.while>@also [
    <printf>^("Fighting...\n")
    <now>(hp - 10)>hp
]
}
```
---

## VII. HỆ THỐNG IMPORT MODULE VÀ PHẠM VI

### 1. Cú pháp import module

Một import sẽ liên kết một module với một biến: `@import($<module>)~<var>`.

```ko
@import($Random)~random
int(<$random>(1, 100))~rand_val
```

Tiền tố `$` trước tên module là bắt buộc (`@import($module)~var`); nếu thiếu `$` thì sẽ gây lỗi.

### 2. Phạm vi của các binding đã import

Một khai báo `@import($<module>)~<var>` sẽ đăng ký biến trong **phạm vi toàn cục (global scope)**; binding này sau đó có thể nhìn thấy được bên trong block chính, các hàm và các lớp thông qua cơ chế tra cứu phạm vi thông thường. Không có hậu tố phạm vi riêng cho từng import trong cú pháp này.

### 3. Thư viện chuẩn tích hợp sẵn

```ko
@import($Random)~random
int(<$random>(1, 100))~rand_val

@import($Os)~os
<$os>("data.txt")~file_var

@import($Website)~web
<$web>("https://api.example.com")
```

### 4. Hệ thống quản lý thư viện bên ngoài

#### A. Các lệnh cài đặt

```bash
ko module install "<Library>"
ko module list
ko module search "<query>"
```

#### B. Cổng đăng ký thư viện và API

- **URL của Module Store:** `https://ko-lang.ai.studio`
- **Các endpoint REST API (JSON):**

- `ko module list` chỉ liệt kê module đã có trong máy (kho cục bộ) - không truy vấn URL.
- `ko module search <truy vấn>` tra cứu trên URL Module Store và trả kết quả dạng JSON ra stdout.

**GET - Liệt kê tất cả thư viện (endpoint dùng cho `ko module search`):**

```
GET https://ko-lang.ai.studio/api/module
Content-Type: application/json

Response (JSON array):
[
  {
    "name": "<name>",
    "githubLink": "<url>",
    "description": "<description>",
    "tags": ["<tag>"],
    "userId": "<userId>",
    "createdAt": "<timestamp>",
    "detail": { ... }
  }
]
```

**GET - Tải thư viện cụ thể (`ko module install <name>`):**
```
GET https://ko-lang.ai.studio/api/module/<name>
Content-Type: application/json

Response (JSON object):
{
  "name": "<name>",
  "detail": {
    "name": "<name>",
    "githubLink": "<url>",
    "description": "<description>",
    "tags": ["<tag>"],
    "userId": "<userId>",
    "createdAt": "<timestamp>"
  }
}
```

#### C. Luồng Xử Lý Tự Động

```
+-----------------------------------------------------------------------------------+
| 1. Terminal Call: ko module install "<Library>"                                         |
+-----------------------------------------------------------------------------------+
                                           |
                                           v
+-----------------------------------------------------------------------------------+
| 2. Module Store REST API Query:                                                       |
|    GET https://ko-lang.ai.studio/api/module/<library>                                 |
|    -> Retrieve Metadata & GitHub Repository link of the library                      |
+-----------------------------------------------------------------------------------+
                                           |
                                           v
+-----------------------------------------------------------------------------------+
| 3. Subsystem `import.zig` performs `git clone` of entire Repo                     |
|    to system temp cache directory                                                 |
+-----------------------------------------------------------------------------------+
                                           |
                                           v
+-----------------------------------------------------------------------------------+
| 4. Package File Check (.zip Inspection):                                          |
|    - [CASE 1]: `.zip` file found in Repo                                         |
|      -> Keep ONLY the `.zip` file, DELETE ALL other files/directories.          |
|    - [CASE 2]: NO `.zip` file found                                              |
|      -> Cancel process immediately, DELETE ALL cloned data.                     |
+-----------------------------------------------------------------------------------+
                                           |
                                           v
+-----------------------------------------------------------------------------------+
| 5. Extract `.zip` & Automatic Language Analysis                                   |
+-----------------------------------------------------------------------------------+
                  /                                       \
                 /                                         \
[Success]  v                                           v [Failure]
+----------------------------------+     +----------------------------------+
| Scope Table Integration         |     | 1. Print detailed error to CLI   |
| Ready for `Import` directive    |     | 2. AUTO-CLEAN the library       |
+----------------------------------+     +----------------------------------+
```

---

## VIII. LẬP TRÌNH HƯỚNG ĐỐI TƯỢNG

### 1. Cấu trúc Lớp

```ko
Monster !class [
    @private [
        string("Dragon")~name
        int(100)~hp

        take_damage() [
            int(<$random>(15, 35))~damage
            <now>(hp - damage)>hp
            <printf>^("Monster {name} was hit! HP remaining: {hp}\n")
            <return>(hp)
        ]
    ]
]

~Monster~m1
int($m1~take_damage())~remaining_hp
```
---

## IX. CƠ CHẾ XỬ LÝ LỖI VÀ NGOẠI LỆ

### 1. Cú pháp `<catch>`

```ko
<catch>(`ErrorCode`) [ Processing_Block ]
```

### 2. Quy tắc phạm vi quét lỗi

- **A. Catch nội bộ:** Chỉ quét ngược lại trong Function/Main Block chứa nó.
- **B. Catch toàn cục:** Quét ngược lại để bảo vệ tất cả các Function/Main Block đứng trước nó.
- **C. Quy tắc ưu tiên chuỗi:** Kiểm tra từ trên xuống dưới, lỗi khớp đầu tiên sẽ được xử lý.

### 3. Biến ngoại lệ nội tại

```ko
<catch>(`DivideByZeroError`) [
    <printf>^("Error {error<"type">} at line {error<"line">}: {error<"code">}\n")
]
```

---

## X. CHƯƠNG TRÌNH MẪU HOÀN CHỈNH

```ko
@import($Random)~random
@import($Os)~os
@import($Website)~web

init_system_logs() [
    <printf>^("=== .KO SYSTEM INITIALIZATION ===\n")
    <$os>("log.txt")~log_file
    <$web>domain("mygame.com")
    <$web>("https://api.mygame.com/status")
    <return>(\True\)
]

safe_divide(int~dividend, int~divisor) [
    int(dividend / divisor)~result
    int(dividend % divisor)~remainder
    <printf>^("Quotient: {result}, Remainder: {remainder}\n")
    <return>(result)

    <catch>(`DivideByZeroError`) [
        <printf>^("Division by zero error!\n")
        <return>(0)
    ]
]

calculate_crit_damage(int~base_dmg, int~bonus_dmg) [
    int((base_dmg + bonus_dmg) * 2)~crit_dmg
    <return>(crit_dmg)
]

Hero !class [
    @private [
        string("")~name
        int(100)~hp
        ('Sword', 'Shield', 'Potion')~inventory

        setup_player() [
            <input>("Enter name: \n")&=name
            <printf>^("Welcome {name}!\n")
            <return>(name)
        ]

        use_random_item() [
            int(<len>^(inventory))~inv_len
            int(<$random>(0, inv_len - 1))~item_index
            <printf>^("Used: {inventory<{item_index}>}\n")
            <return>(inventory<{item_index}>)
        ]

        check_status() [
            <if>(hp >= 80 && hp <= 100) [
                <printf>^("Status: Very healthy\n")
            ]
            <elif>(hp >= 30 %% hp < 80) [
                <printf>^("Status: Normal\n")
            ]
            <else> [
                <printf>^("Status: Dangerous!\n")
            ]
            <return>(hp)
        ]
    ]
]

[
    booling(~init_system_logs())~is_ready
    
    ~Hero~p1
    string($p1~setup_player())~player_name
    
    byte("A")~binary_char
    bytes(8)~hex_buffer
    <printf>^("Binary char: {binary_char}\n")
    
    int(<len>^("Hello .ko\n"))~str_len
    int(<len>^(hex_buffer))~buf_len
    <printf>^("String length: {str_len}, Buffer size: {buf_len}\n")

    <encode(`UTF-8`)>^("Direct UTF-8 encoding\n")
    bytes(<encode(`ASCII`)>^("Hello .ko"))~asc_bytes
    int(<len>^(asc_bytes))~encoded_len
    <printf>^("ASCII encoding length: {encoded_len}\n")
    
    int(~safe_divide(100, 0))~calc_test
    <printf>^("Safe division check: {calc_test}\n")

    <for>(~i=1(2)&=5) [
        <printf>^("--- Turn {i} ---\n")
        string($p1~use_random_item())~used_item
    ]
    
    int($p1~check_status())~current_hp
    int(~calculate_crit_damage(50, 10))~final_strike
    <printf>^("Critical damage dealt: {final_strike}\n")

    int(999)~temp_data
    <printf>^("Memory address: {<memory>^temp_data}\n")
    <memory>dete(temp_data)

    <catch>(`RuntimeError`) [
        <printf>^("Caught exception in Main at line {error<"line">}: {error<"code">}\n")
    ]
]
```
---

## XI. TRẠNG THÁI TRIỂN KHAI HIỆN TẠI

### Đã triển khai

- [x] FullLexer
- [x] Parser cho biểu thức và câu lệnh
- [x] Biểu diễn AST
- [ ] Backend tạo mã native (mã máy trực tiếp; thay thế thực thi thông dịch - xem Ghi chú đồng bộ đã biết) — chưa nối vào pipeline; `src/` hiện tại vẫn chạy engine VM
- [x] Khai báo và gán biến
- [x] Biểu thức số học và logic
- [x] Kiểm soát luồng (if/elif/else)
- [x] Các system tag: printf, input, len, encode, memory (mới có khung phân tích cú pháp ở `parseMemoryOpStmt`, phần thực thi còn là stub trả 0 - xem `MEMORY-ko.md`), now
- [x] Khai báo class
- [x] Xử lý ngoại lệ (catch)
- [x] Biến đổi tức thời (<now>)
- [x] Câu lệnh Import với đăng ký scope
- [x] Định nghĩa hàm và gọi hàm
- [x] Vòng lặp (for/while)
- [x] Gọi method trên các instance của class
- [x] Các toán tử truy cập chỉ số
- [x] Câu lệnh return
- [x] Nội suy chuỗi trong printf
- [x] Cấp phát buffer Bytes
- [x] `ko module install` với Module Store REST API
- [x] `ko module list` - Liệt kê module đã có trong máy (kho cục bộ, không truy vấn URL)
- [x] `ko module search` - Tìm kiếm thư viện trên URL Module Store, trả JSON
- [x] Git clone và kiểm tra zip
- [x] Pipeline biên dịch/link gốc bằng Zig (.ko và các module Zig)
- [x] Đăng ký scope (dựa trên file)
- [x] Hệ thống con import Zig hoàn chỉnh (import.zig) với HTTP client, git clone, kiểm tra zip, biên dịch/link
- [x] Engine tối ưu hóa vòng lặp bằng Zig (loop.zig)
- [x] Client Module Store REST API (trong trình cài đặt Zig; bản thân dịch vụ store nằm ở bên ngoài)

### Chưa triển khai

- [ ] Nạp module lúc runtime (tích hợp import.zig vào mã native được tạo ra / thư viện runtime)
- [ ] Thư viện chuẩn mặc định (stdlib)
- [ ] Tích hợp loop.zig vào mã native được tạo ra
- [ ] Backend tạo mã native được nối vào pipeline build/run (thay thế thực thi thông dịch)
- [ ] System tag `<enone>` (chưa có handler trong `src/` hiện tại - xem `TYPE.md` và `NOW.md`)
- [ ] Vị trí nguồn của token và chẩn đoán đa lỗi
- [ ] Các literal Dict và `bytes(<expr>)`
- [ ] Đối số gọi method và truy cập method mà không gọi hàm
- [ ] `<input>` thứ hai trong một chương trình
- [ ] Generics / tham số kiểu (`@girc(T)`)
- [ ] Kiểm tra xác minh shell completion cho zsh/fish

### Ghi chú đồng bộ đã biết

- Tài liệu đặc tả trước đây đã nói quá về tích hợp Import/Loop; những việc này vẫn còn là vấn đề mở.
- Mô hình thực thi: bản sửa đổi này loại bỏ máy ảo khỏi thiết kế mục tiêu - các chương trình được biên dịch trước thành mã máy native và thực thi trực tiếp. Engine thực thi vẫn còn trong repository hiện tại đã bị thiết kế này thay thế và vẫn cần được thay thế; tài liệu này không khẳng định rằng quá trình chuyển đổi đó đã được triển khai.
- Bản sửa đổi này chuyển kiến trúc thành Zig-only trong tài liệu đặc tả: các hệ thống con không phải Zig trước đây được đổi tên thành các bản tương đương bằng Zig của chúng (`import.zig`, `loop.zig`) trên giấy. Riêng tài liệu này không loại bỏ các thành phần đó khỏi repository và không khẳng định các bản thay thế bằng Zig đã được triển khai; quá trình chuyển đổi đó là công việc triển khai được theo dõi trong mục Chưa triển khai / Định hướng tương lai.
- API key Firestore bị rò rỉ đã được xóa khỏi tài liệu này; Module Store hiện sử dụng `https://ko-lang.ai.studio/api/module` mà không cần API key.

---

## XII. TỔNG KẾT CÚ PHÁP

```
program         -> statement*
statement       -> priority_stmt | var_decl | func_decl | class_decl | if_stmt | catch_stmt | expr
var_decl        -> type '(' expr ')' '~' identifier
type            -> 'int' | 'freal' | 'string' | 'booling' | 'byte' | 'bytes'
func_decl       -> identifier '(' param_list? ')' '[' statement* ']'
param_list      -> param (',' param)*
param           -> type '~' identifier | '$' identifier
class_decl      -> 'class' identifier '[' class_body ']'
class_body      -> ( '@private' '[' statement* ']' )* statement*
if_stmt         -> '<' 'if' '>' '(' expr ')' '[' statement* ']'
elif_stmt       -> '<' 'elif' '>' '(' expr ')' '[' statement* ']'
else_stmt       -> '<' 'else' '>' '[' statement* ']'
catch_stmt      -> '<' 'catch' '>' '(' error_type ')' '[' statement* ']'
error_type      -> '`' identifier '`'
expr            -> or_expr
or_expr         -> and_expr ('%%' and_expr)*
and_expr        -> equality_expr ('&&' equality_expr)*
equality_expr   -> relational_expr ('==' | '!=' relational_expr)*
relational_expr -> add_expr ('<' | '>' add_expr)*
add_expr        -> mul_expr ('+' | '-' mul_expr)*
mul_expr        -> unary_expr ('*' | '/' | '%' unary_expr)*
unary_expr      -> '-' unary_expr | primary_expr
primary_expr    -> identifier | literal | '(' expr ')' | system_tag | func_call
literal         -> INT | FLOAT | STRING | '\\True\\' | '\\False\\'
system_tag      -> '<' identifier '>' '^' '(' expr ')'
func_call       -> identifier '(' arg_list? ')'
arg_list        -> expr (',' expr)*
priority_stmt   -> '{' NUMBER '}' statement ;
NUMBER          -> [0-9]+ ;
```

Bản tóm tắt rút gọn: vòng lặp `<for>`/`<for.f.while>` (Phần VI.2), `@import` (Phần VII) và các system tag `<now>`, `<memory>`, `<input>`, `<printf>`, `<enone>` (Phần IV) không lặp lại ở đây; cú pháp chi tiết xem các phần đó và file detail tương ứng.
---

## XIII. HIỂN THỊ TRONG PROCESS MANAGER

Khi một native binary được tạo chạy, nó tự hiển thị trong process manager bằng định dạng:

```
file:main-function
```

**Ví dụ:**

```
test.ko:main
test.ko:main-test_func
```

**Quyết định thiết kế:** Hiển thị là **một dòng duy nhất cập nhật tại chỗ**: khi vào hàm đang chạy, hậu tố đổi thành tên hàm đó; khi hàm trả về, hiển thị quay lại `file:main`. Việc đổi hàm không in thêm dòng nào ra stdout hay stderr — tiêu đề tiến trình không phải dữ liệu chương trình (chi tiết ở `detail/vi/PROCESS.md` và kênh ra ở `CLI.md`).

Điều này cho phép các công cụ bên ngoài và debugger theo dõi file, main block, hoặc function nào đang thực thi hiện tại.

---

## XIV. CÚ PHÁP THỨ TỰ ƯU TIÊN

Các statement có thể được prefix bằng một số ưu tiên trong ngoặc nhọn `{number}` để kiểm soát thứ tự thực thi. Số càng nhỏ thực thi càng trước.

**Ví dụ:**

```ko
{1}<print>string^("test")
{0} <printf>^("hello")
```

Trong ví dụ trên, `{0} <printf>^("hello")` chạy trước `{1}<print>string^("test")` vì `0` có độ ưu tiên cao hơn.

**Quy tắc ưu tiên:**

- Các statement không có ưu tiên tường minh sẽ mặc định là ưu tiên `0`.
- Khi nhiều statement có cùng mức ưu tiên, thứ tự tương đối của chúng tuân theo thứ tự trong source.
- Độ ưu tiên ảnh hưởng đến việc lập lịch thực thi các statement trong cùng một block scope.

---

## XV. GENERICS (THAM SỐ KIỂU) (MỞ RỘNG TRONG TƯƠNG LAI — CHƯA ĐƯỢC TRIỂN KHAI)

> Trạng thái: chưa được triển khai trong source của compiler. Cú pháp được dành cho công việc trong tương lai.

### 1. Khai báo

Một generic function được khai báo bằng cách gắn một type-parameter clause vào định nghĩa function. `@girc(T)` giới thiệu `T` như một type parameter cho function tiếp theo:

```ko
@girc(T)
identity(T~value) [
    <return>(value)
]
```

`T` là một tham số cấp độ type, không phải runtime value. Nó bao phủ các kiểu `.ko` hợp lệ (primitive hoặc composite) như được phép bởi call context.

### 2. Cách sử dụng

```ko
int(~identity(100))~number
string(~identity("Phong"))~name
```

Kiểu cụ thể được cung cấp bởi type context xung quanh hoặc được suy luận từ argument. Compiler phải suy ra `T` từ một trong hai trường hợp sau:

1. Một expected type tường minh tại call site (ví dụ `int(...)` hoặc `string(...)`), hoặc
2. Kiểu tĩnh của đối số được truyền vào tham số generic.

### 3. Quy tắc kiểu

- Giá trị trả về của một hàm generic phải có kiểu tương thích với tham số kiểu đã suy luận `T`.
- Nếu `T` không thể được suy luận một cách không mơ hồ từ điểm gọi và các đối số của nó, quá trình biên dịch sẽ thất bại với lỗi kiểu.
- Một hàm generic có thể được khởi tạo (monomorphized) một lần cho mỗi kiểu cụ thể phân biệt; việc cài đặt có thể hoãn việc này đến thời gian biên dịch hoặc thời gian chạy, nhưng kiểu quan sát được phải tuân theo các quy tắc trên.
- Tính tương thích kiểu tuân theo các quy tắc gán chuẩn của `.ko`: một giá trị thuộc kiểu `T` có thể được trả về ở nơi kỳ vọng `T`, và không cho phép chuyển đổi ngầm vượt quá các chuyển đổi đã được ngôn ngữ định nghĩa.

---

## XVI. MÔ HÌNH THỰC THI CỦA COMPILER: CÁCH MỖI CÂU LỆNH ĐƯỢC CHẠY

Phần này định nghĩa **cách compiler xử lý mỗi câu lệnh** thông qua một pipeline chuẩn hoá, độc lập với cấu trúc repository.

### 1. Pipeline chuẩn (Conductor)

$$\text{Source} \xrightarrow{\text{Lex}} \text{TokenStream} \xrightarrow{\text{Parse}} \text{AST} \xrightarrow{\text{Resolve}} \text{TypedAST} \xrightarrow{\text{Lower}} \text{IR} \xrightarrow{\text{Opt}} \text{IR}' \xrightarrow{\text{Dispatch}} \text{EngineTarget} \xrightarrow{\text{Exec}} \text{State}'$$

Các giai đoạn:

1. **Phân tích từ vựng** — tách mã nguồn thành các token theo bảng ký hiệu (Sigil, System Tag, Comment, Escape).
2. **Phân tích cú pháp** — xây dựng AST theo EBNF và các quy tắc độ ưu tiên `{n}`.
3. **Giải quyết phạm vi** — đăng ký các identifier vào Scope Table (các import được đăng ký trong phạm vi toàn cục).
4. **Kiểm tra kiểu** — suy luận kiểu, kiểm tra tính tương thích, xử lý generics (trong tương lai).
5. **Lowering** — hạ AST xuống IR chuẩn tắc.
6. **Tối ưu hoá** — tối ưu IR (các vòng lặp được uỷ thác cho Zig loop engine, `loop.zig`).
7. **Dispatch** — chọn EngineTarget (Import / Loop / Runtime).
8. **Thực thi** — binary được sinh ra thực thi và cập nhật trạng thái.

### 2. Xử lý theo loại câu lệnh

| Loại câu lệnh | Giai đoạn xử lý | EngineTarget | Ghi chú |
|----------------|------------------|--------------|-------|
| `VarDecl` | Parse → Resolve → TypeCheck → Lower | Native code | Cấp phát ô ngăn xếp/thanh ghi; đăng ký phạm vi tại thời điểm biên dịch |
| `Assignment` (`<now>`) | TypeCheck → Lower | Native code | Thay đổi trạng thái tức thì |
| `FuncDecl` | Resolve → Lower | Native code | Đăng ký hàm, hoãn phần thân |
| `ClassDecl` | Resolve → Lower | Native code | Tạo bản thiết kế lớp, các thành viên theo `@private` |
| `If/Elif/Else` | TypeCheck → Lower (branch) | Native code | Đánh giá điều kiện, chọn nhánh |
| `Loop` (`<for>` / `<for.f.while>`) | TypeCheck → Lower → Opt | **loop.zig** | Tối ưu vòng lặp ở mức CPU |
| `Import` (`@import($<module>)~<var>`) | Resolve → Lower | **import.zig** | Nạp module, cập nhật Scope Table |
| `Catch` | Resolve → Lower (handler) | Native code | Quét lỗi theo phạm vi |
| `System Tag` (`<printf>`, `<input>`, `<len>`, `<encode>`, `<memory>`, `<enone>`) | Lower → Dispatch | Native code (thư viện runtime được liên kết) | I/O, mã hoá, bộ nhớ |
| `Return` | Lower | Native code | Thoát hàm, trả giá trị |
| `Priority Stmt` `{n}` | Parse → Schedule | Native code | Lên lịch theo độ ưu tiên |

### 3. Quy tắc Dispatch EngineTarget

- Nếu câu lệnh là `Loop`, toàn bộ khối vòng lặp được đóng gói thành IR và bàn giao cho Zig loop engine (`loop.zig`) tại thời điểm biên dịch để unroll/tối ưu; vòng lặp đã tối ưu được phát ra dưới dạng mã native trong binary được sinh ra.
- Nếu câu lệnh là `Import`, toàn bộ quá trình nạp module được xử lý tại thời điểm biên dịch bởi hệ thống con import của Zig (`import.zig`); các identifier mới được chèn vào Scope Table.
- Tất cả các câu lệnh còn lại đều được biên dịch thành mã máy native (`backend/codegen.zig`) và thực thi trực tiếp trong binary được sinh ra; các system tag gọi thư viện runtime native được liên kết (`runtime/`).

### 4. Xử lý lỗi trong Pipeline

- Lỗi cú pháp: dừng tại Parse, báo vị trí token.
- Lỗi kiểu: dừng tại TypeCheck.
- Lỗi runtime: kích hoạt cơ chế `<catch>` theo từng phạm vi.
- Lỗi Import/Loop: lan truyền các mã lỗi đã chuẩn hoá tới compiler/thư viện runtime.

---

## XVII. CẤU TRÚC FILE THUẬT TOÁN TỐI ƯU VÀ KIẾN TRÚC CHỈ DÙNG ZIG

Phần này định nghĩa **cấu trúc file thuật toán tối ưu** và **cơ chế trao đổi dữ liệu** của kiến trúc Zig đơn ngôn ngữ, độc lập với cấu trúc repository hiện tại. Toàn bộ compiler và runtime (frontend, phân tích ngữ nghĩa, tối ưu hoá, backend) đều được cài đặt bằng Zig, vì vậy không có ngôn ngữ cài đặt thứ hai và không có ranh giới ngôn ngữ bên trong runtime. Phần này chỉ là tổng quan: tổ chức chi tiết theo từng file (trách nhiệm, giao diện và các điểm plug-in trên mỗi file) được duy trì trong `documentation/detail/vi/file-organization.md`.

Thiết kế chi tiết IR: `documentation/detail/vi/IR.md`; hợp đồng ABI giữa mã đã sinh và runtime: `documentation/detail/vi/ABI.md`.

### 1. Cấu trúc file thuật toán tối ưu (Chuẩn hoá)

Mọi file `.ko` đều tuân theo bố cục chuẩn:

```
[SECTION A] Import Declarations
[SECTION B] Function Declarations
[SECTION C] Class Declarations
[SECTION D] Global Exception Handlers (catch)
[SECTION E] Main Execution Block [ ... ]
```
Quy tắc:

- Imports chỉ xuất hiện trong SECTION A (global scope).
- Khai báo function/class nằm trong SECTION B/C.
- Đúng một main block trong SECTION E.
- Các câu lệnh thực thi tự do nằm ngoài function/class/main block là không hợp lệ.

### 2. Cấu trúc file dự án (Tổng quan)

Trình biên dịch được tổ chức thành một dự án Zig duy nhất. Các thư mục phản ánh các tiers: `frontend/` (frontend tier), `semantic/` + `ir/` (middleware tier), `backend/` + `runtime/` (backend tier), với `core/` được dùng chung cho mọi tiers. Cây thư mục dưới đây là layout **mục tiêu**; cho đến khi repository được chuyển đổi sang layout này, layout phẳng `src/` hiện tại trong Section IV.7.5 vẫn là tài liệu tham chiếu thực tế.

```
compiler_ko/
|-- build.zig                      # build graph: exe, libraries, tests, module builds
|-- build.zig.zon                  # package/version pin (minimum Zig version)
|-- src/
|   |-- main.zig                   # entry point: arena setup, command dispatch
|   |-- cli.zig                    # argument parsing, exit codes
|   |-- diagnostics.zig            # source spans + error reporting (all tiers)
|   |-- core/
|   |   |-- value.zig              # Value tagged union + value algebra
|   |   |-- source.zig             # source text, spans, line/column
|   |   `-- arena.zig              # arena/GPA ownership helpers
|   |-- frontend/                  # Zig frontend tier
|   |   |-- tokens.zig             # token kinds, sigils, system tags
|   |   |-- lexer.zig              # DFA scanner: source -> tokens
|   |   |-- parser.zig             # recursive-descent parser: tokens -> AST
|   |   `-- ast.zig                # AST node types + deinit
|   |-- semantic/                  # Zig middleware tier
|   |   |-- symbol_table.zig       # Scope chain (global/main/func/class)
|   |   |-- resolver.zig           # name resolution, registration
|   |   `-- type_checker.zig       # strict typing checks (generics: future)
|   |-- ir/
|   |   |-- ir.zig                 # SSA IR: blocks, instructions, phis, terminators
|   |   |-- lowering.zig           # AST -> IR
|   |   |-- cfg.zig                # CFG, critical edges, natural loops
|   |   |-- dominance.zig          # dominators / dominance frontier
|   |   |-- verify.zig             # IR verification
|   |   `-- pass_manager.zig       # pass pipeline + analysis cache
|   |-- backend/                   # Zig backend tier
|   |   |-- codegen.zig            # facade: IR -> emission dispatch (plug-in point)
|   |   |-- abi.zig                # KO-ABI v1: calling convention to runtime/modules
|   |   |-- regalloc.zig           # register allocation
|   |   |-- stacklayout.zig        # stack frames / KoValue slots
|   |   |-- emit_x86_64.zig        # x86_64 emission
|   |   |-- emit_aarch64.zig       # AArch64 emission
|   |   `-- standalone.zig         # `ko build` output footer / readback
|   |-- runtime/
|   |   |-- memory.zig             # runtime cell store: KoValue slots, alloc/free/ref
|   |   |-- builtins.zig           # system-tag handlers registry (plug-in point)
|   |   |-- format.zig             # value formatting for print tags
|   |   |-- output.zig             # stdout buffering / staged writes
|   |   |-- input.zig              # shared stdin reader + typed parsing
|   |   |-- interpolation.zig      # printf {var} substitution, index printing
|   |   `-- dispatch.zig           # catch dispatch; loop/import call routing
|   |-- import_subsystem/          # plug-in point: module loading
|   |   |-- import.zig             # @import($<module>)~<var> handling
|   |   |-- installer.zig          # ko module install/-list/-search pipeline
|   |   |-- module_store.zig       # Module Store REST API client
|   |   `-- loader.zig             # compile/load native module, register exports
|   |-- loop_engine/               # plug-in point: loop execution/optimization
|   |   |-- loop.zig               # loop optimization passes over IR
|   |   `-- loop_codegen.zig       # emits the optimized loop as native code
|   `-- modules/                   # native Zig modules (plug-in point)
|       |-- Os/Os.zig
|       |-- Random/Random.zig
|       `-- Website/Website.zig
|-- testing/
|   |-- test_harness.zig           # smoke tests (basic programs)
|   |-- test_lexer_extended.zig
|   |-- test_parser_extended.zig
|   |-- test_value.zig
|   |-- test_spec_new.zig          # SPECIFICATION.md conformance tests
|   `-- test_modules.zig           # native module ABI tests
`-- documentation/
    |-- SPECIFICATION.md           # this document (overview)
    `-- detail/
        |-- vi/                    # Vietnamese detail documents
        `-- en/                    # English detail documents
```

**Các điểm plug-in (điểm chèn)** - nơi code mới được đưa vào hệ thống:
| Để thêm | Chèn vào | Hook / giao diện |
|--------|-----------|------------------|
| Builtin / thẻ hệ thống | `runtime/builtins.zig` (+ token trong `frontend/tokens.zig`, parse trong `frontend/parser.zig`) | sổ đăng ký handler; mã native được tạo gọi trực tiếp nó (thư viện runtime được liên kết) |
| Module native | `src/modules/<Name>/` + đăng ký trong `build.zig` | `import_subsystem/loader.zig` tải thư viện dùng chung đã build, tra cứu các export của nó theo tên, đăng ký chúng vào bảng scope |
| Nguồn import / kho lưu trữ | `import_subsystem/module_store.zig` | API list/load được `installer.zig` tiêu thụ; việc xử lý `@import(...)` trong `import.zig` không thay đổi |
| Bước tối ưu vòng lặp | `loop_engine/loop.zig` | bước chạy trên các khối `ir/ir.zig`; `loop_codegen.zig` phát kết quả dưới dạng mã vòng lặp native trong binary được tạo |
| Backend / đích codegen | `backend/codegen.zig` (facade) + `backend/emit_<target>.zig` | Tiêu thụ `ir/ir.zig` qua các module abi/regalloc/stacklayout và phát mã máy trực tiếp; thêm target mới chỉ thêm file emit và đăng ký trong facade, IR/runtime không đổi; liên kết runtime theo KO-ABI (`documentation/detail/vi/ABI.md`) |
| Lệnh CLI | `cli.zig` + dispatch trong `main.zig` | mã thoát theo Section XI / quy ước CLI |
| Loại diagnostic | `diagnostics.zig` (+ spans từ `core/source.zig`) | các tầng frontend và semantic báo cáo qua cùng một kênh |

Mục nhỏ này chỉ là **tổng quan**. Trách nhiệm, các giao diện chính, và các bước mở rộng cho mọi tệp ở trên được mô tả chi tiết trong `documentation/detail/vi/file-organization.md`.

### 3. Các tầng kiến trúc Zig

```
+----------------------------------------------------------+
|                    ZIG FRONTEND                          |
|   Lexical Analysis -> Parsing -> Concrete AST            |
+--------------------------+-------------------------------+
                           |  in-process: shared Zig AST types
                           v
+----------------------------------------------------------+
|                    ZIG MIDDLEWARE                        |
|   Semantic Analysis -> Symbol Table -> Optimizations     |
+--------------------------+-------------------------------+
                           |  in-process: shared Zig IR types
                           v
+----------------------------------------------------------+
|                    ZIG BACKEND                           |
|   Native CodeGen -> Linked Binary -> Runtime Library  |
+----------------------------------------------------------+
```

- **Frontend (Zig):** Lexer, parser, AST, công cụ diagnostic. Việc báo lỗi được tách rời khỏi việc thay đổi AST. Các cấp phát thời parse dùng arena allocator.
- **Middleware (Zig):** Phân tích ngữ nghĩa, hạ IR, tối ưu hóa, bảng ký hiệu toàn cục. Quyền sở hữu tường minh thông qua truyền allocator và chuỗi `deinit`; không có trạng thái toàn cục ẩn.
- **Backend (Zig):** Tạo mã native (IR -> mã máy) và liên kết với thư viện runtime native (`runtime/`); các binary được tạo thực thi trực tiếp trên CPU. `std.mem.Allocator` tường minh trong compiler/runtime ở mọi nơi, tối ưu `comptime`, `switch` đầy đủ trên tagged union để đảm bảo an toàn kiểu. Phát mã được tách thành facade, abi, cấp phát thanh ghi, bố trí ngăn xếp và các emitter theo target (mục 2); liên kết runtime theo hợp đồng KO-ABI ở `documentation/detail/vi/ABI.md`.

Trong thiết kế chỉ dùng Zig này, các module native là các thư viện dùng chung Zig được tạo bởi cùng một bản build Zig và được runtime Zig tải; việc kiểm tra ABI module được thực hiện bởi các test module native (`testing/test_modules.zig`), vốn là công cụ kiểm thử, không phải một phần của compiler runtime.

### 4. Trao đổi dữ liệu trong tiến trình (nội bộ Zig)

#### 4.1 Mô hình trao đổi

Tất cả các tầng chạy trong một codebase Zig duy nhất, vì vậy việc trao đổi dữ liệu là các lời gọi hàm trong tiến trình thông thường trên các kiểu Zig dùng chung (nút AST, khối IR, mục ký hiệu). Không cần tầng tuần tự hóa và không cần giao thức liên tiến trình bên trong runtime. Nếu AST/IR phải được lưu trữ bền vững (cache hoặc debug dump), nó được tuần tự hóa bởi mã Zig với một header có phiên bản; các trường đuôi không xác định bị bỏ qua để tương thích ngược.

#### 4.2 Biểu diễn giá trị runtime

| Kiểu `.ko` | Biểu diễn Zig |
|------------|--------------------|
| `int` (i64) | `i64` |
| `freal` (f64) | `f64` |
| `string` | `[]const u8` (UTF-8, được sở hữu thông qua allocator) |
| `booling` | `bool` |
| `byte` | `u8` |
| `bytes` | `[]u8` |
| `Null` | optional rỗng (`null`) |
| `None` | sentinel bất biến (giống `void`) |
| Tuple/List | `std.ArrayList(Value)` |
| Dict | `std.StringHashMap(Value)` |
| Thể hiện của lớp | con trỏ Zig struct chứa các trường và phương thức |

#### 4.3 Quy tắc sở hữu & bộ nhớ

- **Người tạo sở hữu:** Hàm cấp phát một giá trị sẽ sở hữu nó; việc vượt qua ranh giới scope chuyển quyền sở hữu thông qua `clone` tường minh (deep copy) hoặc một phép move tường minh.
- **Không chia sẻ ngầm:** Các chuỗi, danh sách và dict được clone khi vượt qua ranh giới scope; không gì được chia sẻ theo tham chiếu trừ khi mô hình giá trị nói rõ như vậy.
- **Tiêm allocator:** Mọi hàm cấp phát đều nhận `allocator: std.mem.Allocator` làm tham số. Không có biến toàn cục allocator ở cấp module.
- **Arena + GPA:** Arena cho dữ liệu thời parse/ngắn hạn (giải phóng hàng loạt), GeneralPurposeAllocator cho các giá trị runtime lâu dài, `errdefer` để rollback khi lỗi một phần.
- **Nguyên tắc:** Không dùng `malloc`/`free` trực tiếp ở bất cứ đâu; toàn bộ bộ nhớ đi qua các giao diện allocator của Zig ở trên.

#### 4.4 Ranh giới các hệ thống con nội bộ
- **Frontend sang middleware:** Parser chuyển AST (các struct Zig dùng chung) cho quá trình phân tích ngữ nghĩa bằng các lệnh gọi hàm Zig thông thường.
- **Middleware sang backend:** Optimizer chuyển các khối IR cho quá trình sinh mã native (`backend/codegen.zig`) theo cách tương tự; không có ranh giới ABI nào cần duy trì.
- **Các hệ thống con import và loop:** Được compiler gọi trực tiếp tại thời điểm biên dịch dưới dạng các module Zig (Section XVII.5); các tối ưu hóa vòng lặp được xuất ra dưới dạng mã native và kết quả import (các module đã nạp, các định danh đã đăng ký) được nhúng vào binary đã sinh.

#### 4.5 Lan truyền lỗi

- **Compiler/runtime (Zig):** Các error union của Zig (`!T`) được dùng ở khắp mọi nơi; lỗi được lan truyền lên tầng cao nhất và được báo cáo dưới dạng chẩn đoán kèm vị trí nguồn.
- **Lỗi runtime `.ko`:** Được compiler chuyển thành các bảng handler được sinh ra cộng với một helper bắt lỗi native nhỏ trong thư viện runtime, giữ nguyên ngữ nghĩa quét theo scope của Section IX.
- **Lỗi của các hệ thống con import/loop:** Được trả về dưới dạng error union của Zig cho compiler/thư viện runtime và được hiển thị qua các đường truyền lỗi như trên.
- **Quy tắc:** Không bao giờ nuốt lỗi (cấm `_ = catch {}` rỗng). Tất cả lỗi đều lan truyền dưới dạng lỗi Zig.

#### 4.6 Biểu diễn AST/IR & Phiên bản hóa

- AST/IR là các tagged union của Zig trong bộ nhớ; `switch` toàn bộ (exhaustive) khiến các loại node chưa được xử lý trở thành lỗi thời gian biên dịch.
- Nếu được tuần tự hóa: AST/IR được ghi bằng code tuần tự hóa của Zig với schema version trong header; các bộ đọc sẽ bỏ qua các trường ở cuối không xác định.
- Một checksum trên payload đã tuần tự hóa sẽ phát hiện hỏng dữ liệu khi cache/dump được đọc lại.

#### 4.7 Hiệu năng & Tối ưu hóa trao đổi

- Zero-copy khi có thể: truyền các byte slice (`[*]const u8` + length) dưới dạng view vào các buffer đã sở hữu; chỉ clone tại các ranh giới scope.
- Đăng ký symbol-table theo lô thay vì cấp phát một lần cho mỗi định danh khi khả thi.
- Cache digest của các module đã nạp để tránh phân tích lại các module không thay đổi.

### 5. Vai trò của `import.zig` và `loop.zig`

- **`import.zig`:** Hệ thống con import của Zig. Thực hiện truy vấn Module Store REST API, `git clone`, kiểm tra zip, biên dịch/nạp module Zig, và đăng ký các định danh của nó vào Scope Table.
- **`loop.zig`:** Engine vòng lặp của Zig. Nhận khối IR vòng lặp từ optimizer tại thời điểm biên dịch, tối ưu nó (unrolling, các gợi ý register/cache trong Zig), và xuất nó dưới dạng mã vòng lặp native trong binary đã sinh.

## XVIII. HƯỚNG PHÁT TRIỂN TƯƠNG LAI

- Nạp module tại runtime đầy đủ (import.zig ↔ mã native đã sinh).
- Tích hợp loop.zig vào pipeline sinh mã native.
- Backend sinh mã native được kết nối vào pipeline build/run (thay thế thực thi bằng trình thông dịch).
- Vị trí nguồn của token và chẩn đoán đa lỗi.
- Hỗ trợ dict literal và `bytes(<expr>)`.
- Các lời gọi method kèm đối số và truy cập method mà không gọi.
- `<input>` thứ hai trong cùng một chương trình.
- Generics / tham số kiểu (`@girc(T)`).
- Kiểm chứng shell completion cho zsh/fish.
- Tối ưu hóa trao đổi dữ liệu: bộ nhớ dùng chung, zero-copy, nén dữ liệu.
- Chuẩn hóa IR và đánh phiên bản schema để tương thích lâu dài.

---

## XIX. GHI CHÚ VỀ TUÂN THỦ

- Triển khai bằng một ngôn ngữ duy nhất: toàn bộ compiler và runtime được viết bằng Zig; không dùng ngôn ngữ triển khai nào khác ở bất cứ đâu trong runtime.
- Không dùng `malloc`/`free` thô ở bất cứ đâu; mọi cấp phát đều đi qua `std.mem.Allocator` của Zig (arena/GPA) với quyền sở hữu rõ ràng.
- Không nuốt lỗi trong các vòng lặp Zig; lỗi lan truyền qua các error union của Zig.
- Không có trạng thái allocator toàn cục; mọi hàm cấp phát đều nhận allocator tường minh.
- Không sửa đổi khi chưa xem xét trạng thái thực thi mới nhất.
- Tài liệu kỹ thuật tuân theo chính sách ngôn ngữ của dự án.

---