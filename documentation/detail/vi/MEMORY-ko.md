# Bộ nhớ (Memory) trong .ko - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần IV.5 (thao tác bộ nhớ cấp thấp `<memory>`), IV.7.2 (chiến lược quản lý bộ nhớ) và XVII.4.3 (quy tắc sở hữu). Đây là **thiết kế đích** cho hệ thống bộ nhớ của `.ko` (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**). File tổ chức tổng thể xem `file-organization.md`; hệ thống kiểu xem `TYPE.md`; hàm xem `FUNC.md`. Tên file dùng hậu tố `-ko` để phân biệt với `MEMORY.md` ở gốc repo (ghi chép phiên làm việc của agent, không liên quan ngôn ngữ).

## Tổng quan: hai thao tác `<memory>`

| Thao tác | Cú pháp | Loại câu lệnh/biểu thức | Kết quả |
|----------|---------|-------------------------|---------|
| Lấy địa chỉ ô nhớ | `<memory>^<lvalue>` | biểu thức (dùng được trong khai báo, nội suy `<printf>`; đứng riêng như câu lệnh thì bỏ kết quả) | `int` - handle của ô chứa lvalue |
| Giải phóng | `<memory>dete(<lvalue>)` | câu lệnh, không có giá trị trả về | giải phóng nội dung của lvalue và **hủy hoàn toàn lvalue** - biến/phần tử/trường biến mất, không còn giá trị nào gắn với nó nữa, kể cả `null` hay `none` |

- `<memory>` là **system tag của hệ thống**, không phải hàm người dùng: không khai báo lại được, không truyền qua đối số kiểu hàm, và không có dạng gọi `~memory(...)`.
- Cả hai thao tác đều nhận **lvalue** (đường dẫn tới một ô nhớ đang tồn tại), không nhận biểu thức tùy ý - xem mục Lvalue hợp lệ.

### Ví dụ tối thiểu (theo SPEC IV.5)

```ko
int(0)~h
<memory>^h              | lấy địa chỉ ô của h
<memory>dete(h)         | giải phóng ô của h; h biến mất hoàn toàn

int(999)~temp_data
<printf>^("Memory address: {<memory>^temp_data}\n")
<memory>dete(temp_data)
```

## Mô hình ô nhớ (cell)

**Quyết định thiết kế:** bộ nhớ runtime được mô hình hóa bằng các **ô nhớ (cell)** có danh tính ổn định:

- Mỗi **lvalue đang tồn tại** sở hữu đúng một ô: một khai báo biến top-level hay cục bộ, mỗi phần tử của tuple/list, mỗi giá trị của dict (theo khóa), mỗi trường của class instance. Ô tồn tại từ khi lvalue được tạo (khai báo, chèn phần tử, gán khóa lần đầu, tạo instance) tới khi lvalue bị hủy (rời scope, bị ghi đè bởi phép gán thay cả biến, khóa bị xóa khỏi dict) hoặc bị `<memory>dete(...)` hủy tường minh (xem mục Giải phóng).
- Ô chứa **nội dung hiện tại** của lvalue: một giá trị `.ko` (kể cả `null` khi chưa gán và `none`). Nội dung của các kiểu sở hữu (`string`, `bytes`, list, dict, instance) nằm trong các khối heap riêng do ô sở hữu - ô là chủ sở hữu duy nhất của chúng (quy tắc sở hữu ở XVII.4.3).
- **Phân biệt trạng thái `null` với "đã bị hủy":** biến đang `null` vẫn tồn tại (ô còn, tên còn trong scope, chỉ chưa có nội dung) nên gán lại qua `<now>`/`<input>` được. Biến đã bị `dete` thì **không còn tồn tại**: tên bị loại khỏi scope, ô bị hủy, không có giá trị nào gắn với nó nữa - không phải `null`, không phải `none`, không phải số 0 hay chuỗi rỗng. Mọi truy cập sau đó tới tên/đường dẫn đó giống như tới một thứ chưa từng được khai báo.
- `<memory>^<lvalue>` trả **handle** của ô: một `int` (i64) dùng để nhận diện ô. Handle:
  - lớn hơn 0 với mọi ô đang sống; `0` là handle không hợp lệ, không bao giờ được cấp;
  - **ổn định** chừng nào lvalue còn tồn tại - ghi đè nội dung bằng `<now>`/`<input>` **không** đổi handle của ô, chỉ thay nội dung bên trong; Quy tắc này áp dụng **trong scope sở hữu**: khi nội dung đi qua biên scope bằng giá trị (tham số thường, đọc chỉ mục, giá trị trả về, snapshot trường trần) thì một **biến phụ** mới được tạo ở scope đích với ô riêng - địa chỉ khác ô gốc (xem mục Tham chiếu `$`).
  - duy nhất giữa các ô đang sống tại cùng một thời điểm; sau khi ô bị hủy, số hiệu có thể được tái sử dụng cho ô mới nhưng với **thế hệ (generation) khác**, nên handle cũ không bao giờ bằng handle của ô sau đó;
  - chỉ có ý nghĩa so sánh bằng nhau/khác nhau. Giá trị số tuyệt đối là tùy cài đặt (không phụ thuộc vào thứ tự khai báo), và phép toán số học/đặt thứ tự trên handle dù cú pháp đúng kiểu `int` cũng không có ngữ nghĩa được bảo đảm.
- Handle **không phải con trỏ**: ngôn ngữ không có toán tử giải tham chiếu, nên không đọc/ghi bộ nhớ qua handle được. Handle chỉ để quan sát danh tính, in ra log, kiểm tra bằng nhau và đối chiếu tuổi thọ.
- Tối ưu hóa được phép: compiler được tự do giữ biến cục bộ không bao giờ bị lấy địa chỉ trong thanh ghi/ngăn xếp native và không tạo ô heap thật, miễn là mọi quan sát qua `<memory>` (khi biến bị lấy địa chỉ hoặc giải phóng) cho kết quả đúng theo mô hình trên.

### Lvalue hợp lệ cho `<memory>`

