# Hợp đồng ABI runtime/native (ABI) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần XVI (mô hình thực thi) và XVII (kiến trúc đích), `IR.md` (lệnh IR gọi vào runtime) và `MEMORY-ko.md` (ô nhớ/chủ sở hữu). Đây là **thiết kế đích** cho ABI của bản chưa cài đặt xong: mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu ở cả ba phía - mã máy do compiler sinh, thư viện runtime được link kèm, và module native nạp lúc chạy.

## Nguyên tắc: runtime là thư viện dịch vụ, không phải trình thông dịch

Thiết kế đích không có VM và không có interpreter: câu lệnh `.ko` được hạ xuống IR rồi phát thẳng thành mã máy chạy trực tiếp trên CPU. Thư viện runtime (`src/runtime/`) được **link vào executable** và chỉ cung cấp các dịch vụ mà mã đã sinh tự nó không làm được một cách hợp lý: cấp phát/giải phóng nội dung heap, thao tác trên container, system tag cần IO/hệ thống (`<printf>`, `<input>`, `<encode>`, `<len>`, `<memory>`, `<enone>`), tra cứu thành viên/module, và thông tin lỗi cho landing pad. Runtime **không** thực thi lại câu lệnh `.ko`, không duyệt AST/IR khi chạy, và không nắm quyền điều khiển luồng - mọi quyết định rẽ nhánh/vòng lặp/catch đều nằm trong mã máy đã sinh. Module native nạp lúc chạy là thư viện Zig xuất khẩu cùng một ABI này, cũng không phải một trình thông dịch thứ hai.

Ba bên tham gia ABI:

| Bên | Là gì | Chạy ở đâu | Bộ nhớ của nó |
|-----|-------|------------|---------------|
| Mã đã sinh (generated code) | Máy lệnh native phát từ IR bởi backend | Trong tiến trình chương trình `.ko` | Chỉ giữ các ô giá trị cục bộ trên ngăn xếp của nó |
| Runtime library | Thư viện Zig `callconv(.c)` link tĩnh vào executable | Cùng tiến trình | Kho ô nhớ runtime (MEMORY-ko.md mục Ba miền bộ nhớ) |
| Native module | Thư viện dùng chung Zig nạp bằng loader, xuất khẩu hàm theo ABI này | Cùng tiến trình, nạp lúc chạy | Allocator nội bộ riêng của module (xem mục Module native) |

## Biểu diễn giá trị: `KoValue`

Mọi giá trị `.ko` giao nhau giữa mã đã sinh và runtime đều nằm trong một cấu trúc C cố định:

```c
typedef struct {
    uint32_t tag;        // KoTag bên dưới
    uint32_t _pad;
    union {
        int64_t i64;     // int, booling (0/1), byte (0..255)
        double  f64;     // freal
        void*   ptr;     // string/bytes/list/dict/instance/function/error
    } as;
    uint64_t len;        // string/bytes: số byte; list: số phần tử; dict: số mục; còn lại: 0
} KoValue;               // 24 byte, align 8 trên mọi target được hỗ trợ
```

Kích thước và căn lề 24/8 là cố định theo ABI cho các target hiện tại (x86_64 dùng chung System V/Windows và AArch64 đều cho cùng bố cục này đối với cấu trúc trên) - backend phát mã dựa vào hằng số này thay vì suy ra từ ABI của target.

| Tag | Giá trị | `as.ptr` trỏ tới | `len` |
|-----|---------|------------------|-------|
| `KO_NULL` | 0 | — | 0 |
| `KO_NONE` | 1 | — | 0 |
| `KO_INT` | 2 | — (`as.i64`) | 0 |
| `KO_FREAL` | 3 | — (`as.f64`) | 0 |
| `KO_BOOLING` | 4 | — (`as.i64` là 0/1) | 0 |
| `KO_BYTE` | 5 | — (`as.i64` trong 0..255) | 0 |
| `KO_STRING` | 6 | Buffer byte UTF-8 do runtime sở hữu | Số byte |
| `KO_BYTES` | 7 | Buffer byte do runtime sở hữu | Số byte |
| `KO_LIST` | 8 | Mảng các định danh ô của phần tử (slot id) | Số phần tử |
| `KO_DICT` | 9 | Bảng băm khóa -> slot id của giá trị (runtime nội bộ) | Số mục |
| `KO_INSTANCE` | 10 | Header đối tượng: `{class_id, module_binding, deinit_fn, fields}` do runtime sở hữu | 0 |
| `KO_FUNCTION` | 11 | Mô tả hàm/phương thức đã buộc instance (khi có) | 0 |
| `KO_ERROR` | 12 | Header lỗi: `{type, code, line}` dạng chuỗi runtime sở hữu | 0 |

