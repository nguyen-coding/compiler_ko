# Xử lý lỗi (`<catch>`) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần IX (Cơ chế xử lý lỗi và ngoại lệ). Đây là **thiết kế đích** cho cơ chế bắt lỗi của `.ko`: mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC Phần IX còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**); phần nào `src/` hiện tại chưa làm đủ được ghi rõ ở mục Hàm trong src. File liên quan: lời gọi hàm và `<return>` trong handler xem `FUNC.md`; tính nguyên tử của câu lệnh lỗi xem `NOW.md` và `PRINT.md`; phạm vi của thân catch xem `MEMORY-ko.md`; bảng lỗi tổng thể theo từng kiểu xem `TYPE.md`.

## Tổng quan

Lỗi runtime trong `.ko` là một **giá trị có tên** (ví dụ `TypeError`, `IndexError`, `DivideByZeroError`) phát sinh tại câu lệnh đang chạy và lan truyền ra ngoài theo scope cho tới khi gặp `<catch>` khớp tên, giống mô hình landing pad của mã native đích. `<catch>` không phải khối `try` bao quanh: nó là một câu lệnh khai báo handler đứng trong thân hàm/main hoặc ở SECTION D toàn cục, và chỉ được quét khi đã có lỗi. Câu lệnh phát lỗi bị hủy tại điểm phát sinh (không chạy tiếp phần còn lại của câu lệnh đó) nhưng không có rollback các câu lệnh đã hoàn thành trước đó.

## Cú pháp

- Dạng chuẩn: `<catch>(`<TênLỗi>`) [ <các câu lệnh xử lý> ]` - tên lỗi đặt trong dấu backtick sau `<catch>(...)`, thân là khối lệnh `[ ]` như thân hàm/main.
- Bốn vị trí đặt hợp lệ: trong thân hàm (kể cả sau `<return>` - vẫn được thu vào danh sách catch của hàm lúc đăng ký), **trong thân phương thức của lớp** (một phương thức là một hàm theo `FUNC.md`/`CLASS.md`: catch trong thân phương thức được thu vào danh sách catch của lần gọi phương thức lúc đăng ký và quét đầu tiên khi lỗi thoát khỏi thân phương thức, đúng như catch trong thân hàm), trong khối main (catch nội bộ), và ở SECTION D toàn cục sau các SECTION A-C (catch toàn cục bảo vệ mọi khối đứng trước nó). Đây là một câu lệnh, không phải biểu thức, và không có giá trị trả về.
- Một khối được đặt nhiều `<catch>` cho các loại lỗi khác nhau; mỗi catch chỉ xử lý đúng một tên lỗi.
- **Quyết định thiết kế:** tên lỗi trong `<catch>(`...`)` không cần phải là tên đã biết trước - một catch mang tên chưa từng được phát sinh sẽ không bao giờ khớp và không phải lỗi biên dịch ở v1 (giữ chỗ cho lỗi của module native sau này). Cú pháp catch sai định dạng (thiếu tên, thiếu ngoặc, thiếu thân `[ ]`) là lỗi cú pháp lúc biên dịch, xem bảng lỗi.

### Ví dụ

```ko
safe_divide(int~a, int~b) [
    int(a / b)~r
    <return>(r)

    <catch>(`DivideByZeroError`) [
        <printf>^("chia cho 0\n")
        <return>(0)
    ]
]
int(~safe_divide(10, 0))~v              | v = 0 (handler chạy, không thoát chương trình)
```

## Logic thực thi