- Tên biến: `<memory>^x`, `<memory>dete(x)`.
- Đường chỉ mục: `<memory>^matrix<1<0>>`, `<memory>dete(records<0>{'id'})` - mọi thành phần của đường dẫn phải đang tồn tại (đã có khóa/chỉ số trong phạm vi); đi qua một mắt xích đang `null` là `TypeError`.
- Trường của instance: `<memory>^$obj~hp` - `$` ở đầu đường thành viên là **bắt buộc** (khác tên biến thường, nơi `$` chỉ tùy chọn); giải phóng qua đường này hủy trường trong chính instance (trường biến mất hẳn; truy cập lại là `MemberError`, muốn có trường trở lại phải tạo instance mới). Đường `$obj~hp` luôn tham chiếu thẳng tới ô trường thật của instance bất kể đang ở scope nào (hàm thường, phương thức của lớp khác, main) - xem mục Tham chiếu `$` ngay dưới đây. Chỉ tên trường trần trong thân phương thức mới là binding snapshot của scope lần gọi (xem FUNC.md).
- **Không hợp lệ** (lỗi biên dịch `TypeError`): toán hạng không phải lvalue - literal (`<memory>^100`), kết quả biểu thức (`<memory>^(a+b)`, kết quả gọi hàm `~f()`), hoặc đường dẫn có gốc chưa khai báo. Với `<memory>dete(...)`, thiếu ngoặc đơn hoặc dùng nó như một biểu thức giá trị cũng là lỗi cú pháp.

### Ví dụ về handle

```ko
int(10)~x
int(<memory>^x)~ax
int(<memory>^x)~ax2
<if>(ax == ax2) [ <printf>^("cùng một ô\n") ]
<now>(20)>x
int(<memory>^x)~ax3              | ax3 == ax (handle không đổi khi ghi đè nội dung)
((1, 2), (3, 4))~matrix
int(<memory>^matrix<1<0>>)~cell | ô của phần tử 0 trong dãy con thứ 1
<printf>^("ax={ax} cell={cell}\n")
```

## Tham chiếu `$`: tùy chọn với biến thường, bắt buộc với module/instance

**Quyết định thiết kế (bản sửa):** `$` là ký hiệu **tham chiếu tới ô nhớ của một biến**. Dùng được cho mọi biến, nhưng mức bắt buộc khác nhau theo loại đích:

| Đích tham chiếu | Dấu `$` | Ví dụ |
|-----------------|---------|-------|
| Biến thường (`int`, `string`, list, dict...) | **Tùy chọn** - `$x` và `x` cùng trỏ một ô; bỏ `$` vẫn đọc/ghi/xóa/lấy địa chỉ bình thường | `<now>(5)>$x` tương đương `<now>(5)>x`; `<memory>^$x` tương đương `<memory>^x` |
| Biến chứa module (binding từ `@import`) | **Bắt buộc** tại vị trí tham chiếu module | `@import($Random)~random`; `int(<$random>(1, 100))~v` |
| Đối tượng của class (instance) | **Bắt buộc** ở đầu đường thành viên | `int($m1~hp)~hp`; `<now>(90)>$m1~hp` |
| Tham số tham chiếu của hàm | **Bắt buộc trong khai báo tham số** (dấu hiệu truyền theo tham chiếu) | `test($a, $b) [ ... ]` - không kèm kiểu dữ liệu |

- `$` chỉ chọn đường tới ô đã tồn tại: không cấp ô mới, không tạo biến phụ, không clone nội dung khi đường dẫn được dùng làm đích ghi (`<now>`), đích xóa (`<memory>dete`) hay toán hạng lấy địa chỉ (`^`). Đọc giá trị qua `$` trong biểu thức vẫn trả clone của nội dung tại thời điểm đọc để dùng trong phép tính (như đọc chỉ mục); tính "trực tiếp" nằm ở danh tính ô đích.
- **`<now>` không có `$` vẫn ghi thẳng:** đích viết tên trần hay `$tên` đều ghi thẳng qua địa chỉ của ô đích đã tồn tại như nhau (cơ chế ở mục Các nguồn cấp phát), không qua biến phụ chứa dữ liệu trung gian, handle không đổi. Có hay không `$` trước tên đích không đổi đích ghi với biến thường; đích chưa tồn tại/đã bị `dete` thì `NameError` dù có `$` hay không.
- Chỉ sửa được thành viên mà scope hiện tại có quyền truy cập theo `@private` (SPEC Phần VIII). `$` không phải con trỏ tự do: không cộng/trừ địa chỉ, không tạo đường dẫn tới ô tùy ý, và không lưu được tham chiếu `$` vào biến để dùng sau (không có kiểu reference trong TYPE.md) - mỗi lần sửa phải viết lại đường `$...` tại chỗ.

### Tham số tham chiếu `$a`, `$b` trong hàm

- **Cú pháp:** tham số viết `$<tên>` và **không kèm `<kiểu>~`**, ví dụ `test($a, $b) [ ... ]`; trộn với tham số thường được (`f(int~n, $a, $b)`) và dấu `$` trong chữ ký là bắt buộc để đánh dấu truyền theo tham chiếu.
- **Buộc ô tại điểm gọi:** đối số ứng với tham số `$` phải là một đường lvalue đang tồn tại (biến, phần tử, trường, đường `$...`). Viết `$` trước tên biến thường ở điểm gọi là tùy chọn - `~test($x, $y)` và `~test(x, y)` cùng buộc vào ô của `x`, `y`; đầu đường là instance/module thì theo bảng trên. Đối số không phải lvalue (literal, biểu thức, kết quả gọi hàm) là `TypeError`.
- **Trong thân hàm:** `$a` và `a` cùng gọi tên ô gốc được buộc. Đọc `$a` lấy nội dung hiện tại; `<now>(<giá trị>)>$a` (hoặc `>a`) ghi thẳng nội dung mới vào ô gốc - giải phóng nội dung cũ trong ô, lắp nội dung mới, handle không đổi, bền sau khi hàm trả về. `$a` không được "reseat": không có cách gắn lại tên tham số sang ô khác, chỉ thay được nội dung của ô đang buộc.
- **Không kiểu kèm theo:** kiểu của `$a` là kiểu hiện tại của ô được buộc tại lần gọi đó (các lần gọi khác nhau có thể khác kiểu, `$a` và `$b` độc lập kiểu). Hai tham số `$` cùng buộc một ô (`~test($x, $x)`) thì là cùng một ô trong lần gọi - ghi qua `$a` thấy ngay qua `$b`.
- Binding `$param` chỉ sống trong lần gọi và không sở hữu ô gốc; nếu ô gốc bị hủy giữa chừng (bị `dete`/thay cả biến ở scope sở hữu), truy cập tiếp qua `$param` là `NameError` (biến) hoặc lỗi đường dẫn tương ứng. Giá trị trả về vẫn clone ra điểm gọi như với tham số thường.

