# IR (biểu diễn trung gian) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần IV.7 (thuật toán/kiến trúc), XVI (pipeline biên dịch) và XVII.2 (cây dự án). Đây là **thiết kế đích** cho IR của `.ko` (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu. File liên quan: mô hình ô nhớ và biến phụ xem `MEMORY-ko.md`; hợp đồng gọi runtime xem `ABI.md`; tối ưu vòng lặp xem `LOOP.md`; cây thư mục file xem `file-organization.md`.

## Quyết định tổng thể: SSA lai (SSA values + memory cells)

IR là **SSA có kiểu lỏng** gồm hai loại giá trị phân biệt tường minh:

- **Giá trị SSA (`ValueId`):** kết quả của biểu thức thuần (số học, so sánh, hằng, kết quả phép toán tạm) - mỗi giá trị định nghĩa đúng một lần, tuân thủ quy tắc thống trị ở mục Dominance. Đây là phần được tối ưu vòng lặp và cấp phát thanh ghi tiêu thụ.
- **Ô nhớ (`CellId`, vẫn là một `ValueId` với kiểu `cell`):** ô của biến/phần tử/trường mà chương trình có thể lấy địa chỉ (`<memory>^`), giải phóng (`dete`) hoặc ghi xuyên scope qua `$` - các ô này **không** bị SSA hóa thành biến thể mới mỗi lần gán. Tên biến `.ko` luôn hạ xuống ô, giá trị đọc ra là SSA bằng `load_cell`.

Phương án bị loại: hạ thẳng AST xuống mã máy không qua IR (không có CFG/pass manager để tối ưu vòng lặp và kiểm tra), và SSA thuần cho cả biến có tên (không biểu diễn được địa chỉ ổn định của `<memory>^`/tham chiếu `$`/giữ ô qua các vòng lặp một cách tự nhiên).

## Cấu trúc module, hàm và khối cơ bản

```text
IrModule
  functions[]           ; một IrFunction cho mỗi hàm/phương thức/module entry (main)
  string_pool[]         ; hằng chuỗi dùng chung, index bằng ConstId
  classes[]             ; metadata lớp: tên, trường (tên + kiểu ô), phương thức (tên -> function id)
IrFunction
  name, signature       ; tham số gồm từng mục {tên, kind: value|cell, type}
  blocks[]              ; BasicBlock, phần tử đầu là entry block
  handlers[]            ; bảng catch của hàm: {error_type, landing_block}
  next_value_id         ; bộ đếm ValueId cấp phát đơn điệu trong hàm
BasicBlock
  id, label             ; định danh số + nhãn đọc được cho dump/debug
  phis[]                ; chỉ ở đầu khối
  insts[]               ; lệnh thông thường theo thứ tự
  term                  ; đúng một terminator ở cuối khối
```

- Mỗi file `.ko` hạ xuống đúng một `IrModule`: một hàm cho main block, một hàm cho mỗi khai báo hàm, một hàm cho mỗi phương thức (tên hàm phương thức gồm lớp, ví dụ `Monster.take_damage`), các module native không có IR riêng - chúng vào qua bảng xuất khẩu ở ABI.md.
- `BasicBlock` là dãy lệnh thẳng không có lệnh điều khiển ở giữa: vào bằng đầu khối (hoặc nhảy từ predecessor), ra chỉ bằng terminator duy nhất. Entry block là khối đầu tiên và không có predecessor.

## Hệ thống kiểu IR

Kiểu của giá trị SSA là một **nấc trong lưới kiểu** (lattice), đi từ cụ thể tới `any` (không xác định - giá trị `KoValue` động runtime, xem ABI.md):