1. **Phát sinh lỗi:** một phép toán/câu lệnh runtime thất bại (chia cho 0, chỉ số ngoài phạm vi, khóa vắng, ghi sai kiểu...) thì câu lệnh đó dừng ngay tại điểm lỗi với một tên lỗi `.ko` xác định; các câu lệnh trước trong cùng khối vẫn giữ hiệu lực đã áp dụng. Tên lỗi là tên `.ko` (ví dụ `DivideByZeroError`), không phải tên lỗi nội bộ của Zig - tầng runtime ánh xạ hai chiều ở bước bắt (xem Hàm trong src).
2. **Quét catch của hàm hiện tại trước:** nếu lỗi thoát ra khỏi thân hàm/phương thức, danh sách `<catch>` của chính hàm/phương thức đó được quét theo **thứ tự viết từ trên xuống dưới**; catch đầu tiên có tên khớp lỗi được chọn, các catch sau không xét nữa. Không khớp catch nào trong hàm thì lỗi lan ra điểm gọi.
3. **Lan truyền ra scope bao quanh:** lỗi tiếp tục tới block main chứa điểm gọi, rồi tới các catch toàn cục SECTION D - cũng theo thứ tự viết, khớp đầu tiên thắng (SPEC IX.2.A/B/C). Việc quét chỉ đi ra ngoài, không bao giờ quay lại các khối đã rời scope.
4. **Chạy handler:** cờ lỗi được xóa, biến nội tại `error` được gắn vào scope của thân catch (mục dưới), thân catch chạy như một khối lệnh thường. Lỗi mới phát sinh trong thân catch không được chính danh sách catch đó bắt lại - nó lan ra scope bao quanh tiếp theo (**quyết định thiết kế**, chống vòng lặp handler tự bắt chính mình).
5. **Tiếp tục sau handler:** trong main, thực thi tiếp tục tại câu lệnh ngay sau `<catch>` đã khớp (các câu lệnh ở giữa điểm phát lỗi và catch bị bỏ qua, không chạy lại). Trong hàm, handler kết thúc lần gọi: giá trị trả về là `<return>` đặt trong thân catch nếu có, ngược lại là `null` của lần gọi.
6. **Không ai bắt:** lỗi lan tới cuối chương trình thì chương trình dừng với lỗi runtime chưa bắt và mã thoát 3 ở tầng CLI (xem `CLI.md`); dòng chẩn đoán in theo mẫu `<TênLỗi>: <chi tiết>`.

- **Danh mục tên lỗi bắt được bằng `<catch>` ở thiết kế đích:** `TypeError`, `NameError`, `IndexError`, `KeyError`, `MemberError`, `CallError`, `ArgumentError`, `DivideByZeroError`, `OverflowError`, `RangeError`, `MemoryError`, `LoopError`, `InputError` (hết đầu vào khi đọc bằng `<input>`), `OutOfMemory`, `ImportError` (nạp module native thất bại), `IOError` (thao tác IO hệ thống lúc chạy thất bại, ví dụ runtime/module mở/đọc/ghi file hỏng - phân biệt với `InputError` chỉ là hết đầu vào stdin), `ParseError` (thao tác runtime/module trả `KO_PARSE_ERROR` khi phân tích một đầu vào lúc chạy; lỗi cú pháp của chính mã nguồn `.ko` vẫn là `SyntaxError` lúc biên dịch ở `STDERR.md`, không phát sinh tên này), và `RuntimeError` là tên dự phòng khi tầng dưới không ánh xạ được lỗi cụ thể hơn. Đủ 18 tên bắt được, khớp một-một với enum `KoStatus` ở `ABI.md` (`KO_TYPE_ERROR`=1, `KO_INDEX_ERROR`=2, `KO_KEY_ERROR`=3, `KO_NAME_ERROR`=4, `KO_MEMBER_ERROR`=5, `KO_CALL_ERROR`=6, `KO_ARGUMENT_ERROR`=7, `KO_OVERFLOW_ERROR`=8, `KO_DIVIDE_BY_ZERO`=9, `KO_END_OF_INPUT`=10 mang tên `.ko` là `InputError`, `KO_PARSE_ERROR`=11, `KO_MEMORY_ERROR`=12, `KO_LOOP_ERROR`=13, `KO_RANGE_ERROR`=14, `KO_IO_ERROR`=15, `KO_OUT_OF_MEMORY`=16, `KO_IMPORT_ERROR`=17, `KO_RUNTIME_ERROR`=18), cộng thêm `KO_STACK_OVERFLOW`=19 là tên mức tiến trình **không bắt được** (mục dưới), để landing pad khớp theo tên mà không cần ánh xạ lại. `RangeError`/`MemoryError`/`LoopError` là tên do các file detail định nghĩa (xem `TYPE.md`, `MEMORY-ko.md`, `LOOP.md`).
- **Quyết định thiết kế:** khớp theo **tên chính xác**, không có phân cấp cha-con và không có catch-all: `TypeError` không khớp `<catch>(`SystemException`)` hay ngược lại; muốn bắt mọi lỗi thì phải liệt kê từng catch riêng. Tên lỗi không bắt được bằng `<catch>` ở v1: lỗi cú pháp lúc biên dịch (lex/parse trước khi chạy), tràn ngăn xếp do đệ quy vô hạn và hết bộ nhớ trong lõi runtime (lỗi mức tiến trình: runtime ghi thẳng khối chẩn đoán `StackOverflow`/`OutOfMemory` ra stderr rồi tiến trình thoát mã 5 - xem `ABI.md` mục Xử lý lỗi và bảng mã thoát ở `CLI.md`), và `NullUnassigned` phát ở cuối chương trình cho biến `null` chưa bao giờ được gán (xem `TYPE.md` mục `null`/`none`).
- **Quyết định thiết kế:** người dùng không có cú pháp `throw`/tạo lỗi tùy ý và không có khối `try` bao quanh ở v1 - lỗi chỉ phát sinh từ các phép toán runtime đã định nghĩa; khôi phục lỗi bằng handler đặt giá trị mặc định, `<return>` dự phòng hoặc ghi log rồi tiếp tục.
- **REPL (quyết định thiết kế):** mỗi khối REPL là một đơn vị biên dịch riêng dù dùng chung môi trường khai báo của cả phiên (xem `CLI.md` mục REPL) - catch nội bộ và catch SECTION D của khối 1 chỉ quét trong lúc khối 1 chạy và không bảo vệ khối 2 trở đi; chỉ catch nằm **trong thân hàm/phương thức** sống tiếp vì nó là một phần của định nghĩa hàm được giữ trong môi trường dùng chung.