```ko
test($a, $b) [
    int($a)~tmp
    <now>($b)>$a
    <now>(tmp)>$b
]

int(1)~x
int(2)~y
~test($x, $y)        | x=2, y=1 ngay tại scope gọi, không cần <return>
```

### Biến phụ qua biên scope: địa chỉ thay đổi khi truyền bằng giá trị

**Quyết định thiết kế:** khi một biến đi vào scope khác **bằng giá trị** (hoặc giá trị của nó được sinh ra/biến đổi để dùng trong một scope khác), hệ thống tạo một **biến phụ** thay thế nó trong scope đích - biến phụ có ô riêng nên **địa chỉ (`<memory>^`) khác địa chỉ của biến gốc**, dù nội dung clone bằng hệt. Các đường này đều tạo biến phụ:

- **Tham số thường** `<kiểu>~<tên>`: đối số được đánh giá ở điểm gọi rồi clone vào chính tham số ở scope được gọi; mọi `<now>`/`dete` lên tham số chỉ tác động biến phụ.
- **Giá trị tạm của biểu thức:** đọc chỉ mục/trường trần, kết quả phép toán hay lời gọi hàm đều sinh giá trị trong ô tạm riêng. Gán bằng khai báo mới thì biến mới là ô đích riêng; gán bằng `<now>` vào biến đã tồn tại thì nội dung lắp vào ô sẵn có của đích (địa chỉ đích không đổi) và ô tạm bị giải phóng. Gán lại bằng `<expr>&=x` thì khác: ô kết quả thay thế hẳn ô cũ của `x` nên địa chỉ đổi theo ô kết quả (xem ví dụ).
- **Snapshot trường trần** trong thân phương thức: tên trường trần là biến phụ của lần gọi, nên `<memory>^hp` (tên trần) khác `<memory>^$instance~hp` (ô trường thật).

Ngược lại, các đường sau **giữ nguyên địa chỉ ô gốc**: `<now>` trong cùng scope sở hữu (có hay không `$`), tham số tham chiếu `$...`, và đường `$instance~field`.

```ko
show_addr(int~v) [
    int(<memory>^v)~addr_inside
    <return>(addr_inside)
]

show_addr_ref($v) [
    int(<memory>^$v)~addr_inside
    <return>(addr_inside)
]

int(42)~x
int(<memory>^x)~addr_outside
int(~show_addr(x))~addr_in_value
int(~show_addr_ref($x))~addr_in_ref

<if>(addr_in_value == addr_outside) [
    <printf>^("tham số thường: cùng địa chỉ\n")
] <else> [
    <printf>^("tham số thường: địa chỉ khác (biến phụ)\n")
]
<if>(addr_in_ref == addr_outside) [
    <printf>^("tham số $: cùng địa chỉ\n")
] <else> [
    <printf>^("tham số $: địa chỉ khác\n")
]
```

Hệ quả lên giá trị: bản truyền bằng giá trị phải `<return>` để người gọi nhận giá trị mới **thay biến** bằng `&=` (không phải chép lại bằng `<now>`), còn bản tham chiếu sửa thẳng ô gốc nên không cần `<return>`:

```ko
set99(int~v) [
    <now>(99)>v
    <return>(v)              | truyền bằng giá trị: phải return, người gọi mới nhận được giá trị mới
]
set99_ref($v) [
    <now>(99)>$v             | tham chiếu: không cần return, ô gốc đã bị sửa thẳng
]

int(42)~x
int(<memory>^x)~addr_before_x
~set99(x)                    | bỏ qua giá trị return -> x vẫn 42 (chỉ biến phụ bị sửa rồi hủy)
<printf>^("sau set99: x={x}\n")
~set99(x)&=x                  | thay biến x bằng ô kết quả: x=99 và địa chỉ ô của x đổi theo
int(<memory>^x)~addr_after_x
<if>(addr_before_x == addr_after_x) [
    <printf>^("địa chỉ x không đổi\n")
] <else> [
    <printf>^("địa chỉ x đã đổi (&= thay biến)\n")
]
~set99_ref($x)               | không cần lấy return, ghi thẳng ô gốc (địa chỉ không đổi)
<printf>^("sau set99_ref: x={x}\n")
```


**Lưu ý về `<now>` trong ví dụ này:** `<now>(~set99(x))>x` **không sai cú pháp** - nó hợp lệ như mọi phép ghi tại chỗ - nhưng **sai logic** cho mục đích ở đây: nó chỉ chép nội dung của biến phụ kết quả vào ô nhớ cũ của `x` (địa chỉ không đổi), tức là hủy luôn ý nghĩa thay biến mà ví dụ muốn chỉ ra. Muốn giá trị return **thay thế hẳn biến** (địa chỉ ô của `x` đổi theo ô kết quả) thì dùng `~set99(x)&=x`: `&=` hủy ô cũ của `x` và gắn tên `x` vào ô kết quả. `set99_ref($x)` là đường thứ ba: không cần return cũng không cần `&=` - sửa thẳng ô gốc qua tham chiếu, địa chỉ giữ nguyên.

### Instance và module: nơi `$` bắt buộc