Các kiểu vô hướng nằm ngay trong cấu trúc; mọi kiểu sở hữu đều là con trỏ tới khối do runtime (hoặc module, với instance của module) sở hữu - mã đã sinh **không bao giờ** suy diễn nội dung khối này trực tiếp, mọi thao tác đi qua hàm runtime ở bảng dưới theo đúng quy tắc sở hữu ở mục Quyền sở hữu.

## Calling convention (KO-ABI v1)

**Quyết định thiết kế:** mọi lời gọi runtime/module đều theo một khuôn duy nhất, độc lập với việc cấu trúc `KoValue` 24 byte sẽ được phân loại thanh ghi ra sao trên từng target:

- Hàm runtime/module có dạng: `KoStatus <fn>(KoValue* out, const KoValue* args, ...)` - `out` là ô kết quả **do caller cấp phát trên ngăn xếp của nó** (mô hình sret chuẩn hóa cho mọi target); `args` là mảng các `KoValue` do caller dựng.
- Giá trị `KoValue` truyền bằng **con trỏ** trong mọi trường hợp (kể cả vô hướng) - tránh khác biệt phân loại thanh ghi của cấu trúc 24 byte giữa System V, Windows x64 và AArch64. Các helper nội bộ thuần vô hướng trong runtime (cấp phát khối thô, độ dài) dùng đối số nguyên trực tiếp theo ABI C của target.
- Bản thân lời gọi dùng **ABI C của target đích** cho các thanh ghi/đối số con trỏ: bảng dưới đây là phần backend phải tuân thủ khi phát lệnh gọi; runtime và module được biên dịch bằng Zig với `callconv(.c)` nên khớp mặc định.

| Target | Đối số con trỏ nguyên đầu tiên | Căn lề ngăn xếp tại điểm gọi | Lưu ý riêng |
|--------|--------------------------------|-------------------------------|-------------|
| x86_64 System V | `rdi, rsi, rdx, rcx, r8, r9` | 16 byte | `rax` = số thanh ghi vector (luôn 0 với lời gọi KO-ABI) |
| x86_64 Windows | `rcx, rdx, r8, r9` + shadow space 32 byte dành sẵn trong frame | 16 byte | Shadow space do `stacklayout.zig` dành ở mọi frame có lời gọi |
| AArch64 (AAPCS64) | `x0..x7` | 16 byte | Cặp thanh ghi trả về không dùng vì kết quả đi qua `out` |

- Giá trị trả về có hai kênh tách bạch: **trạng thái** nằm trong thanh ghi trả về nguyên của ABI C (`KoStatus`, mục Xử lý lỗi), còn **dữ liệu** nằm trong ô `out` - không có giá trị nào trả qua thanh ghi cặp/mở rộng ngoài quy định trên.
- Thanh ghi bị hủy/bảo toàn tuân thủ ABI C của target: backend cấp phát thanh ghi (`regalloc.zig`) không được giữ giá trị sống qua lời gọi trong thanh ghi caller-saved của target đó.
- Tham số `$` (tham chiếu) được truyền đúng khuôn này nhưng giá trị trong mảng đối số là **con trỏ ô của đối số gốc** thay vì bản sao - thành phần `tag` của ô có thể khác với tham số thường ở chỗ truyền bằng `KoValue*` tới chính ô đó thay vì tới ô tạm đã clone.

## Bảng hàm runtime mà mã đã sinh gọi

Mã đã sinh chỉ gọi đúng các hàm sau (tên theo tiền tố `ko_rt_`); mọi thao tác ngoài bảng phải diễn ra trong mã đã sinh tự phát lệnh máy tương đương khi backend chứng minh được:

| Hàm | Chữ ký rút gọn | Vai trò |
|-----|----------------|---------|
| `ko_rt_clone` | `(out, src)` | Clone sâu một giá trị vào `out` (điểm tạo biến phụ) |
| `ko_rt_free_content` | `(value*)` | Giải phóng nội dung một ô và đặt ô thành `KO_NULL` |
| `ko_rt_alloc_string` / `ko_rt_alloc_bytes` | `(out, srcText hoặc size)` | Tạo chuỗi/vùng đệm sở hữu mới |
| `ko_rt_make_list` / `ko_rt_make_dict` | `(out, elems, count)` | Dựng container, clone từng phần tử vào ô mới |
| `ko_rt_index_load` | `(out, container, index)` | Đọc phần tử theo chỉ số/khóa (clone ra). Trên `KO_ERROR`, khóa chuỗi `"type"`/`"code"` trả chuỗi tương ứng và `"line"` trả `KO_INT` (cách ba phép đọc `error<"type">`... của binding lỗi trong `CATCH.md` biên dịch xuống); khóa chuỗi khác trả `KO_KEY_ERROR`, chỉ số không phải chuỗi trả `KO_TYPE_ERROR` |
| `ko_rt_ref_index` | `(container, index, &status) -> KoValue*` | Trả con trỏ tới ô phần tử/mục thật cho đường ghi |
| `ko_rt_ref_field` | `(instance, name, &status) -> KoValue*` | Đường `$instance~field`: con trỏ tới ô trường thật trong instance |
| `ko_rt_len` | `(out, value)` | Độ dài theo `<len>` |
| `ko_rt_encode` | `(out, string, encoding_id)` | `<encode>` tạo `KO_BYTES` |
| `ko_rt_write_text` / `ko_rt_write_formatted` | `(text)` / `(value, spec_id)` | Ghi ra stdout qua bộ đệm xuất (PRINT.md) |
| `ko_rt_input_read` | `(out, prompt_hoặc_null, kind đích)` | Đọc một dòng và phân tích theo kiểu đích (INPUT.md) |
| `ko_rt_type_name` | `(out, value)` | `type()` và `<type>` |
| `ko_rt_error_info` | `(out)` | Đóng gói lỗi của lần gọi vừa thất bại thành `KO_ERROR` cho landing pad |
| `ko_rt_module_call` | `(out, binding, export_name, args, argc)` | Chỉ dùng ở điểm tải/ tra cứu; lời gọi sau đó gọi thẳng con trỏ xuất khẩu |

Các lệnh IR thuần vô hướng (`add`, `cmp_*`, `to_bool` khi kiểu đã biết tĩnh) được backend phát thành lệnh máy tương đương kèm kiểm tra tràn/kiểu thay vì gọi runtime - runtime chỉ vào cuộc khi giá trị động buộc phải kiểm tra kiểu lúc chạy, khi đó backend phát lời gọi tới helper số học tương ứng trong bảng này (theo cùng khuôn `out`/`args`) và nhận `KoStatus` về.

## Xử lý lỗi

- Mọi hàm runtime/module trả `KoStatus` (typedef `int32_t`): `0` là thành công; các mã còn lại mang đúng tên lỗi `.ko` để landing pad khớp `<catch>` mà không cần ánh xạ lại:

```c
enum { KO_OK=0, KO_TYPE_ERROR=1, KO_INDEX_ERROR=2, KO_KEY_ERROR=3, KO_NAME_ERROR=4,
       KO_MEMBER_ERROR=5, KO_CALL_ERROR=6, KO_ARGUMENT_ERROR=7, KO_OVERFLOW_ERROR=8,
       KO_DIVIDE_BY_ZERO=9, KO_END_OF_INPUT=10, KO_PARSE_ERROR=11, KO_MEMORY_ERROR=12,
       KO_LOOP_ERROR=13, KO_RANGE_ERROR=14, KO_IO_ERROR=15, KO_OUT_OF_MEMORY=16,
       KO_IMPORT_ERROR=17, KO_RUNTIME_ERROR=18, KO_STACK_OVERFLOW=19 };
```

- Khi trạng thái khác `KO_OK`: `out` (nếu có) được đặt thành `KO_NULL`, quyền sở hữu không chuyển, và thông tin chi tiết (type/code/dòng) chỉ lấy được qua một lần gọi `ko_rt_error_info` duy nhất ngay sau đó - runtime giữ thông tin lỗi cuối trong trạng thái nội bộ của kho nhớ, không dùng biến toàn cục lộ ra ABI.
- Mã đã sinh kiểm tra trạng thái **ngay sau mỗi lời gọi** có `may_error` và nhảy thẳng tới landing block liên kết trong IR; runtime không bao giờ tự nhảy, không in chẩn đoán, không dùng biến ngoại lệ của ngôn ngữ chủ nhà và không để lỗi vỡ qua biên module.
- Binding `error` trong thân `<catch>` giữ đúng giá trị `KO_ERROR` mà `ko_rt_error_info` dựng cho landing pad đã khớp; runtime **không** dựng thêm `KO_DICT` xem cho nó - mọi truy cập trường của binding đi qua `ko_rt_index_load` trên `KO_ERROR` như mô tả ở hàng của hàm này trong bảng trên (xem `CATCH.md` mục Biến lỗi nội tại).
- **Lỗi mức tiến trình (quyết định thiết kế):** `KO_STACK_OVERFLOW` (19) không bao giờ được trả về cho landing pad - nó là trạng thái nội bộ của đường hỏng tiến trình: runtime đặt guard trên ngăn xếp của luồng chính, và khi đệ quy chạm guard (hoặc bộ nhớ lõi runtime như kho ô không cấp thêm được nữa - trường hợp này báo ở tầng chẩn đoán bằng `OutOfMemory`) thì không landing pad/handler nào còn chạy được nữa, nên runtime ghi thẳng khối chẩn đoán (`StackOverflow [E1021]` / `OutOfMemory [E1014]`, nhóm mã ở `STDERR.md`) bằng một lần ghi trực tiếp ra fd 2 không qua cấp phát, rồi kết thúc tiến trình với mã thoát 5 (bảng mã thoát ở `CLI.md`) - không `abort()` bằng tín hiệu, không chạy `deinit`/dọn dẹp của người dùng. Phân biệt: một lần cấp phát **giá trị** thất bại sạch (allocator trả null cho đúng lần cấp phát đó) vẫn là `KO_OUT_OF_MEMORY` bắt được bình thường bằng landing pad, và chỉ thành mã 5 khi không ai bắt (thoát 3).