| Kiểu | Ý nghĩa | Ghi chú |
|--------|---------|---------|
| `never` | Không tới được (đáy) | Kết quả của khối kết thúc bằng `unreachable`/`resume` |
| `int`, `freal`, `booling`, `byte` | Số học/logic vô hướng | Từ literal và phép toán cùng kiểu |
| `string`, `bytes` | Dãy byte/UTF-8 | `len`/concat bảo toàn kiểu |
| `list`, `dict` | Container | Kiểu phần tử không được khóa ở tầng IR (runtime mang dữ liệu) |
| `instance(<Lớp>)` | Đối tượng của một lớp cụ thể | Dùng để phân giải phương thức lúc biên dịch khi tĩnh được |
| `null`, `none` | Hai trạng thái đặc biệt của TYPE.md | Chỉ sinh ra tại load_cell của ô đang ở trạng thái đó / hằng `none` |
| `cell` | Con trỏ ô nhớ (không phải giá trị `.ko`) | Chỉ dùng làm toán hạng của các lệnh ô; không bao giờ thoát ra ngoài IR thành giá trị chương trình |
| `any` | Không xác định (đỉnh) | Join của hai kiểu khác nhau tại phi; phần lớn giá trị load_cell từ ô chưa rõ kiểu |

Join tại phi: hai kiểu giống nhau cho chính kiểu đó; `never` biến mất; còn lại cho `any` (ngoại lệ `instance(A)` với `instance(B)` khác lớp cũng cho `any`). Kiểm tra tương thích khi ghi vào ô dùng kiểu đã xác định của ô theo NOW.md, không dùng lưới IR để ép kiểu ngầm bao giờ.

## Biểu diễn lệnh và terminator

```zig
pub const ValueId = u32;
pub const BlockId = u32;
pub const Operand = union(enum) { value: ValueId, konst: ConstId, block: BlockId };

pub const IrInst = struct {
    op: Opcode,
    result: ?ValueId,          // null với lệnh không sinh giá trị SSA (store_cell)
    operands: [3]Operand,      // tối đa 3 toán hạng; thừa nằm trong side table theo opcode
    aux: AuxData,              // tên/khóa/hằng/lớp theo opcode (index vào side table của module)
    span: Span,                // vị trí nguồn cho chẩn đoán
    may_error: bool,           // lệnh có thể phát lỗi runtime -> codegen chèn kiểm tra trạng thái
};

pub const Phi = struct { result: ValueId, incoming: []const PhiInput };
pub const PhiInput = struct { block: BlockId, value: ValueId };

pub const Terminator = union(enum) {
    ret: ?ValueId,             // trả về từ hàm (null = rơi khỏi thân, trả null)
    br: BlockId,               // nhảy vô điều kiện
    cond_br: struct { cond: ValueId, then_block: BlockId, else_block: BlockId },
    resume,                    // lan truyền lỗi ra hàm gọi (không có handler khớp)
    unreachable,               // khối không bao giờ tới được về ngữ nghĩa
};
```

### Bảng opcode