- **Instance:** `$<instance>~<thành_viên>` - phân giải instance theo tên qua chuỗi scope (global, tham số, trường...), không thấy là `NameError`, không có thành viên là `MemberError`. `<now>(...)>$obj~field`, `<memory>dete($obj~field)` và `<memory>^$obj~field` đều tác động thẳng lên ô trường thật của instance từ bất kỳ scope nào có quyền truy cập, và `<memory>^$obj~field` cho cùng handle ở mọi scope trỏ cùng instance+trường. Phân biệt: tên trường trần trong thân phương thức vẫn là binding snapshot của lần gọi (xem FUNC.md), chỉ đường `$...` mới đi thẳng tới ô gốc.
- **Module:** `$` bắt buộc trước tên module trong `@import($Module)~<alias>` (thiếu `$` là lỗi - SPEC VII.1) và trong lời gọi `<$<alias>>(<đối số>)`; dạng trần `<random>(...)` không phải lời gọi module.
- **Instance bị hủy giữa chừng:** nếu biến sở hữu instance bị `dete`/ghi đè/rời scope trong lúc một lần gọi khác vẫn giữ tham chiếu tới nó, mọi truy cập `$` tiếp theo qua tham chiếu đó là `MemberError` (instance đã hủy); handle `int` đã lưu chỉ còn là số hết hiệu lực.

```ko
heal($target) [
    <now>($target~hp + 20)>$target~hp
]

~Monster~m1
~heal($m1)           | trường hp trong m1 tăng trực tiếp, bền sau khi heal trả về
<memory>dete($m1~hp)  | hủy trường hp thật trong m1 ngay từ scope gọi
```


## Ba miền bộ nhớ tách biệt

Ba loại bộ nhớ trong hệ thống **không** dùng chung một allocator mặc định; chúng chỉ giao nhau qua các khối đã chuyển quyền sở hữu tường minh:

| Miền | Sống ở đâu | Cấp phát bởi | Vòng đời |
|------|------------|--------------|----------|
| Bộ nhớ của compiler | Tiến trình biên dịch | Arena cho giai đoạn phân tích (AST, token, dữ liệu tạm suy ra) và GPA cho cấu trúc compiler sống lâu (IR, bảng pass) | Arena giải phóng theo khối khi biên dịch xong từng đơn vị; cấu trúc compiler kết thúc cùng tiến trình biên dịch. Không bao giờ trở thành giá trị `.ko` |
| Bộ nhớ của chương trình `.ko` đang chạy | Tiến trình của binary đã sinh | Kho ô nhớ runtime (`runtime/memory.zig`) qua các lời gọi `ko_rt_*` mà mã đã sinh phát ra | Theo vòng đời ô ở các mục dưới: rời scope, ghi đè, `dete`, hết giá trị tạm, kết thúc tiến trình |
| Bộ nhớ của native module | Cùng tiến trình chương trình, trong thư viện đã nạp | Allocator riêng module tự tạo lập lúc init cho trạng thái nội bộ của nó | Nội bộ module sống tới cuối tiến trình; **giá trị trả ra ngoài ABI** phải cấp phát bằng allocator của runtime (bảng `KoRuntimeApi`) và từ đó thuộc miền runtime |

Trả lời trực tiếp các câu hỏi sở hữu:

- **Object được cấp phát ở đâu?** Object/giá trị `.ko` luôn cấp phát ở miền runtime bằng lời gọi có chủ đích từ mã đã sinh (`ko_rt_alloc_*`, `ko_rt_make_list`, ...) vào kho ô. Cấu trúc của compiler (AST/IR/bảng) không bao giờ thành giá trị chương trình - chúng bị hủy khi biên dịch xong.
- **Ai sở hữu object?** Đúng một ô là chủ sở hữu duy nhất của mỗi khối nội dung (mục Các nguồn cấp phát bên dưới): ô biến/phần tử/trường của miền runtime. Với module, object do module sở hữu nội bộ chỉ được nhìn thấy qua header instance đã khai báo; phần giá trị đã trả ra thuộc về ô phía chương trình và do runtime giải phóng.
- **Khi nào giải phóng?** Đúng bốn điểm: rời scope sở hữu, ghi đè thay nội dung (`<now>`/`<input>`/gán lại), `<memory>dete` hủy tường minh, và giá trị tạm hết vòng đời câu lệnh; cuối tiến trình runtime dọn nốt những gì còn lại sau khi luồng chính kết thúc.
- **Reference được biểu diễn thế nào?** Trong native code, một tham chiếu `$...`/đường chỉ mục là **con trỏ tới ô `KoValue`** trong kho ô của miền runtime; handle người dùng thấy qua `<memory>^` là cặp định danh ô + generation tra được vào đúng ô đó. Con trỏ ô chỉ sống trong phạm vi câu lệnh đang phân giải đường dẫn (xem mục Quyền sở hữu trong ABI.md).
- **Clone sâu hay nông?** Clone **sâu** tại mọi biên tạo biến phụ (sao chép đệ quy chuỗi/bytes/container/instance cùng các ô con mới). Clone nông duy nhất là bản thân con trỏ ô khi đi qua `$`/tham số `$...` - nó không sao chép nội dung, chỉ cùng trỏ một ô. Buffer của list chứa các định danh ô (không phải giá trị) nên việc dịch chuyển phần tử khi xóa không sao chép nông nội dung của chúng.
- **Làm thế nào tránh dangling pointer?** Ba lớp: (1) người dùng không bao giờ cầm con trỏ thô - handle là số nguyên hết hiệu lực sau khi ô bị hủy nhờ generation; (2) phân giải đường dẫn luôn xuất phát từ ô gốc đang sống và kho ô kiểm tra ô còn sống/generation khớp trước khi trả con trỏ (luôn kiểm tra ở bản debug, và đường dẫn xuất phát từ gốc sống nên bản phát hành không truy cập ô đã hủy); (3) sở hữu một-chủ + `dete` làm biến **biến mất** (MEMORY-ko mục Giải phóng) biến use-after-free thành `NameError`/`MemberError` ở tầng đặt tên thay vì truy cập bộ nhớ đã giải phóng.
- **Lỗi giữa quá trình khởi tạo?** Chuỗi cấp phát/dựng object dùng rollback kiểu `errdefer` ở tầng mã đã sinh/runtime: lỗi ở bất kỳ bước nào giải phóng toàn bộ phần đã tạo một phần, đích đến giữ nguyên nội dung cũ (ghi đè) hoặc không được tạo (khai báo/instance mới), rồi trạng thái lỗi đi về landing pad qua `KoStatus` - không để lại object nửa vời cho chương trình nhìn thấy.