## Quyền sở hữu tài nguyên

| Tình huống | Bên giữ quyền sở hữu | Bên còn lại |
|------------|----------------------|-------------|
| Ô `out` khi hàm trả `KO_OK` | Caller sở hữu cả ô lẫn mọi khối nó trỏ tới | Callee không giữ tham chiếu nào tới kết quả |
| Đối số `KoValue*` | Caller - giá trị mượn trong lúc gọi | Callee chỉ đọc; cần giữ lâu thì clone (vào ô của nó) |
| `store_cell` đích (qua `<now>`) | Ô đích nhận bản clone của giá trị mới | Giá trị tạm của caller được giải phóng sau khi cài đặt xong |
| `ko_rt_free_content(ô)` | Ủy thác giải phóng cho runtime, ô thành `KO_NULL` | Con trỏ nội dung cũ hết hiệu lực ngay tại lời gọi này |
| Con trỏ ô từ `ko_rt_ref_field`/`ko_rt_ref_index` | Ô gốc giữ quyền sở hữu trường/phần tử | Mã đã sinh chỉ mượn con trỏ trong phạm vi câu lệnh đang phát đường dẫn đó |
| Kết quả từ module native | Caller (runtime phía chương trình) khi module đã cấp phát bằng allocator của runtime qua bảng API | Module không giữ quyền sở hữu và không tự giải phóng sau khi trả |
| Nội bộ của module | Module cho toàn bộ trạng thái nội bộ của nó | Không có con trỏ nội bộ nào lọt qua ABI ngoài header instance đã khai báo |

## Module native

- Một module native là thư viện dùng chung Zig xuất khẩu hai điểm vào: `ko_module_info()` trả bảng thông tin (tên, phiên bản ABI, bảng xuất khẩu gồm tên và con trỏ hàm) và `ko_module_init(const KoRuntimeApi*)` nhận bảng hàm runtime. Loader kiểm tra `KO_ABI_VERSION` khớp trước khi chấp nhận - lệch phiên bản là `ImportError` lúc nạp, không gọi một hàm nào của module.
- `KoRuntimeApi` là bảng con trỏ hàm phiên bản hóa mà runtime truyền cho module lúc init: các hàm cấp phát giá trị ra bên ngoài (`alloc_string`, `alloc_bytes`, `clone`, `free_content`, `make_list`, `make_dict`...) cùng hằng số phiên bản. **Giá trị nào module trả ra ngoài ABI đều phải được cấp phát qua các hàm này** - đó là ranh giới sở hữu: từ lúc trả về, runtime phía chương trình sở hữu và giải phóng bằng `ko_rt_free_content`.
- Ngược lại, trạng thái nội bộ của module (cache, bộ đệm riêng, cấu trúc điều khiển của nó) dùng allocator riêng module tự tạo lập lúc init - allocator đó không bao giờ cấp phát một khối được giao qua ABI. Phân biệt này chính là ba miền bộ nhớ ở MEMORY-ko.md: bộ nhớ compiler, bộ nhớ chương trình đang chạy và bộ nhớ nội bộ module là ba miền tách biệt, chỉ giao nhau qua các khối đã chuyển quyền sở hữu như trên.
- Module không được tự giải phóng bộ nhớ khi tiến trình còn sống ngoài các hàm của nó; unload động không có trong ABI v1 (**quyết định thiết kế**) - module đã nạp sống tới cuối tiến trình, lúc đó runtime gọi các `deinit` đã khai báo (nếu có) theo thứ tự ngược với lúc nạp.
- Instance do module tạo ra dùng header `KO_INSTANCE` với `module_binding` trỏ tới module sở hữu và `deinit_fn` để runtime giải phóng đúng miền khi instance bị hủy/ghi đè (xem Quyền sở hữu).