| Nhóm | Opcode | Toán hạng / kết quả | Ngữ nghĩa và lỗi |
|------|--------|---------------------|-----------------|
| Hằng | `const_int`, `const_freal`, `const_bool`, `const_string`, `const_none` | `aux` = hằng (string qua pool); kết quả SSA | Tạo giá trị vô hướng; `const_string` sinh chuỗi sở hữu mới mỗi lần lệnh chạy |
| Ô nhớ | `alloc_cell` | `aux` = tên/kiểu ô; kết quả kiểu `cell` | Tạo ô cho một khai báo/biến phụ trong scope hiện tại của IR |
| | `load_cell` | toán hạng `cell`; kết quả `any`/kiểu ô | Đọc nội dung ô (clone ra giá trị tạm); ô đang `null` cho giá trị `null` - đọc tên biến `null` chưa gán đã bị chặn ở tầng tên trước lệnh này |
| | `store_cell` | toán hạng `cell`, giá trị; không kết quả | Thay nội dung ô (ngữ nghĩa `<now>`/ghi tham số): giá trị đã đánh giá xong mới giải phóng cũ và lắp mới; lỗi kiểu đích phát ở bước kiểm tra trước đó |
| | `ref_field` | toán hạng giá trị instance, `aux` = tên trường; kết quả `cell` | Đường `$instance~trường` lấy ô trường thật; trường vắng là `MemberError` |
| | `ref_index` | toán hạng container, chỉ số/khóa; kết quả `cell` | Ô phần tử/mục dict cho đường ghi; ngoài phạm vi `IndexError`, khóa trung gian vắng `KeyError` (khóa dict cuối được tạo mục khi đi qua `store_cell` đích mới - xem lowering) |
| Số học | `add`, `sub`, `mul`, `div`, `rem` | hai toán hạng vô hướng; kết quả `int`/`freal` theo toán hạng | `int` kiểm tra tràn (`OverflowError`), chia/dư 0 là `DivideByZeroError`; sai kiểu là `TypeError`; `may_error=true` |
| | `neg` | một toán hạng | Đảo dấu số; tràn với `-INT64_MIN` là `OverflowError` |
| So sánh | `cmp_eq`, `cmp_ne`, `cmp_lt`, `cmp_le`, `cmp_gt`, `cmp_ge` | hai toán hạng; kết quả `booling` | Strict typing theo TYPE.md; với list/dict so sánh đệ quy, với instance so danh tính |
| Logic | `to_bool` | một toán hạng; kết quả `booling` | Truthiness dùng chung (IFELSE.md); `&&`/`%%` **không** là opcode - lowering tách chúng thành khối điều kiện ngắn mạch kèm phi kết quả booling |
| Container | `make_list` | toán hạng là các phần tử; kết quả `list` | Tạo dãy mới, phần tử được clone vào các ô phần tử riêng |
| | `make_dict` | `aux` = side table các cặp (khóa hằng/biểu thức, giá trị); kết quả `dict` | Nạp từng mục, khóa trùng mục sau ghi đè mục trước |
| | `index_load` | container, chỉ số/khóa; kết quả clone của phần tử | Đọc như giá trị (tách khỏi `ref_index` khi chỉ đọc); lỗi biên/khóa như trên |
| | `len_of` | một toán hạng container/string/bytes; kết quả `int` | `<len>`; kiểu khác là `TypeError` |
| Gọi | `call_user` | `aux` = function id; toán hạng đối số giá trị | Gọi hàm đã biết lúc biên dịch; sai số đối số là `ArgumentError` do lowering/codegen phát hiện trước khi gọi |
| | `call_method` | toán hạng đầu là instance, `aux` = tên phương thức, các toán hạng sau là đối số | Phân giải phương thức theo lớp của instance lúc chạy (instance động) hoặc tĩnh khi kiểu đã biết |
| | `call_runtime` | `aux` = tên hàm runtime (theo ABI.md); toán hạng giá trị/`cell` tùy hàm | Các system tag thi hành ở runtime: `<printf>`, `<input>`, `<encode>`, `<memory>` lấy địa chỉ, `<enone>`, `type()` |
| | `call_module` | `aux` = alias module; toán hạng đối số | Lời gọi `<$alias>(...)` tới hàm xuất khẩu của module native theo ABI.md |
| Chuyển đổi / sao chép | `clone` | một toán hạng; kết quả bản sao sâu | Hạ xuống tường minh tại mọi điểm tạo biến phụ (đối số thường, đọc chỉ mục, trả về...) để pass/codegen thấy rõ chi phí sở hữu |
| | `convert` | `aux` = kiểu đích tường minh; một toán hạng | Chỉ cho ép kiểu khai báo tường minh (`int(x)`, `bytes(x)`...); không phát sinh ép ngầm |
| Ngoại lệ | `landing` | Chỉ là lệnh đầu tiên của landing block; kết quả là giá trị lỗi | Đánh dấu điểm vào khi một lệnh `may_error` thất bại; codegen liên kết nó với kiểm tra trạng thái sau lệnh tương ứng |

### Terminator và CFG