## Các nguồn cấp phát và chủ sở hữu

Mọi nội dung sở hữu đều được cấp phát qua allocator tường minh của runtime và thuộc về đúng một ô. Bảng dưới đây liệt kê nơi nội dung ra đời và thời điểm nó được giải phóng tự động (ngoài giải phóng tường minh bằng `dete`):

| Nguồn cấp phát | Nội dung được tạo | Kết thúc tự động |
|----------------|-------------------|-------------------|
| Khai báo `string("<literal>")~x` | Bản sao sở hữu của literal (literal trong mã nguồn không bao giờ bị giải phóng) | Ô của `x` bị hủy/ghi đè, hoặc `dete(x)` |
| Khai báo `bytes(n)~buf` | Vùng đệm **được lấp đầy bằng 0** đủ n byte (**quyết định thiết kế** - vùng đệm mới không chứa dữ liệu cũ từ bộ nhớ đã dùng) | Như trên |
| `bytes(<encode(...)>^(...))` | Vùng đệm chứa đúng các byte đã mã hóa | Như trên |
| Literal tuple/list | Ô chứa cho chính dãy và một ô riêng cho mỗi phần tử; phần tử lồng nhau sở hữu khối đệ quy | Ô của biến chứa dãy bị hủy/ghi đè/`dete` (giải phóng đệ quy) |
| Literal dict `(k{v}, ...)` | Ô chứa cho dict, ô khóa và ô giá trị cho từng mục | Như trên; khóa bị ghi đè không xóa mục |
| `<str1> + <str2>`, `<list1> + <list2>` | Nội dung **mới** (nối chuỗi/dãy); hai toán hạng giữ nguyên | Biến đích của kết quả |
| Đọc chỉ mục/trường `v<i>`, `$o~f` | **Bản sao (clone)** của nội dung tại ô đích (TYPE.md) | Bản tạm của biểu thức kết thúc câu lệnh |
| Đối số hàm thường, giá trị trả về | Clone vào ô của **biến phụ** tham số ở scope được gọi (địa chỉ khác ô của đối số ở điểm gọi) / clone ra ô của biến đích ở điểm gọi (FUNC.md); tham số `$...` là ngoại lệ - buộc thẳng ô gốc, không clone | Biến phụ kết thúc khi lần gọi kết thúc; ô đích theo vòng đời của nó |
| `<input>` vào biến đích | Nội dung mới phân tích từ dòng đọc được, thay cho nội dung cũ | Ô đích (nội dung cũ được giải phóng ngay khi thay thành công) |
| Tạo instance `~Lớp~obj` | Ô chứa của instance và một ô cho mỗi trường | Ô của biến instance bị hủy/ghi đè/`dete` |

### Quy tắc chuyển sở hữu

- **Chỉ một chủ:** mỗi khối nội dung có đúng một ô sở hữu tại mọi thời điểm. Mọi đường đi qua biên (gán vào scope khác, truyền đối số, trả về, đọc chỉ mục, chèn vào container) đều phải **clone** nội dung sang ô mới và giải phóng bản tạm nếu có - không bao giờ tạo hai lvalue cùng sở hữu một khối. Nhờ đó không tồn tại con trỏ lơ lửng nhìn thấy được từ ngôn ngữ. Mỗi lần clone qua biên như vậy tạo một biến phụ với ô riêng (kể cả khi nội dung bằng hệt ô gốc), nên `<memory>^` của ô đích khác `<memory>^` của ô gốc.
- **Ngoại lệ lát cắt (view):** lát cắt của list/tuple là ngoại lệ có chủ đích duy nhất cho quy tắc một-chủ/clone qua biên ở trên: mô tả view không sở hữu ô phần tử nào mà mượn tạm backing của dãy gốc (như slice của Zig), backing được giữ sống bằng bộ đếm tham chiếu tới khi view cuối bị hủy. Chi tiết ở `LIST.md` mục Sở hữu.
- **Ghi đè an toàn (thứ tự):** `<now>(<mới>)>x` **không tạo thêm một biến mới** - `x` phải đã tồn tại, và `<now>` **ghi thẳng qua địa chỉ (ô nhớ) của `x`**: đánh giá/phân tích giá trị mới trước, rồi giải phóng nội dung cũ ngay trong ô đó và lắp nội dung mới vào cùng ô, nên handle của `x` không đổi. Dấu `$` trước tên đích là tùy chọn ở đây: `<now>(v)>$x` và `<now>(v)>x` đều ghi thẳng vào cùng ô đó, không qua biến phụ nào chứa dữ liệu trung gian (xem mục Tham chiếu `$`). `<input>` đọc vào `x` (dạng 2) cũng thay nội dung trong cùng ô như vậy. Lỗi khi đánh giá/phân tích (ví dụ `ParseError` của `<input>`) để nguyên nội dung cũ của `x`. Tự gán `<now>(x)>x` là no-op, giữ nguyên handle và nội dung. Nhắm `<now>` vào tên chưa khai báo hoặc đã bị `<memory>dete` hủy là `NameError` - `<now>` không bao giờ tự tạo biến mới thay thế. Tạo biến phụ chỉ xảy ra khi giá trị đi qua biên scope bằng giá trị hoặc thành giá trị tạm của biểu thức (mục Tham chiếu `$` bên dưới); bản thân `<now>` trong cùng scope không tạo biến phụ.
- **Chèn vào container:** phần tử của literal được đánh giá rồi chuyển vào ô phần tử của nó; bản tạm sinh ra trong quá trình đánh giá được giải phóng ngay sau khi chuyển xong. Thêm phần tử mới vào dict (khóa chưa có) tạo ô giá trị mới; ghi đè khóa đã có giải phóng nội dung cũ của mục đó.

## Lấy địa chỉ: `^`

### Cú pháp

- Dạng biểu thức chuẩn: `<memory>^<lvalue>`, viết kèm ngoặc đơn quanh toán hạng cũng được chấp nhận: `<memory>^(<lvalue>)`.
- Đứng riêng thành câu lệnh (`<memory>^h` theo SPEC IV.5) thì kết quả bị bỏ qua, tương đương tính rồi hủy bản tạm - không có tác dụng phụ nào khác ngoài lỗi có thể xảy ra khi phân giải đường dẫn.