## Biến lỗi nội tại `error`

- Trong thân catch, tên `error` được gắn sẵn một đối tượng lỗi của lần phát sinh vừa rồi, đọc các trường kiểu dict: `error<"type">` là tên lỗi `.ko` (chuỗi), `error<"code">` là mã/chi tiết của lỗi (chuỗi), `error<"line">` là số dòng nguồn tại điểm phát lỗi (`int`) - SPEC IX.3.
- In trực tiếp đối tượng lỗi cho dạng `<Error <type>: <code>>` (xem `PRINT.md`).
- **Biểu diễn ở tầng ABI (quyết định thiết kế):** binding `error` giữ đúng một giá trị `KO_ERROR` (header `{type, code, line}` do runtime sở hữu, `ABI.md`); ba phép đọc `error<"type">`/`error<"code">`/`error<"line">` được biên dịch thành `ko_rt_index_load` với khóa chuỗi tương ứng ngay trên giá trị `KO_ERROR` đó (clone ra `KO_STRING` với `type`/`code`, `KO_INT` với `line`) - runtime **không** dựng thêm một `KO_DICT` xem cho binding. Khóa chuỗi khác là `KeyError`, chỉ số không phải chuỗi là `TypeError`, đúng như truy cập dict thường; landing pad dựng giá trị này bằng một lần gọi `ko_rt_error_info` ngay sau khi handler đã khớp (`ABI.md` mục Xử lý lỗi).
- **Quyết định thiết kế:** `error` là binding thường trong scope của thân catch (đọc, clone, truyền đi được; `<now>`/`dete` lên nó chỉ tác động lên binding đó, không đổi trạng thái dispatch). Ngoài thân catch, `error` chỉ là tên chưa khai báo như mọi tên khác nên đọc nó phát `NameError`; binding này chết cùng scope khi thân catch kết thúc, kể cả khi handler `<return>` ra khỏi hàm.

## Sở hữu và phạm vi của thân catch