- Mỗi khối kết thúc bằng đúng một terminator; `ret`/`resume`/`unreachable` không có successor, `br` có một, `cond_br` có hai. Predecessor/successor là quan hệ suy ra từ terminator, được tính bởi analysis CFG (`cfg.zig`) và không lưu trùng trong khối.
- Cạnh tới hạn (critical edge: khối nguồn có nhiều successor và khối đích có nhiều predecessor) được tách thành khối trung gian rỗng trước khi chèn phi cập nhật giá trị - lowering dùng builder tự tách, pass `loop_simplify` tách nốt các cạnh còn lại trước tối ưu vòng lặp.
- Vòng lặp tự nhiên được nhận diện từ cạnh ngược (back edge) về một khối thống trị điểm đầu của nó; header của vòng là khối thống trị đó (dùng cho unroll ở tầng pass).

## Phi và quy tắc SSA

- `phi` chỉ xuất hiện ở đầu khối, mỗi `phi` có đúng một mục nhập cho mỗi predecessor và định nghĩa một `ValueId` duy nhất dùng trong khối và các khối bị khối này thống trị.
- Giá trị trong mục nhập phi phải được định nghĩa tại cuối khối tiền lệ tương ứng (hoặc là chính phi của khối tiền lệ) - kiểm tra này chạy ở mọi lần verify.
- Lowering sinh phi cho: kết quả của biểu thức `&&`/`%%` ngắn mạch qua nhiều khối, biến tạm chỉ đọc dùng chung sau một chuỗi if/elif/else khi nhánh nào cũng gán nó (ở tầng tên `.ko`, gán vào biến có tên đi qua `store_cell` vào ô - phi chỉ cần cho các tạm SSA thuần), và bộ tích lũy của vòng lặp đã được tối ưu thành dạng SSA thuần khi pass chứng minh được an toàn.

## Hạ xuống từ AST (lowering)

Builder API (`ir.zig`): `createBlock`, `setInsertBlock`, `emit(op, operands, aux)`, `emitTerminator` - mọi khối đều được tạo tường minh, không có lệnh nhảy ngầm. Quy tắc hạ xuống chính:

| Cấu trúc AST | Hạ xuống IR |
|--------------|-------------|
| Khai báo biến `<kiểu>(expr)~tên` | `alloc_cell` rồi đánh giá expr (có thể qua `convert` nếu ép kiểu khai báo) và `store_cell` |
| Đọc tên biến | `load_cell` từ ô đã phân giải (không có biến SSA trùng tên - mọi tên `.ko` đều là ô) |
| `<now>(expr)>đích` | Phân giải đích thành `cell` (`ref_field`/`ref_index`/ô biến/tham số `$`), đánh giá expr, kiểm tra kiểu đích là trách nhiệm của semantic đã chạy trước, rồi `store_cell` |
| Chuỗi if/elif/else | Kim tự tháp cond_br: mỗi điều kiện một khối kiểm tra, thân mỗi nhánh một khối riêng, mọi đường ra hội tụ về khối tiếp nối; điều kiện của nhánh bị bỏ qua không sinh lệnh |
| `&&` / `%%` | Khối kiểm tra vế trái, cond_br sang khối đánh giá vế phải hoặc khối hằng kết quả; hai đường hội tụ bằng `phi` booling |
| Vòng for có cận | Khối vào chốt đầu/bước/cuối vào ô ẩn; khối header đối chiếu biến vòng lặp (ô) với cận; thân; khối cộng bước bằng `add`+`store_cell`; cạnh ngược về header |
| Vòng while | Khối header chứa `to_bool` của điều kiện rồi cond_br thân/thoát; thân; cạnh ngược về header |
| Gọi hàm thường | Đánh giá đối số tại điểm gọi; tham số thường thêm `clone` vào biến phụ của điểm nhận, tham số `$` truyền trực tiếp `cell` của đối số; rồi `call_user` |
| `<catch>` trong hàm | Mỗi catch sinh một landing block mở đầu bằng `landing`, nối vào `handlers[]` của hàm theo đúng thứ tự quét; lệnh `may_error` thất bại sẽ nhảy về landing block đã liên kết ở tầng codegen |