### Logic thực thi

- Phân giải đường dẫn tới ô đích và trả handle của nó (kiểu `int`). Không đọc nội dung của lvalue: lấy địa chỉ của biến đang `null` vẫn hợp lệ và trả handle của ô chưa có nội dung - giống lấy địa chỉ biến chưa khởi tạo. Ngược lại mọi thao tác đọc **giá trị** của ô `null` đều là `TypeError` (TYPE.md). Biến đã bị `dete` thì không còn tồn tại để lấy địa chỉ nữa (`NameError`, xem mục lỗi bên dưới).
- Lấy địa chỉ hai lần cùng một lvalue cho hai handle bằng nhau chừng nào ô còn sống.
- Lấy địa chỉ phần tử của container không sao chép phần tử: handle là của ô phần tử thật trong container, không phải của bản clone đọc ra.

### Lỗi có thể xảy ra

- `NameError`: gốc của đường dẫn chưa được khai báo.
- `NameError` (cùng lỗi đó): gốc đường dẫn đã từng tồn tại nhưng vừa bị `<memory>dete` hủy - biến không còn nữa.
- `TypeError` (lúc biên dịch): toán hạng không phải lvalue.
- `TypeError` (lúc chạy): một mắt xích trung gian của đường dẫn đang `null`, khoảng cách chỉ mục ngoài phạm vi thì là `IndexError` và khóa vắng là `KeyError` (theo đúng quy tắc truy cập chỉ mục ở TYPE.md) ngay tại câu lệnh lấy địa chỉ.

## Giải phóng tường minh: `<memory>dete(...)`

### Cú pháp

- `<memory>dete(<lvalue>)` luôn là câu lệnh đứng riêng, không dùng được trong biểu thức và không có giá trị trả về.
- Toán hạng được hiểu là **đường dẫn lvalue**, không phải giá trị handle: lưu handle vào biến `int` rồi gọi `dete` trên biến đó giải phóng ô của biến đó (thường chỉ là một ô `int`), **không** giải phóng ô mà handle trỏ tới. Ngôn ngữ không có API giải phóng qua handle.

### Logic thực thi

1. Phân giải đường dẫn tới ô đích (các lỗi phân giải như ở mục `^`).
2. Giải phóng **đệ quy** toàn bộ nội dung ô sở hữu: buffer của `string`/`bytes`; với list/dict/instance thì giải phóng từng ô phần tử/trường con trước rồi tới khối chứa. Sau bước này nội dung không còn truy cập được qua đường dẫn đó nữa - đây là xóa tất định, không phải đánh dấu chờ thu gom.
3. **Hủy hoàn toàn lvalue và ô của nó:** biến bị loại khỏi scope hiện tại; phần tử list/tuple bị loại khỏi dãy (các phần tử sau dịch chuyển lên một vị trí, độ dài giảm 1 - ô gắn với phần tử nên handle của chúng giữ nguyên dù vị trí đổi); mục dict bị xóa hẳn (cả khóa lẫn giá trị đều biến mất); trường bị loại khỏi instance. Không để lại placeholder nào - không `null`, không `none`. Handle đã lưu trước đó thành handle hết hiệu lực: nó vẫn là một `int` thường nằm trong biến chứa nó, nhưng không bao giờ bằng handle của ô được tạo sau đó (nhờ generation).
4. **Không dùng lại được tại chỗ:** mọi truy cập, `<now>(...)>tên`, `<input>(tên)`, hay một `^`/`dete` thứ hai nhắm vào đường dẫn vừa hủy đều là `NameError` như biến chưa từng khai báo (với phần tử/trường đã hủy thì lỗi tương ứng là `IndexError`/`KeyError`/`MemberError` sau khi phần tử dịch chuyển hoặc biến mất). Muốn có lại biến, khai báo mới bằng câu khai báo thông thường (ví dụ `string("mới")~s`) - tên đã được giải phóng khỏi scope nên khai báo lại cùng tên là hợp lệ, và đó là biến mới với ô mới, handle mới. Đây khác hẳn ghi đè bằng `<now>`, vốn giữ nguyên biến mà chỉ thay nội dung.

### Ví dụ

```ko
((1, 2), (3, 4))~matrix
<memory>dete(matrix<1>)
<printf>^("matrix={matrix}\n")       | matrix=((1, 2)) - phần tử thứ 2 biến mất hẳn, dãy còn một phần tử

bytes(8)~buf
<memory>dete(buf)
int(<len>^(buf))~n                     | NameError: buf không còn tồn tại sau dete
```

### Trường hợp đặc biệt và lỗi

- `dete` trên biến đang `null` nhưng **vẫn tồn tại** (chưa từng có nội dung): **`MemoryError`** (lỗi mới định nghĩa trong tài liệu này, bắt bằng `<catch>(`MemoryError`)`) - ô chưa có gì để giải phóng. Phân biệt với biến **đã bị `dete`**: biến đó không còn tồn tại nên `dete` lần nữa (và mọi truy cập khác) là `NameError`, không phải `MemoryError`.
- `dete` trên biến đang giữ `none`: `TypeError` (nội dung bất biến không giải phóng/tái sử dụng được).
- `dete` trên ô của `int`/`freal`/`booling`/`byte`: hợp lệ - không có khối heap phụ nào cần thu hồi, và như mọi kiểu khác, tác dụng quan sát được là biến biến mất hoàn toàn khỏi scope, không phải trở thành `null`.
- `dete` vào giữa chừng vòng lặp đang duyệt container: không có trình duyệt bộ lặp trong ngôn ngữ (vòng lặp dùng chỉ số nguyên), nên không tồn tại lỗi vô hiệu hóa bộ lặp; phần tử vừa bị `dete` bị loại khỏi dãy và các phần tử sau dịch chuyển lên một vị trí (không có placeholder `null` nào giữ chỗ).

## Vòng đời và thu hồi tự động