- Thân catch là một khối có scope riêng như thân hàm/main: mọi biến khai báo trong đó được giải phóng khi thân kết thúc (xem `MEMORY-ko.md` mục Rời scope), và handler nhìn thấy các biến của scope bao quanh qua chuỗi scope như thân hàm thường.
- Handler không sở hữu lại các ô đã bị câu lệnh lỗi đụng tới: câu lệnh lỗi hủy tại điểm phát sinh theo nguyên tắc nguyên tử từng câu lệnh (đích `<now>` giữ nguyên khi ghi sai kiểu - `NOW.md`; cả câu `<printf>` không in dở - `PRINT.md`), các ô tạm sinh ra trong câu lệnh lỗi được giải phóng đúng một lần khi lỗi lan đi.
- Ghi qua `<now>` từ trong thân catch lên biến ở scope bao quanh vẫn ghi thẳng vào ô gốc như thường lệ - catch không tạo biến phụ cho đích; tham số `$...` đang buộc tới ô gốc ở điểm gọi vẫn giữ buộc trong suốt handler của lần gọi đó.

## Hàm trong src chịu trách nhiệm

- `src/lexer.zig`: từ khóa `catch` (`catch_kw`, dòng 61 và bảng từ khóa 122). `src/parser.zig`: `parseCatchStmt` (710, đọc `(` tên lỗi `)` rồi khối thân), `parseErrorType` (tên lỗi trong backtick), `makeCatchStmt` (1324); lúc phân tích thân hàm, các `<catch>` được thu riêng vào `catch_stmts` của hàm (533-553) kể cả catch nằm sau `<return>` -> đích: `src/frontend/parser.zig`, `src/frontend/ast.zig`.
- `src/ast.zig`: `CatchStmt` (201, gồm `error_type` và `body`), `Function.catch_stmts` (95). `src/value.zig`: biến thể `.error_obj` (18) và kiểu `ErrorObj` (các trường `type`/`code`/`line`), in dạng `<Error {type}: {code}>` (109), clone sâu khi sao chép (407) -> đích: `src/core/value.zig`.
- `src/vm.zig`: `dispatchCatchBlocks` (251, quét các catch toàn cục/main đứng sau điểm lỗi theo thứ tự), nhánh `.catch_stmt` của `executeStatement` (622, so khớp tên rồi xóa cờ lỗi và chạy thân), `raiseError` (804, đặt `has_error`/`error_type` và in dòng `<TênLỗi>: <chi tiết>`). `src/vm_value_ops.zig`: quét catch của hàm trong `callUserFunction` (543, vòng quét khoảng 591) và `callUserFunctionValues` (617, khoảng 665) theo thứ tự viết, khớp đầu tiên thắng (khung phương thức chạy qua `callUserFunctionValues` với vòng quét tương tự nên catch trong thân phương thức được quét như catch trong thân hàm); `zigErrorToKoType` (1246) ánh xạ lỗi Zig sang tên `.ko` (`DivideByZero`→`DivideByZeroError`, `OverflowError`→`OverflowError`, `TypeError`→`TypeError`, `UndefinedVariable`→`NameError`, `EndOfInput`→`InputError`, còn lại→`RuntimeError`) -> đích: `src/backend/codegen.zig` (bảng handler/landing block), `src/runtime/dispatch.zig` (helper catch native).
- **Ghi chú đồng bộ đã biết:** bản `src/` hiện tại còn máy thông dịch/VM nên việc quét catch đi qua các hàm trên thay vì bảng handler mã native; bảng ánh xạ tên ở `zigErrorToKoType` mới phủ 5 tên (tên còn lại rơi về `RuntimeError` dự phòng) và các nhánh catch hiện tại chưa gắn biến `error` vào scope của thân catch - cả hai là việc phải bổ sung khi cài đặt đích theo file này, không phải khác biệt về ngữ nghĩa đích.

## Lỗi có thể xảy ra

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| Lỗi mang tên được bắt | Phép toán runtime phát lỗi có catch khớp theo scope (ví dụ `int(a / 0)` với `<catch>(`DivideByZeroError`)` quanh nó) | Runtime, được handler xử lý |
| `RuntimeError` chưa bắt | Lỗi runtime không catch nào khớp; chương trình dừng, mã thoát 3 ở tầng CLI | Runtime, không bắt được ở tầng này nữa |
| Lỗi lan truyền từ handler | Bản thân thân catch phát lỗi mới khi đang khôi phục | Runtime, lan ra scope bao quanh tiếp theo |
| `NameError` | Đọc `error` ngoài thân catch, hoặc đọc trường không có trên đối tượng lỗi qua đường không hợp lệ | Runtime |
| Lỗi cú pháp (`SyntaxError` ở tầng biên dịch) | `<catch>` thiếu tên lỗi/thiếu thân `[ ]`/thiếu dấu ngoặc | Biên dịch, không bắt được bằng `<catch>` |
| `StackOverflow` / `OutOfMemory` mức tiến trình | Đệ quy vô hạn/quá sâu chạm guard ngăn xếp của runtime; hết bộ nhớ trong lõi runtime khiến không landing pad nào còn chạy được | Mức tiến trình: runtime ghi khối chẩn đoán (`E1021`/`E1014`) ra stderr rồi tiến trình thoát mã 5, không bắt được bằng `<catch>` |