## Dominance

- `dominance.zig` tính cây thống trị bằng thuật toán lặp Cooper (thứ tự hậu duyệt ngược + giao điểm finger) cho mỗi hàm đủ lớn: cho ra `idom` từng khối, tập bị thống trị và **ranh giới thống trị (dominance frontier)** phục vụ đặt phi ở các pass sau này.
- Định nghĩa thống trị: khối A thống trị khối B khi mọi đường từ entry tới B đều qua A; entry block thống trị mọi khối khác; một khối thống trị chính nó. Cạnh ngược của vòng lặp tự nhiên là cạnh về khối thống trị điểm đầu của nó.
- Phân tích được tính lười theo phiên bản hàm: mỗi lần một pass sửa IR, phiên bản hàm tăng và các analysis (CFG, dominance) bị đánh dấu bẩn rồi tính lại khi pass kế tiếp cần.

## Kiểm tra hợp lệ (verification)

`verify.zig` chạy sau lowering và sau mỗi pass biến đổi (pass manager ép buộc), báo lỗi biên dịch kèm `span` của lệnh vi phạm. Các kiểm tra tối thiểu:

1. Cấu trúc: khối không rỗng có đúng một terminator ở cuối; entry block tồn tại và không có predecessor; mọi successor id đều trỏ tới khối tồn tại.
2. SSA: mỗi `ValueId` kết quả được định nghĩa đúng một lần; mọi dùng (kể cả dùng trong terminator) đều bị định nghĩa thống trị, trừ dùng của phi tính tại cuối khối tiền lệ.
3. Phi: chỉ ở đầu khối; số mục nhập bằng số predecessor; tập block của mục nhập khớp đúng tập predecessor; kiểu các giá trị nhập tương thích theo lưới kiểu (join khác `any` thì nhất quán).
4. Ô nhớ: toán hạng của `load_cell`/`store_cell`/`ref_*` phải là giá trị kiểu `cell`; `alloc_cell` không bị dùng sau khối sở hữu nó kết thúc theo phép kiểm tra scope tĩnh của semantic (đã chạy trước lowering).
5. Lời gọi: đúng số đối số theo chữ ký (`call_user`), tham số `$` nhận toán hạng `cell`, landing block trong `handlers[]` tồn tại và bắt đầu bằng `landing`.
6. Vòng lặp: khối header của vòng tự nhiên không có phi dùng giá trị chưa định nghĩa ngoài vòng (trừ mục nhập từ tiền lệ ngoài vòng).

## Pass manager

Giao diện pass: mỗi pass khai báo `name`, danh sách analysis cần (`cfg`, `dominance`), và trả về trạng thái đã/không đổi IR để pass manager vô hiệu analysis liên quan. Pipeline chuẩn:

| Mức | Chuỗi pass |
|-----|-----------|
| `-O0` | `verify` (sau lowering) -> lắp ráp cuối (không tối ưu) |
| `-O1` (mặc định) | `verify` -> `cfg`/`dominance` -> `loop_simplify` (tách cạnh tới hạn, dựng vòng tự nhiên) -> các pass tối ưu vòng lặp của `loop_engine/loop.zig` (unroll khi chứng minh được bảo toàn ngữ nghĩa) -> `verify` lần cuối -> bàn giao backend |

Cấp phát thanh ghi và phát mã máy **không** nằm trong pass manager của IR: chúng là giai đoạn backend tiêu thụ IR cuối cùng cùng các analysis đã tính (xem ABI.md và mục Backend trong file-organization.md). Mỗi pass biến đổi xong đều phải qua `verify` mới được giữ - pass manager tự rollback về bản sao IR trước pass nếu verify sau pass thất bại, và báo lỗi biên dịch thay vì âm thầm dùng IR hỏng.