- **Rời scope:** khi một khối kết thúc (main, thân hàm/phương thức, khối lặp của từng lần lặp, thân `<catch>`), mọi ô khai báo trong khối đó giải phóng nội dung đệ quy của chúng rồi bị hủy; handle của chúng hết hiệu lực và không bao giờ tái xuất hiện.
- **Ghi đè:** mỗi lần nội dung của một ô được thay bằng giá trị mới, nội dung cũ được giải phóng đúng một lần (xem quy tắc ghi đè an toàn ở mục Các nguồn cấp phát).
- **Kết thúc chương trình:** mọi ô còn sống được giải phóng khi tiến trình dừng (kể cả kết thúc vì lỗi runtime không bắt được); lúc này runtime không để lại bộ nhớ nào cho hệ điều hành phải thu dọn mới xong.
- **Không thu gom theo kiểu GC:** không có bộ thu gom được kích hoạt theo ngưỡng; thu hồi là tất định (deterministic) tại các điểm trên cộng với `dete` tường minh. Rò rỉ chỉ có thể xảy ra khi một khối nội dung bị mất tham chiếu mà không đi qua các đường trên - thiết kế sở hữu một-chủ-hữu ở trên ngăn việc này trong mã `.ko` đúng quy tắc.
- **Arena/GPA ở tầng cài đặt (không lộ ra ngôn ngữ):** giai đoạn phân tích biên dịch dùng arena giải phóng theo khối; giá trị runtime sống lâu dùng GeneralPurposeAllocator có gắn thẻ nhớ ở bản debug để phát hiện rò rỉ/double-free trong lúc phát triển, đúng SPEC IV.7.2. Người viết `.ko` không thao tác trực tiếp được vào arena biên dịch; `dete` chỉ tác động lên ô/nội dung runtime.

## Ví dụ đầy đủ vòng đời

```ko
[
    bytes(<encode(`UTF-8`)>^("Xin chào .ko\n"))~payload
    int(<memory>^payload)~addr_payload
    <printf>^("payload tại ô {addr_payload}, dài {<len>^(payload)} byte\n")

    <memory>dete(payload)
    <printf>^("sau dete: {payload}\n")

    <catch>(`NameError`) [
        <printf>^("payload không còn tồn tại sau khi dete\n")
    ]
]
```

Dòng in đầu: `payload tại ô <handle>, dài 13 byte` (chuỗi "Xin chào .ko" + LF có 13 byte UTF-8: `à` và `ò` mỗi ký tự 2 byte). Dòng in thứ hai **không xuất hiện**: tới `{payload}`, biến `payload` đã biến mất hoàn toàn nên việc đọc tên đó phát `NameError` (như biến chưa từng khai báo), cả câu `<printf>` bị hủy theo đúng nguyên tắc nguyên tử (xem PRINT.md), `NameError` bị `<catch>` trong cùng main block bắt, và dòng "payload không còn tồn tại sau khi dete" được in thay thế. Handle lưu trong `addr_payload` giờ là handle hết hiệu lực của một ô đã hủy. Ô của `addr_payload` tự được giải phóng khi rời main block.

### Dete lần hai: biến đã không còn tồn tại

```ko
string("dữ liệu")~s
<memory>dete(s)
<memory>dete(s)                         | NameError: s không còn tồn tại (đã bị dete ở dòng trên)
```

```ko
[
    string("dữ liệu")~s
    <memory>dete(s)
    <memory>dete(s)

    <catch>(`NameError`) [
        <printf>^("s đã biến mất hoàn toàn sau lần dete đầu\n")
    ]
    string("dữ liệu mới")~s              | khai báo mới cùng tên (ô mới) sau khi bắt lỗi
]
```

## Quan hệ với các system tag khác

- `<len>^(<bytes/string/list/dict>)`: chỉ đọc độ dài, không thay đổi ô hay nội dung, không giải phóng gì. Đo độ dài của lvalue đã `dete` là đọc một tên không còn tồn tại -> `NameError`.
- `<encode(...)>^("<chuỗi>")`: tạo **nội dung mới** trong ô đích khi dùng trong khai báo `bytes(...)` (bảng nguồn cấp phát); bản thân phép mã hóa không sửa chuỗi nguồn.
- `<now>(<giá trị>)><tên>`: ghi thẳng qua địa chỉ/ô của biến đích **đã tồn tại** - thay nội dung bên trong ô theo quy tắc ghi đè an toàn ở trên, handle không đổi, không tạo biến mới và không qua biến phụ chứa dữ liệu trung gian (dấu `$` trước tên đích là tùy chọn, có hay không `$` đều ghi thẳng như nhau); nội dung cũ được giải phóng đúng một lần kể cả khi giá trị mới đến từ chính ô đó tự gán (no-op). Gán vào biến chưa khai báo/đã bị `dete` là `NameError` - `<now>` không hồi sinh và không tạo biến thay thế.
- `<input>`: đọc và phân tích xong mới thay nội dung đích còn tồn tại (xem INPUT.md); lỗi đọc không đụng tới nội dung cũ. Đích dạng 2 đã bị `dete` là `NameError`; có tên đã hủy thì khai báo lại bằng dạng 3 (khai báo mới).
- `<enone>^(<tên>)`: chuyển ô sang `none` - ô vẫn tồn tại với handle của nó, nhưng từ đó không `dete` được nữa (`TypeError`) và không gán lại được (TYPE.md).

## Lỗi có thể xảy ra về bộ nhớ

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| Lỗi cú pháp | toán hạng của `^` không phải lvalue; `<memory>dete` thiếu ngoặc/toán hạng; dùng `dete` trong biểu thức | biên dịch (không chạy mã) |
| `MemoryError` (**lỗi mới định nghĩa trong tài liệu này**) | `dete` trên ô đang `null` nhưng biến vẫn tồn tại (chưa có nội dung để giải phóng; `dete` lần hai trên biến **đã hủy** là `NameError`, xem hàng dưới) | runtime, bắt được bằng `<catch>(`MemoryError`)` |
| `TypeError` | `dete` trên ô đang giữ `none`; mắt xích trung gian của đường dẫn đang `null`; toán hạng `^` không phải lvalue (biên dịch) | runtime/biên dịch |
| `IndexError` / `KeyError` | phân giải đường dẫn chỉ mục/khóa khi lấy địa chỉ hay `dete` | runtime |
| `NameError` | gốc đường dẫn chưa được khai báo, **hoặc gốc/đích đã bị `<memory>dete` hủy trước đó** (biến không còn tồn tại trong scope) | runtime |
| `RangeError` | `bytes(n)` với n âm khi tạo nội dung (TYPE.md) | runtime |
| `OutOfMemory` | cấp phát bất kỳ nội dung nào thất bại (vùng đệm `bytes` quá lớn, nối chuỗi, clone khi ghi đè...) | runtime |