## Phân chia trách nhiệm trong backend

Hợp đồng trên được phát ra bởi các phần tách riêng trong `src/backend/` (chi tiết file ở `file-organization.md`):

| Module | Trách nhiệm theo ABI này |
|--------|--------------------------|
| `codegen.zig` | Bộ điều phối: duyệt IR cuối cùng, quyết định lệnh nào phát máy trực tiếp, lệnh nào thành lời gọi runtime/module theo khuôn `out`/`args` |
| `abi.zig` | Mô tả đích theo ABI C của target (thanh ghi đối số, căn lề, shadow space), dựng khung lời gọi KO-ABI v1 và kiểm tra trạng thái sau lời gọi |
| `regalloc.zig` | Cấp phát thanh ghi/stack cho giá trị SSA, tôn trọng thanh ghi caller-saved quanh các lời gọi KO-ABI |
| `stacklayout.zig` | Bố trí khung ngăn xếp: mảng ô `KoValue` cục bộ/biến phụ, vùng args cho lời gọi, shadow space (Windows), căn lề 16 byte tại điểm gọi |
| `emit_x86_64.zig` / `emit_aarch64.zig` | Phát lệnh máy đặc thù target từ cùng một mô hình lời gọi của `abi.zig` |

## Checklist kiểm thử ABI

1. Bố cục: `KoValue` đúng 24 byte/align 8 và từng tag ánh xạ đúng phép toán của TYPE.md trên cả hai target đem kiểm thử; hằng số này không suy ra từ ABI của target.
2. Lời gọi: độ dài đối số, con trỏ `out`, căn lề ngăn xếp tại điểm gọi và shadow space (Windows) đều đúng trên từng target; giá trị sống qua lời gọi không nằm trong thanh ghi bị hủy của target.
3. Trạng thái/lỗi: mọi hàm trả trạng thái khác 0 đều để `out` thành `KO_NULL`, một lần `ko_rt_error_info` duy nhất sau đó cho đúng type/code/dòng, và mã đã sinh nhảy đúng landing block của handler khớp đầu tiên.
4. Sở hữu: không rò rỉ (đếm cấp phát/giải phóng cân bằng) sau chương trình dùng container lồng, clone qua nhiều biên scope, `dete`, ghi đè và module trả giá trị; tham số thường clone tách bạch với tham số `$` truyền thẳng con trỏ ô.
5. Module: lệch `KO_ABI_VERSION` bị từ chối lúc nạp; giá trị module trả ra giải phóng được hoàn toàn bằng runtime; giải phóng sau khi module đã unload-không-tồn-tại là không thể xảy ra vì v1 không unload động.

## Ma trận parity backend (M2)

| Nhóm tính năng | Transpile (mặc định) | KO-ABI x86_64 (`koabi`) | KO-ABI aarch64 (`koabi-aarch64`) |
|---|---|---|---|
| scalar: int/freal/booling/byte, số học, so sánh, logic | ✅ | ✅ | ✅ (subset) |
| string/bytes + `<printf>` nội suy | ✅ | ✅ | ✅ (subset) |
| bytes `==`/`!=` so sánh + nối `+` + `<len>` | ✅ | ✅ | ✅ (subset) |
| bytes số học `-`/`*`/`/`/`%`, so sánh thứ tự | ✅ | — (`E2007`) | — (`E2007`) |
| list / dict / lát cắt | ✅ | ✅ | — (ngoài subset) |
| hàm / lớp / phương thức | ✅ | ✅ | — (ngoài subset) |
| `<input>` | ✅ | ✅ | — (ngoài subset) |
| `<catch>` / xử lý lỗi | ✅ | — (`E2007`) | — (`E2007`) |
| generics `@girc(T)` (chỉ conflict detection) | ✅ | — (`E2007`) | — (`E2007`) |
| `ko build` standalone | ✅ | ✅ | — (subset chỉ) |

✅ = parity được xác minh bởi `testing/test_harness.zig` (đúng stdout + stderr + exit code).
— = ngoài subset của backend KO-ABI; phát lỗi biên dịch rõ ràng (`BuildFailed [E2007]`) kèm tên cấu trúc và dòng nguồn, **không bao giờ sinh mã sai âm thầm**. Smoke aarch64 chạy trên phần cứng ARM thật trong CI.