## Ví dụ: dump IR của một vòng tích lũy

```text
fn sum_to(n: int) -> int
entry:
  %acc0 = const_int 0
  %i_cell = alloc_cell aux="i"
  store_cell %i_cell, %acc0
  br header
header:
  %acc = phi [%entry: %acc0, %body: %acc1]
  %iv = load_cell %i_cell
  %done = cmp_gt %iv, %n
  cond_br %done, exit, body
body:
  %acc1 = add %acc, %iv        ; may_error (tràn)
  %one = const_int 1
  %next = add %iv, %one        ; may_error (tràn)
  store_cell %i_cell, %next
  br header
exit:
  ret %acc
```

Ở ví dụ này biến vòng lặp `i` là ô thật (đọc/ghi qua `load_cell`/`store_cell`, thân có thể `<now>` lên nó), còn bộ tích lũy thuần là giá trị SSA với `phi` tại header - minh họa đúng mô hình lai: chỉ cái gì cần địa chỉ ổn định mới là ô, tạm thuần là SSA.

## File trong `src/ir/`

| File | Trách nhiệm |
|------|-------------|
| `ir.zig` | Kiểu lõi (module/hàm/khối/lệnh/phi/terminator), opcode, lưới kiểu, builder API, dạng dump text cho debug |
| `lowering.zig` | Hạ AST xuống IR theo bảng quy tắc ở mục Hạ xuống |
| `cfg.zig` | Tính predecessor/successor, tách cạnh tới hạn, nhận diện vòng tự nhiên |
| `dominance.zig` | Cây thống trị (idom), ranh giới thống trị, phiên bản analysis theo hàm |
| `verify.zig` | Kiểm tra hợp lệ toàn bộ ở mục trên, khóa cuối trước backend |
| `pass_manager.zig` | Đăng ký pass, khai báo analysis cần, chạy pipeline `-O0`/`-O1`, vô hiệu analysis và rollback khi verify sau pass thất bại |

Ghi chú hiện trạng (không phải chuẩn đích): thư mục `src/ir/` chưa tồn tại trong repo hiện tại - tầng thực thi hiện tại đi thẳng từ AST (đường cũ trong `src/vm.zig`/`src/executor.zig`, kèm backend bytecode cũ đã bị loại khỏi thiết kế đích). Toàn bộ file này là thiết kế mới cho cây dự án đích ở SPEC XVII.2; tên file ở đây khớp với cây đó sau khi được đồng bộ.

## Checklist kiểm thử IR

1. Cấu trúc: mọi hàm có entry block, mỗi khối đúng một terminator ở cuối, successor/predecessor khớp; cạnh tới hạn được tách trước khi phi cần chúng.
2. SSA/phi: mỗi giá trị một định nghĩa thống trị mọi điểm dùng; phi đúng số mục nhập theo predecessor và join kiểu đúng lưới; chuỗi `&&`/`%%` dài cho phi booling đúng ở khối hội tụ.
3. Ô nhớ: mọi tên biến `.ko` truy cập qua `load_cell`/`store_cell` trên `cell` hợp lệ; tham số `$` mang `cell`, tham số thường mang giá trị đã clone; `ref_field`/`ref_index` chỉ sinh `cell` cho đường ghi/địa chỉ.
4. Vòng lặp: header đối chiếu trước vòng đầu; cộng bước đọc biến sau thân; bước 0 bị chặn ở tầng semantic/runtime như LOOP.md; pass unroll không đổi thứ tự tác dụng phụ và lỗi đúng vòng của chúng.
5. Ngoại lệ: lệnh `may_error` đều có đường tới landing block; landing nào cũng vào được từ handler của chính hàm; verify sau mỗi pass biến đổi và rollback khi hỏng.
6. Phân tích: dominance của vòng lồng nhau và if/elif/else lồng nhau đúng theo định nghĩa đường đi; sửa IR làm bẩn analysis đúng phiên bản hàm đó, không tính lại thừa ở hàm khác.