**Quyết định thiết kế:** mọi lỗi bộ nhớ đều là lỗi `int`/`TypeError`/`MemoryError` có thể bắt bằng `<catch>`, không bao giờ là crash tiến trình - `dete` trên ô `null` đang tồn tại bị chặn bằng `MemoryError`, còn `dete`/đọc lần hai trên biến đã hủy là `NameError` ngay ở bước phân giải tên - đều trước khi chạm tới allocator. Cấp phát thất bại không để lại nội dung nửa chừng: ô đích giữ nguyên nội dung cũ nếu có (nguyên tắc ghi đè an toàn).

## Hàm/file chịu trách nhiệm (thiết kế đích)

| File đích | Trách nhiệm | Hàm/entrypoint thiết kế |
|-----------|-------------|-------------------------|
| `src/runtime/memory.zig` (**file mới đề xuất**) | Kho ô nhớ runtime: tạo/hủy ô kèm generation, cấp handle, giải phóng đệ quy nội dung của một đường dẫn, chính sách tái sử dụng số hiệu ô | `MemoryStore.allocSlot`, `MemoryStore.destroySlot`, `MemoryStore.addressOf(path)`, `MemoryStore.detePath(path)`, `freeContent(allocator, value)` |
| `src/core/value.zig` | Giải phóng nội dung của từng biến thể `Value` (đệ quy cho container/instance) dùng chung cho `dete`, ghi đè và rời scope; sao chép nội dung khi clone | `Value.deinit`, `Value.clone`, `Value.freeContent` |
| `src/core/arena.zig` | Tầng allocator: arena cho biên dịch/phân tích, GPA cho nội dung runtime dài hạn, gắn thẻ nhớ bản debug | `RuntimeAllocator` helpers |
| `src/semantic/resolver.zig` | Kiểm tra tĩnh toán hạng của `^`/`dete` phải là lvalue hợp lệ; đăng ký ô cho mọi khai báo/phần tử/trường mới | `validateLvaluePath` |
| `src/backend/codegen.zig` | Phát mã: tạo/hủy ô tại khai báo và rời scope, gọi `addressOf`/`detePath`, giải phóng nội dung cũ khi ghi đè | `emitMemoryAddress`, `emitDete`, `emitScopeCleanup` |
| `src/frontend/parser.zig` | Phân tích hai dạng `<memory>^<lvalue>` và `<memory>dete(<lvalue>)` (kể cả trong biểu thức hệ thống) | `parseMemoryOpStmt` |

Ghi chú hiện trạng (không phải chuẩn đích): repo hiện tại mới có đường khung của `<memory>` - parser phân tích hai dạng ở `parseMemoryOpStmt` (`src/parser.zig:818`) sinh `MemoryOp{address|dete}` (`src/ast.zig:165`); tầng thực thi ở `src/vm.zig:589` đánh giá biểu thức toán hạng rồi `deinit` kết quả đó, dạng system-tag ở `evaluateSystemTag` (`src/vm_value_ops.zig:1101`) trả `0`, và dạng bytecode ở `src/vm.zig:1362` đẩy chuỗi hằng `"0x7fff"` - cả ba đều là stub chưa cho handle thật và chưa giải phóng biến đích. Thiết kế ở file này thay thế stub đó bằng kho ô thật ở `runtime/memory.zig`.

## Checklist kiểm thử hệ thống bộ nhớ

1. Handle: hai lần `^` cùng lvalue bằng nhau; ghi đè nội dung không đổi handle; phần tử/trường khác nhau có handle khác nhau; handle của ô đã hủy không bao giờ xuất hiện lại dưới dạng bằng handle cũ (generation).
sau `dete`, truy cập lại là `NameError` (biến), `KeyError` (mục dict vừa xóa), `MemberError` (trường vừa hủy) hoặc phần tử đã dịch chuyển vào vị trí đó (list/tuple), và in nguyên tử theo PRINT.md không để lại nửa dòng; các phần tử/trường còn lại không bị ảnh hưởng.
3. Dete lần hai: `dete` hai lần liên tiếp trên cùng tên -> lần hai là `NameError` vì biến đã biến mất, tiến trình tiếp tục chạy; khai báo lại cùng tên tạo ô mới (handle khác handle cũ đã lưu).
4. Ghi đè an toàn: giá trị mới lỗi đánh giá/phân tích để nguyên nội dung cũ; tự gán no-op không đổi handle; failed allocation không làm hỏng nội dung đích.
5. Vòng đời: biến cục bộ trong hàm/vòng lặp giải phóng khi rời scope (đệ quy kiểm tra bằng bộ đếm cấp phát của allocator ở bản debug, không rò rỉ sau nhiều lần gọi đệ quy); `dete` trong thân hàm chỉ ảnh hưởng bản sao của lần gọi đó.
6. Toán hạng không phải lvalue (literal, biểu thức, kết quả gọi hàm) bị từ chối lúc biên dịch; đường dẫn qua `null`/`KeyError`/`IndexError` phát đúng lỗi ngay tại câu lệnh `<memory>`.
7. Tham chiếu `$`: biến thường dùng `$` tùy chọn (có/không đều ghi thẳng cùng ô qua `<now>`, không biến phụ); module và instance bắt buộc `$`; tham số `$a`/`$b` không kèm kiểu buộc thẳng vào ô của đối số lvalue nên sửa/xóa từ trong hàm tác động biến gốc, trong khi tham số thường vẫn clone như FUNC.md.
8. Biến phụ qua biên scope: truyền biến vào tham số thường thì địa chỉ trong hàm khác địa chỉ biến gốc (kiểm bằng `<memory>^`), sửa biến phụ không sửa gốc; tham số `$...`, đường `$instance~field` và `<now>` tại chỗ giữ nguyên địa chỉ ô.