## Ví dụ tổng hợp

```ko
[
    safe_divide(int~a, int~b) [
        int(a / b)~r
        <return>(r)
        <catch>(`DivideByZeroError`) [
            <printf>^("safe: {error<"type">} tại dòng {error<"line">}\n")
            <return>(0)
        ]
    ]

    int(~safe_divide(10, 2))~ok
    int(~safe_divide(10, 0))~fallback
    <printf>^("ok={ok} fallback={fallback}\n")

    (1, 2, 3)~a
    int(a<9>)~x
    <catch>(`IndexError`) [
        <printf>^("ngoài chỉ số: {error<"type">} len={error<"code">}\n")
    ]
    <printf>^("tiếp tục sau catch\n")

    <catch>(`TypeError`) [
        <printf>^("handler TypeError không chạy vì không có lỗi\n")
    ]
]
```

Kết quả kỳ vọng: dòng `ok=5 fallback=0` (10/2 chạy đường thường, 10/0 được catch của chính hàm bắt và `<return>(0)` trong handler thắng); dòng `safe: DivideByZeroError tại dòng ...` in ra trước dòng tổng hợp vì handler in khi đang khôi phục; việc đọc `a<9>` phát `IndexError`, được catch nội bộ của main bắt, in dòng `ngoài chỉ số: IndexError ...` rồi dòng `tiếp tục sau catch`; catch `TypeError` cuối không chạy vì không còn lỗi nào.

## Giới hạn đã biết

- Không có ném lỗi tùy ý từ code người dùng, không có catch-all/phân cấp tên lỗi, không có khối `finally` chạy trong mọi đường (đường thường, đường lỗi bắt được, đường lỗi lan ra): muốn dọn dẹp trong cả ba đường thì tự lặp thao tác dọn trong handler và điệp chính.
- Handler không chạy lại câu lệnh đã lỗi và không có cơ chế thử lại (retry): khôi phục bằng giá trị dự phòng tự viết trong thân catch.
- Tên lỗi trong catch không được kiểm tra hợp lệ lúc biên dịch ở v1 nên gõ sai tên chỉ biểu hiện là lỗi không bao giờ được bắt cho tới khi chạy.

## Checklist kiểm thử

1. Khớp và thứ tự: hai catch cùng tên trong một khối thì catch viết trước thắng; catch của hàm thắng catch của main toàn cục cho cùng một lỗi; lỗi không khớp catch nào trong hàm lan ra đúng điểm gọi.
2. Tiếp tục thực thi: sau catch nội bộ trong main, câu lệnh ngay sau catch chạy tiếp và các câu lệnh ở giữa điểm lỗi và catch bị bỏ qua; `<return>` trong catch của hàm quyết định giá trị trả về, thiếu `<return>` thì trả `null` của lần gọi.
3. Biến `error`: các trường `type`/`code`/`line` đúng với lỗi đã phát sinh; đọc `error` ngoài thân catch là `NameError`; in trực tiếp cho dạng `<Error ...>`.
4. Lỗi trong handler: thân catch phát lỗi mới thì lỗi đó lan ra scope bao quanh và không bị chính catch đó bắt lại; câu lệnh lỗi giữ nguyên nguyên tử như `NOW.md`/`PRINT.md` đã chốt.
5. Không bắt được: lỗi cú pháp của chính `<catch>` bị dừng lúc biên dịch; lỗi không khớp tên nào thoát chương trình với mã 3; đệ quy vô hạn không bị `<catch>` chặn.