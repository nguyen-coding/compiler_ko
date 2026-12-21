# Lỗi ra stderr (Stderr) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần IX (Cơ chế xử lý lỗi) và bảng mã thoát ở `CLI.md`. Đây là **thiết kế đích** cho mọi thông điệp chẩn đoán của hệ thống `.ko` (biên dịch, runtime, CLI): mọi lỗi đều được phóng ra **stderr** theo một mẫu duy nhất kèm mã lỗi ổn định `E####`, đọc một lần là hiểu chuyện gì xảy ra, ở đâu, vì sao và sửa thế nào. Mẫu và bảng mã dưới đây là chuẩn để cài đặt/kiểm thử đối chiếu; phần nào `src/` hiện tại chưa làm đủ được ghi rõ ở mục Hàm trong src. File liên quan: bắt lỗi bằng `<catch>` xem `CATCH.md`; mã thoát tiến trình và kênh ra của từng lệnh xem `CLI.md`; chương trình chỉ in ra stdout xem `PRINT.md`.

## Tổng quan

Stderr là kênh duy nhất của chẩn đoán: lỗi biên dịch, lỗi runtime không bắt được, lỗi sử dụng CLI và lỗi IO ngoài chương trình đều in ra stderr, còn stdout chỉ dành cho output của chương trình người dùng (và các kết quả hợp lệ của CLI như help/in JSON tìm kiếm). Mỗi lần thất bại in ra **đúng một khối chẩn đoán** theo mẫu ở dưới - tên lỗi, mã `E####`, vị trí, dòng nguồn với dấu gạch dưới, một dòng giải thích giá trị kỳ vọng/thực tế và một dòng gợi ý sửa. Mã `E####` là số hiệu cố định của từng loại lỗi, không tái sử dụng cho ý nghĩa khác, để người dùng tra cứu và báo cáo lỗi theo mã thay vì chép nguyên văn thông điệp.

## Cú pháp

Mẫu khối chẩn đoán (mọi khối đều theo đúng hình này, các dòng từ thứ hai có thể vắng khi không có vị trí nguồn):

```text
<TênLỗi> [<MãE>] tại <file>:<dòng>:<cột>
    <dòng nguồn nguyên văn>
    <khoảng trắng/tab canh hàng>^^^^
    = <giải thích một dòng: kỳ vọng gì, thực tế là gì>
    = hint: <một câu gợi ý sửa cụ thể>
```

- Dòng 1 là dòng quan trọng nhất khi đọc lướt: tên lỗi `.ko`, mã lỗi trong ngoặc vuông, rồi vị trí nguồn. Lỗi không có vị trí nguồn (lỗi CLI/IO) bỏ phần `tại ...` và thay bằng dòng giải thích nêu rõ lệnh/đường dẫn liên quan.
- Dòng nguồn in nguyên văn dòng chứa lỗi và dòng dấu `^^^^` gạch đúng span của lỗi (tối thiểu 1 dấu), giữ tab nguyên trạng để cột thẳng hàng - thuật toán này đã có trong chẩn đoán của parser hiện tại (xem Hàm trong src).
- Hai dòng cuối luôn bắt đầu bằng `= ` (dòng giải thích) và `= hint: ` (gợi ý sửa); câu chữ là tiếng Anh kỹ thuật cố định của mẫu, tên lỗi/mã/vị trí không đổi theo ngôn ngữ tài liệu.

### Ví dụ

```text
SyntaxError [E0001] at main.ko:3:14
    int(100 ~hp
             ^
    = expected ')' before '~hp'
    = hint: close the parenthesis: int(100)~hp

IndexError [E1003] at main.ko:12:5
    int(ages<5>)~x
        ^^^
    = index 5 is outside the sequence of length 4 (valid: 0..3)
    = hint: check <len>^(ages) before accessing, or slice with ages<0:4>

UsageError [E2001]
    = no command specified
    = hint: run 'ko --help' or 'ko run <file.ko>'
```

## Quy tắc phóng

1. **Đúng kênh:** mọi chẩn đoán đi ra stderr; stdout không bao giờ chứa chẩn đoán. Lỗi đã được `<catch>` bắt thì **im lặng** ở tầng hệ thống - handler tự quyết định có in gì ra stdout qua `<printf>` hay không (**quyết định thiết kế**; bản `src/` hiện tại in ngay dòng lỗi lúc phát sinh kể cả khi còn bắt được, xem ghi chú đồng bộ).
2. **Đúng thời điểm:** lỗi biên dịch in khối chẩn đoán trước khi chương trình chạy và chương trình không chạy; lỗi runtime chỉ in khi lỗi thoát ra khỏi mọi `<catch>` (lỗi chưa bắt), tại thời điểm chương trình dừng - không xen vào giữa một câu `<printf>` đang in của người dùng. Nhiều lỗi biên dịch thu thập được in liên tiếp, mỗi lỗi một khối, cách nhau một dòng trống.
3. **Đọc phát hiểu:** dòng giải thích nêu giá trị cụ thể (chỉ số cần so với độ dài, kiểu kỳ vọng so với kiểu thực tế, tên biến/khóa/thành viên thiếu), không in thông điệp chung chung kiểu "lỗi xảy ra". Mọi thông điệp là một dòng duy nhất: ký tự xuống dòng trong chi tiết được thay bằng khoảng trắng để khối không vỡ hình.
4. **Vị trí nguồn:** dùng tên file đã biên dịch kèm dòng:cột 1-based của điểm phát lỗi; chạy inline dùng tên nguồn `<inline>`, trong REPL dùng `<repl>` kèm dòng:cột trong khối đang chạy (sau khối chẩn đoán, REPL in thêm dòng `exit code: <n>` ra stderr và phiên tiếp tục - xem `CLI.md`).
5. **Mã thoát đi kèm:** khối chẩn đoán luôn đi với mã thoát theo nhóm của mã `E####`: nhóm `E0xxx` thoát 2 (biên dịch), nhóm `E1xxx` thoát 3 (runtime chưa bắt; riêng `E1013` hết đầu vào thoát 4 khi chưa bắt; ngoại lệ mức tiến trình `E1021` và trường hợp hỏng lõi runtime của `E1014` thoát 5), nhóm `E2xxx` thoát 1 (CLI/IO ngoài chương trình). Bảng mã thoát đầy đủ ở `CLI.md`.
6. **Màu và định dạng máy:** chỉ khi stderr là thiết bị đầu cuối (TTY) thì tên lỗi/mã được tô đậm; khi bị chuyển hướng (pipe/file) hoặc đặt biến môi trường `NO_COLOR` thì in văn bản thuần. Nội dung chữ không đổi giữa hai chế độ, chỉ khác thuộc tính hiển thị (**quyết định thiết kế**).
7. **Không có lớp bao:** một lần thất bại chỉ in một khối duy nhất - không banner "đã xảy ra lỗi", không tóm tắt cuối, không stack trace ở v1; dòng chẩn đoán của tiến trình con (ví dụ lệnh `git` của installer thất bại) được gấp vào dòng giải thích/`hint` của khối CLI tương ứng thay vì đổ nguyên văn ra stderr.

## Danh mục mã lỗi

Mã theo nhóm dải: `E0xxx` biên dịch (thoát 2), `E1xxx` runtime (thoát 3, `E1013` thoát 4 khi chưa bắt), `E2xxx` CLI/IO ngoài chương trình (thoát 1). Cột "Bắt?" cho biết tên lỗi có bắt được bằng `<catch>(`...`)` theo `CATCH.md` hay không. Tên do file detail định nghĩa mà `src/` chưa ánh xạ đủ được đánh dấu trong bảng ở `CATCH.md` mục đồng bộ.

| Mã | Tên lỗi | Giai đoạn | Bắt? | Thông điệp mẫu ở dòng giải thích |
|----|---------|-----------|------|----------------------------------|
| E0001 | `SyntaxError` | Biên dịch: lex/parse và kiểm tra tĩnh (câu lệnh sai chỗ, `<catch>` sai định dạng...) | Không | `expected ')' before '~hp'` |
| E0002 | `UnknownSystemTag` | Biên dịch đích: tag hệ thống không tồn tại (bản hiện tại phát hiện lúc chạy) | Không | `unknown system tag <foo>` |
| E1001 | `TypeError` | Runtime: sai kiểu, trộn kiểu, dùng `null`, ghi sai kiểu ô đích... | Có | `cannot write string into int cell 'age'` |
| E1002 | `NameError` | Runtime: tên chưa khai báo/đã bị `dete`, đọc `error` ngoài thân catch... | Có | `variable 'payload' does not exist` |
| E1003 | `IndexError` | Runtime: chỉ số/biên lát cắt ngoài phạm vi | Có | `index 5 is outside the sequence of length 4 (valid: 0..3)` |
| E1004 | `KeyError` | Runtime: khóa dict vắng mặt | Có | `key 'name' not found in dict` |
| E1005 | `MemberError` | Runtime: trường/phương thức không tồn tại trên instance | Có | `member 'mana' not found on Monster` |
| E1006 | `CallError` | Runtime: gọi giá trị không phải hàm/phương thức | Có | `cannot call int value as function` |
| E1007 | `ArgumentError` | Runtime: sai số lượng đối số khi gọi | Có | `function 'f' expects 2 arguments, got 3` |
| E1008 | `DivideByZeroError` | Runtime: chia hoặc dư cho 0 | Có | `division by zero` |
| E1009 | `OverflowError` | Runtime: tràn số nguyên 64-bit trong `+`/`-`/`*` | Có | `int overflow: 9223372036854775807 + 1` |
| E1010 | `RangeError` | Runtime: giá trị ngoài miền cho phép của phép chuyển/ `step` lát cắt / `bytes(n)` âm | Có | `slice step must be >= 1, got 0` |
| E1011 | `MemoryError` | Runtime: `dete` ô `null` còn tồn tại và các lỗi miền bộ nhớ khác (định nghĩa ở `MEMORY-ko.md`) | Có | `cell 'x' is null, nothing to free` |
| E1012 | `LoopError` | Runtime: bước của vòng lặp bằng 0 (định nghĩa ở `LOOP.md`) | Có | `loop step must not be 0` |
| E1013 | `InputError` | Runtime: `<input>` gặp EOF; chưa bắt thì thoát 4 | Có | `end of input while reading` |
| E1014 | `OutOfMemory` | Runtime: hết bộ nhớ khi cấp phát nội dung mới | Có | `out of memory while allocating sequence` |
| E1015 | `RuntimeError` | Runtime: tên dự phòng khi lỗi tầng dưới không ánh xạ được tên cụ thể (xem `CATCH.md`) | Có | `runtime error: <chi tiết tầng dưới>` |
| E1016 | `NullUnassigned` | Cuối chương trình: biến `null` chưa bao giờ được gán | Không | `variable 'v' is still null at program end` |
| E1017 | `ClassError` | Runtime: lớp không tồn tại khi khởi tạo instance | Có | `class 'Hero' not found` |
| E1018 | `ImportError` | Runtime/CLI: nạp module native thất bại (kèm chi tiết lệnh con thất bại) | Có (khi phát trong chương trình) | `import failed: <chi tiết>` |
| E1019 | `ParseError` | Runtime: thao tác runtime/module trả `KO_PARSE_ERROR` khi phân tích một đầu vào lúc chạy (lỗi cú pháp mã nguồn `.ko` là `E0001` lúc biên dịch) | Có | `parse error in module 'Widget': expected ':' in setting` |
| E1020 | `IOError` | Runtime: thao tác IO hệ thống lúc chạy thất bại (mở/đọc/ghi file của runtime/module) | Có | `io error: cannot open 'missing.txt' (no such file)` |
| E1021 | `StackOverflow` | Mức tiến trình: đệ quy vô hạn/quá sâu chạm guard ngăn xếp của runtime - không bao giờ tới được landing pad | Không | `stack overflow: call depth exceeded the process stack` |
| E2001 | `UsageError` | CLI: thiếu lệnh/đối số bắt buộc, cờ hoặc lệnh con lạ | Không | `no command specified` |
| E2002 | `FileError` | CLI/IO: đọc/ghi file chương trình thất bại, kèm đường dẫn | Không | `cannot read 'main.ko'` |
| E2003 | `ModuleNotFound` | CLI: module không có trên Module Store/kho cục bộ | Không | `module 'foo' not found` |
| E2004 | `InvalidLibraryName` | CLI: tên thư viện sai mẫu đặt tên, chặn trước khi chạm mạng | Không | `invalid library name 'foo/bar'` |
| E2005 | `ModuleInstallFailed` | CLI: đường ống cài đặt thất bại ở bước clone/kiểm tra `.zip`/chống zip-slip/biên dịch mẫu... (chi tiết bước ở dòng giải thích) | Không | `installation failed at step 'clone': <chi tiết>` |
| E2006 | `NetworkError` | CLI: truy vấn Module Store thất bại (mạng/DNS/HTTP) | Không | `module store unreachable: <chi tiết>` |
| E2007 | `BuildFailed` | CLI: đóng gói `ko build` thất bại ở bước kiểm tra/đóng gói | Không | `build failed with exit code <n>` |

- **Quyết định thiết kế:** mã `E####` một khi đã cấp không bao giờ đổi nghĩa hay tái sử dụng cho tên lỗi khác; thêm lỗi mới luôn lấy số tiếp theo trong nhóm của nó. Tên lỗi ở cột thứ hai là tên `.ko` dùng trong `<catch>` (nhóm `E1xxx`) hoặc tên chẩn đoán ở tầng CLI/biên dịch (nhóm `E0xxx`/`E2xxx`) - cùng một lỗi chỉ có một mã duy nhất.
- **Quyết định thiết kế:** thông điệp ở dòng giải thích được sinh tại điểm phát lỗi kèm giá trị cụ thể liên quan (chỉ số, độ dài, kiểu, tên thiếu) và được chuyển nguyên vẹn tới khối chẩn đoán cuối nếu không ai bắt - tầng phóng stderr không tự chế thêm nội dung ngoài mẫu trên.

### Chi tiết từng mã lỗi

Mục này viết rõ từng mã một: mã phát sinh trong tình huống nào, khối stderr nguyên văn sẽ in ra khi lỗi thoát ra khỏi mọi `<catch>` (hoặc ngay lúc biên dịch với nhóm `E0xxx`), và dấu hiệu nhận biết để sửa đúng chỗ. Các khối mẫu dùng cùng một định dạng như mục Cú pháp.

### E0001 `SyntaxError` — biên dịch, thoát 2, không bắt được

- Khi nào phát sinh: lexer/parser không đọc được chương trình - thiếu `)`/`]`/`]`, thiếu tên lỗi trong `<catch>(...)`, thân catch thiếu khối `[ ]`; hoặc kiểm tra tĩnh phát hiện câu lệnh không được đặt ở đó (ví dụ tạo biến thường ngoài khối main, chỉ khai báo hàm/lớp/import mới được ở SECTION A-C).
- Khối in ra (ngay lúc biên dịch, chương trình không chạy):

```text
SyntaxError [E0001] at main.ko:3:14
    int(100 ~hp
             ^
    = expected ')' before '~hp'
    = hint: close the parenthesis: int(100)~hp
```

- Cách sửa: nhìn dấu `^` chỉ đúng vị trí token gây lỗi; bổ sung ký tự đóng còn thiếu hoặc chuyển câu lệnh vào trong khối main/thân hàm đúng quy định.

### E0002 `UnknownSystemTag` — biên dịch đích, thoát 2, không bắt được

- Khi nào phát sinh: dùng một system tag không tồn tại trong hệ thống tag của `.ko` (ví dụ `<foo>`) - bản hiện tại phát hiện lúc chạy qua `evaluateSystemTag`, ở bản đích là lỗi biên dịch vì vòng lặp/tag đã giải quyết tĩnh.
- Khối in ra:

```text
UnknownSystemTag [E0002] at main.ko:7:5
    <foo>("x")
    ^^^^
    = unknown system tag <foo>
    = hint: use a known system tag such as <printf>, <input>, <len>, <now>
```

- Cách sửa: kiểm tra chính tả tên tag; danh sách tag hợp lệ nằm ở các file detail tương ứng (`PRINT.md`, `INPUT.md`, `NOW.md`, `MEMORY-ko.md`...).

### E1001 `TypeError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: sai kiểu ở mọi phép toán - cộng/trộn hai kiểu khác nhau, so sánh thứ tự hai kiểu khác nhau, dùng biến `null` chưa gán trong phép toán/in/truyền hàm, ghi giá trị sai kiểu vào ô đã có kiểu (biến/phần tử/trường), chỉ số không phải `int`, khóa dict sai kiểu đã khai báo, gán lại biến `none`, `<now>(none)>var`.
- Khối in ra khi không ai bắt:

```text
TypeError [E1001] at main.ko:9:5
    <now>("full")>age
    = cannot write string into int cell 'age'
    = hint: age holds int; convert the value first, e.g. int(<len>^("full"))~n
```

- Cách sửa: đọc dòng giải thích nêu rõ kiểu kỳ vọng và kiểu thực tế; chuyển đổi tường minh bằng `int(...)`/`string(...)`... hoặc sửa biểu thức cho đúng kiểu của ô đích. Câu lệnh lỗi không làm thay đổi ô đích.

### E1002 `NameError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: đọc/ghi/tìm tên biến chưa từng khai báo, tên đã bị `<memory>dete` hủy hoàn toàn, đọc biến nội tại `error` ở ngoài thân `<catch>`, hoặc phân giải một đường dẫn mà gốc của nó không còn tồn tại - kiểm tra này chạy trước cả khi đánh giá biểu thức đi kèm (ví dụ phía phải của `<now>`).
- Khối in ra khi không ai bắt:

```text
NameError [E1002] at main.ko:6:10
    int(payload + 1)~v
        ^^^^^^^
    = variable 'payload' does not exist
    = hint: declare it first, e.g. int(0)~payload, or check it was not dete'd
```

- Cách sửa: khai báo tên trước khi dùng trong cùng scope nhìn thấy được, hoặc kiểm tra lại việc `dete` trước đó; biến bị `dete` phải khai báo lại từ đầu mới tồn tại.

### E1003 `IndexError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: chỉ số truy cập ngoài `[0, len)` kể cả âm, ở bất kỳ tầng nào của đường lồng nhau; biên lát cắt ngoài `[0, len]` hoặc `end < start`; chỉ số byte của string/bytes ngoài phạm vi.
- Khối in ra khi không ai bắt:

```text
IndexError [E1003] at main.ko:12:5
    int(ages<5>)~x
        ^^^
    = index 5 is outside the sequence of length 4 (valid: 0..3)
    = hint: check <len>^(ages) before accessing, or slice with ages<0:4>
```

- Cách sửa: in/thử `<len>^(<dãy>)` để biết độ dài thật, kiểm tra chỉ số tính từ biểu thức trước khi truy cập; lát cắt là cách an toàn nếu chỉ cần một đoạn.

### E1004 `KeyError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: đọc khóa dict không tồn tại (kể cả khóa vừa bị `dete` khỏi dict), hoặc một khóa trung gian vắng mặt trong đường lồng nhau như `table{'users'}{'name'}` khi `table` chưa có khóa `'users'`.
- Khối in ra khi không ai bắt:

```text
KeyError [E1004] at main.ko:8:5
    string(dic{'name'})~n
           ^^^^^^
    = key 'name' not found in dict
    = hint: keys are created by writing <now>(v)>dic{'name'}; check spelling and case
```

- Cách sửa: kiểm tra chính tả khóa và việc khóa đã được tạo/ghi trước đó; muốn tạo khóa mới thì ghi bằng `<now>` vào bước cuối (xem `DIC.md`).

### E1005 `MemberError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: truy cập trường hoặc gọi phương thức không tồn tại trên instance (`$obj~mana` khi lớp không có trường đó), hoặc truy cập thành viên trên giá trị không phải instance.
- Khối in ra khi không ai bắt:

```text
MemberError [E1005] at main.ko:15:9
    int($m1~mana)~v
         ^^^^^^
    = member 'mana' not found on Monster
    = hint: fields and methods are declared inside the class; check the spelling
```

- Cách sửa: đối chiếu tên trường/phương thức trong khai báo lớp; lưu ý trường gắn `@private` vẫn truy cập được qua đường `$instance~field` như thường lệ.

### E1006 `CallError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: gọi một giá trị không phải hàm/phương thức (gọi một `int`, một biến chưa gắn hàm...), hoặc gọi phương thức trên giá trị không phải instance.
- Khối in ra khi không ai bắt:

```text
CallError [E1006] at main.ko:11:5
    int(~hp(3))~v
        ^^^^^
    = cannot call int value as function
    = hint: hp is a variable, not a function; call a declared function with ~name(...)
```

- Cách sửa: chỉ gọi tên hàm đã khai báo bằng `~<tên>(...)`, phương thức bằng `$<instance>~<tên>(...)`, hoặc builtin/module bằng `<$alias>(...)`.

### E1007 `ArgumentError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: gọi hàm/phương thức/builtin với số đối số khác số tham số đã khai báo - kiểm tra diễn ra trước khi đánh giá thân hàm, nên thân không chạy nửa vời.
- Khối in ra khi không ai bắt:

```text
ArgumentError [E1007] at main.ko:4:5
    int(~add(1))~v
        ^^^^^^^^
    = function 'add' expects 2 arguments, got 1
    = hint: pass one value per parameter: add(int~a, int~b) is called as ~add(x, y)
```

- Cách sửa: đếm lại tham số trong khai báo hàm và bổ sung/loại bỏ đối số ở điểm gọi cho khớp.

### E1008 `DivideByZeroError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: chia (`/`) hoặc dư (`%`) cho 0 trên `int` (và `byte`) - kể cả khi mẫu số là biểu thức tính ra 0 lúc chạy. Chia `freal` cho 0.0 không phát lỗi này (ra vô cực/NaN theo IEEE, xem `TYPE.md`).
- Khối in ra khi không ai bắt:

```text
DivideByZeroError [E1008] at main.ko:5:9
    int(100 / 0)~q
        ^^^^^^^
    = division by zero
    = hint: guard the divisor, or catch it: <catch>(`DivideByZeroError`) [ <return>(0) ]
```

- Cách sửa: kiểm tra mẫu số trước khi chia, hoặc đặt `<catch>(`DivideByZeroError`)` trong hàm bao quanh phép chia như mẫu `safe_divide` ở `FUNC.md`.

### E1009 `OverflowError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: phép `+`, `-`, `*` trên `int` tràn khỏi miền 64-bit (kết quả vượt `9223372036854775807` hoặc nhỏ hơn `-9223372036854775808`) - phép toán kiểm tra tràn chứ không ngầm quay vòng; chuyển `int` sang `byte` ngoài khoảng `0..255` cũng thuộc họ tràn này.
- Khối in ra khi không ai bắt:

```text
OverflowError [E1009] at main.ko:6:5
    int(hp + 1)~next
    = int overflow: 9223372036854775807 + 1
    = hint: check the range before arithmetic, or split the computation into smaller steps
```

- Cách sửa: thu hẹp miền giá trị (kiểm tra cận trước khi cộng/nhân) hoặc tính theo từng bước nhỏ hơn bằng `freal` nếu miền giá trị thật sự cần lớn hơn `int` 64-bit.

### E1010 `RangeError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: giá trị nằm ngoài miền cho phép của một phép chuyển/slice mà bản thân giá trị vẫn là `int` hợp lệ - `step` của lát cắt nhỏ hơn 1, và `bytes(n)` với `n` âm; phân biệt với `E1003`: biên lát cắt sai thì `IndexError`, bước sai thì `RangeError` (định nghĩa ở `TYPE.md`/`LIST.md`).
- Khối in ra khi không ai bắt:

```text
RangeError [E1010] at main.ko:10:5
    n<0:6:0>~sub
    = slice step must be >= 1, got 0
    = hint: use a positive step, e.g. n<0:6:2>
```

- Cách sửa: đặt `step` tối thiểu 1 và kiểm tra `n >= 0` trước khi gọi `bytes(n)`.

### E1011 `MemoryError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: thao tác bộ nhớ chạm vào ô đang tồn tại nhưng chưa có nội dung để giải phóng - điển hình là `<memory>dete(x)` khi `x` vẫn là biến `null` chưa từng được gán; phân biệt với `E1002`: biến đã bị hủy hẳn thì là `NameError`, biến còn tồn tại nhưng rỗng mới là `MemoryError` (định nghĩa ở `MEMORY-ko.md`).
- Khối in ra khi không ai bắt:

```text
MemoryError [E1011] at main.ko:7:5
    <memory>dete(x)
    = cell 'x' is null, nothing to free
    = hint: assign a value first, or this dete is a no-op you can remove
```

- Cách sửa: chỉ `dete` biến đã có nội dung; nếu biến còn `null` thì bỏ câu `dete` đó đi hoặc gán giá trị/chuyển `none` trước.

### E1012 `LoopError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: bước của vòng lặp `for` bằng 0 - phát hiện ngay lúc vào vòng, thân không chạy lần nào; khác với điều kiện dừng sai (vòng chạy 0 lần hợp lệ) và với tràn số khi cộng bước (thuộc `E1009`) (định nghĩa ở `LOOP.md`).
- Khối in ra khi không ai bắt:

```text
LoopError [E1012] at main.ko:9:1
    <for.f>(~i=0(0)&=10) [
    = loop step must not be 0
    = hint: give the loop a non-zero step, e.g. (~i=0(1)&=10)
```

- Cách sửa: đặt bước khác 0 đúng hướng chạy cần thiết; muốn vòng không chạy thì đặt điều kiện dừng sai ngay từ đầu thay vì bước 0.

### E1013 `InputError` — runtime, thoát 4 khi chưa bắt, bắt được

- Khi nào phát sinh: `<input>` đọc gặp hết dữ liệu (EOF) mà chưa có `<catch>(`InputError`)` bắt - người dùng kết thúc stdin sớm, hoặc script truyền đầu vào ngắn hơn số lần đọc của chương trình. Đây là mã duy nhất trong nhóm `E1xxx` cho mã thoát 4.
- Khối in ra khi không ai bắt:

```text
InputError [E1013] at main.ko:4:5
    <input>("Name: ")&=name
    = end of input while reading
    = hint: provide more input, or catch it with <catch>(`InputError`) [...]
```

- Cách sửa: bảo đảm đầu vào đủ số dòng chương trình đọc, hoặc bắt `InputError` để thoát vòng đọc một cách có kiểm soát (xem `INPUT.md`).

### E1014 `OutOfMemory` — runtime, thoát 3, bắt được

- Khi nào phát sinh: cấp phát nội dung mới thất bại vì hết bộ nhớ (tạo dãy/chuỗi/bytes rất lớn, nhân bản sâu container lớn...) - ô đích giữ nguyên nội dung cũ theo nguyên tắc ghi đè an toàn ở `NOW.md`, không để lại nội dung nửa chừng.
- Khối in ra khi không ai bắt:

```text
OutOfMemory [E1014] at main.ko:13:5
    bytes(<len>^(big) * 4)~buf
    = out of memory while allocating 16777216 bytes
    = hint: reduce the requested size or free unused values with <memory>dete first
```

- Cách sửa: thu nhỏ kích thước cấp phát, giải phóng sớm các giá trị không còn dùng, hoặc xử lý theo từng phần thay vì nhân bản toàn bộ. Phân biệt: nếu lần cấp phát hỏng nằm trong lõi runtime (kho ô không mở rộng được nữa) thì không landing pad nào còn chạy được - runtime in khối `E1014` rồi kết thúc tiến trình mã 5 như lỗi mức tiến trình (xem `ABI.md` mục Xử lý lỗi).

### E1015 `RuntimeError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: lỗi ở tầng dưới (đặc biệt từ module native qua KO-ABI) không ánh xạ được sang một tên lỗi cụ thể hơn - đây là tên dự phòng cuối của chuỗi ánh xạ ở `CATCH.md`, chi tiết tầng dưới đi kèm trong dòng giải thích.
- Khối in ra khi không ai bắt:

```text
RuntimeError [E1015] at main.ko:18:5
    <$net>("https://example.invalid")~r
    = runtime error: connection refused (native module 'net')
    = hint: check the module state/code in the detail above; catch `RuntimeError` only as a last resort
```

- Cách sửa: đọc chi tiết đi kèm để tìm nguyên nhân thật (thường là lỗi phía module native); chỉ dùng `<catch>(`RuntimeError`)` như lưới đỡ cuối khi không đoán trước được loại lỗi cụ thể.

### E1016 `NullUnassigned` — cuối chương trình, thoát 3, không bắt được

- Khi nào phát sinh: chương trình kết thúc mà vẫn còn biến giữ `null` chưa từng được gán giá trị hoặc chuyển sang `none` - phát hiện ở bước quét cuối chương trình, sau khi mọi `<catch>` đã hết cơ hội nên không bắt được (xem `TYPE.md` mục `null`/`none`).
- Khối in ra khi kết thúc:

```text
NullUnassigned [E1016]
    = variable 'v' is still null at program end
    = hint: assign it with <now>(...)>v or convert it with <enone>^(v) before the program ends
```

- Cách sửa: gán giá trị thật cho biến bằng `<now>` hoặc chuyển hẳn sang `none` bằng `<enone>^(<tên>)` trước điểm kết thúc chương trình.

### E1017 `ClassError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: khởi tạo instance từ một lớp chưa được khai báo (sai tên lớp, hoặc khai báo lớp nằm sau điểm khởi tạo trong thứ tự thực thi hiện tại).
- Khối in ra khi không ai bắt:

```text
ClassError [E1017] at main.ko:8:5
    ~Hero~p1
    ^^^^^^
    = class 'Hero' not found
    = hint: declare the class with Hero !class [ ... ] before instantiating it
```

- Cách sửa: kiểm tra chính tả tên lớp và bảo đảm khai báo lớp đã thực thi trước điểm khởi tạo instance.

### E1018 `ImportError` — runtime/CLI, thoát 3 trong chương trình, bắt được khi phát trong chương trình

- Khi nào phát sinh: nạp một module native thất bại - thư viện không mở được, bước biên dịch/kiểm tra mở thư viện lúc `@import($Module)~alias` biên dịch thất bại, hoặc lời gọi module trả lỗi cấp phát/hệ thống; chi tiết của bước hỏng nằm trong dòng giải thích.
- Khối in ra khi không ai bắt (phát sinh lúc chạy trong chương trình):

```text
ImportError [E1018] at main.ko:2:1
    @import($Widget)~w
    = import failed: cannot open shared library 'libwidget.ko.so'
    = hint: install the module with 'ko module install Widget' and check the library path
```

- Cách sửa: cài/kiểm tra lại module bằng `ko module install <tên>`, xác nhận thư viện nằm đúng trong kho cục bộ mà chương trình quét (xem `IMPORT.md`/`INSTALL.md`).

### E1019 `ParseError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: một thao tác runtime/module phải phân tích một đầu vào lúc chạy (chuỗi cấu hình/định dạng do module nhận...) và phân tích thất bại, trả trạng thái `KO_PARSE_ERROR` về cho landing pad - khớp với `<catch>(`ParseError`)` như mọi tên lỗi runtime khác. Phân biệt dứt khoát với `E0001`: lỗi cú pháp của chính file `.ko` là lỗi biên dịch, chương trình chưa chạy và không tên catch nào bắt được nó.
- Khối in ra khi không ai bắt:

```text
ParseError [E1019] at main.ko:14:5
    <$widget>("hp==fast")~r
    = parse error in module 'Widget': expected ':' in setting
    = hint: check the input format passed to the module call
```

- Cách sửa: đối chiếu định dạng đầu vào mà module yêu cầu với giá trị thực truyền vào tại điểm gọi (dòng giải thích nêu đúng vị trí phân tích hỏng của module).

### E1020 `IOError` — runtime, thoát 3, bắt được

- Khi nào phát sinh: một thao tác IO hệ thống do runtime/module thực hiện trong lúc chương trình chạy thất bại - mở/đọc/ghi file, liệt kê thư mục, truy cập đường dẫn không tồn tại...; phân biệt với `E1013` `InputError` chỉ là hết đầu vào của `<input>` khi đọc từ stdin. `IOError` luôn mang đường dẫn hoặc thao tác cụ thể trong dòng giải thích.
- Khối in ra khi không ai bắt:

```text
IOError [E1020] at main.ko:11:5
    <$os>("missing.txt")~f
    = io error: cannot open 'missing.txt' (no such file)
    = hint: check the path exists, or catch `IOError` to fall back to a default
```

- Cách sửa: kiểm tra đường dẫn tồn tại và có quyền truy cập; nếu lỗi là tạm thời theo thiết kế chương trình thì bắt `IOError` để đi đường dự phòng có kiểm soát.
### E1021 `StackOverflow` — mức tiến trình, thoát 5, không bắt được

- Khi nào phát sinh: đệ quy vô hạn hoặc quá sâu khiến ngăn xếp tiến trình chạm guard do runtime đặt - từ thời điểm đó không còn landing pad/handler nào chạy được nữa, nên đây không phải lỗi `.ko` bắt được bằng `<catch>` theo bất kỳ tên nào (kể cả `StackOverflow` này). Runtime ghi thẳng khối chẩn đoán bằng một lần ghi trực tiếp ra fd 2 không qua cấp phát rồi kết thúc tiến trình mã 5, không chạy `deinit`/dọn dẹp của người dùng và không phát tín hiệu `abort()` (quyết định ở `ABI.md` mục Xử lý lỗi).
- Khối in ra khi chạm guard:

```text
StackOverflow [E1021]
    = stack overflow: call depth exceeded the process stack
    = hint: reduce recursion depth or convert the recursion into a loop
```

- Cách sửa: đặt giới hạn độ sâu đệ quy tường minh trong code (đếm số lần gọi lồng nhau), hoặc viết lại đệ quy thành vòng lặp lặp trạng thái; trong REPL, mã 5 kết thúc cả phiên (ngoại lệ duy nhất cho lỗi không giết phiên, xem `CLI.md`).
### E2001 `UsageError` — CLI, thoát 1, không bắt được

- Khi nào phát sinh: gọi `ko` không có lệnh, thiếu đối số bắt buộc của lệnh (thiếu tên thư viện/thiếu truy vấn/thiếu file), lệnh con lạ dưới `module`, hoặc đối số bắt đầu bằng `-` mà không khớp lệnh/cờ nào.
- Khối in ra (thay cho một dòng `Error: ...` tự do của bản hiện tại):

```text
UsageError [E2001]
    = no command specified
    = hint: run 'ko --help' or 'ko run <file.ko>'
```

- Cách sửa: đọc dòng `hint:` (luôn chỉ đúng lệnh cần gõ kèm đối số bắt buộc) và chạy lại.

### E2002 `FileError` — CLI/IO, thoát 1, không bắt được

- Khi nào phát sinh: đọc file chương trình thất bại (file không tồn tại, không có quyền đọc, là thư mục...), hoặc ghi file đích khi build thất bại; đường dẫn gây lỗi luôn nằm trong dòng giải thích.
- Khối in ra:

```text
FileError [E2002]
    = cannot read 'maim.ko'
    = hint: check the path spelling and read permission, then retry 'ko run <file.ko>'
```

- Cách sửa: kiểm tra lại đường dẫn và quyền đọc, chạy lại từ thư mục chứa file hoặc truyền đường dẫn tuyệt đối.

### E2003 `ModuleNotFound` — CLI, thoát 1, không bắt được

- Khi nào phát sinh: tên module không có trên Module Store khi cài đặt (store trả `detail` rỗng/`null` cho tên đó), hoặc chương trình/mã kiểm tra tham chiếu một module chưa có trong kho cục bộ.
- Khối in ra:

```text
ModuleNotFound [E2003]
    = module 'wudget' not found
    = hint: check the spelling, or list what exists with 'ko module search <query>'
```

- Cách sửa: đối chiếu chính tả tên (phân biệt hoa/thường) và tra cứu lại bằng `ko module search`.

### E2004 `InvalidLibraryName` — CLI, thoát 1, không bắt được

- Khi nào phát sinh: tên thư viện truyền cho `ko module install` chứa ký tự ngoài mẫu đặt tên cho phép (dấu `/`, khoảng trắng, ký tự lạ...) - bị chặn ngay trước khi chạm mạng, không có lần truy vấn nào được gửi đi.
- Khối in ra:

```text
InvalidLibraryName [E2004]
    = invalid library name 'foo/bar'
    = hint: use a plain module name of letters, digits, '-' and '_' only
```

- Cách sửa: truyền đúng tên module nguyên thủy như trên Module Store thông báo, không truyền URL hay đường dẫn.

### E2005 `ModuleInstallFailed` — CLI, thoát 1, không bắt được

- Khi nào phát sinh: đường ống cài đặt dừng giữa chừng ở một bước cụ thể - truy vấn store có module nhưng lấy `githubLink` hỏng, clone thất bại/hết thời gian chờ, repo không chứa đúng một file `.zip`, file trong `.zip` trượt ra ngoài thư mục đích (zip-slip), thiếu/sai `module.json`, hoặc biên dịch và kiểm tra mở thư viện mẫu thất bại; dòng giải thích luôn nêu tên bước hỏng kèm chi tiết tầng dưới, và bản cài hỏng tự bị dọn trong khi bản cũ (nếu có) được giữ nguyên.
- Khối in ra ví dụ bước clone:

```text
ModuleInstallFailed [E2005]
    = installation failed at step 'clone': repository not reachable
    = hint: check the network connection and the module name, then retry 'ko module install <name>'
```

- Cách sửa: đọc tên bước trong dòng giải thích rồi xử lý đúng bước đó (mạng cho `clone`, liên hệ tác giả module cho các bước `.zip`/`module.json`, chạy lại lệnh sau khi sửa).

### E2006 `NetworkError` — CLI, thoát 1, không bắt được

- Khi nào phát sinh: truy vấn Module Store thất bại ở tầng mạng (không phân giải được tên máy, hết thời gian chờ, HTTP lỗi) trong `ko module search` hoặc bước đầu của `module install`, khi chưa tới được bước clone.
- Khối in ra:

```text
NetworkError [E2006]
    = module store unreachable: dns lookup failed for ko-lang.ai.studio
    = hint: check the network connection, or override the store address with KO_MODULE_STORE_URL
```

- Cách sửa: kiểm tra kết nối mạng/DNS; khi dùng store nội bộ thì đặt lại `KO_MODULE_STORE_URL` cho đúng địa chỉ.

### E2007 `BuildFailed` — CLI, thoát 1, không bắt được

- Khi nào phát sinh: đóng gói bằng `ko build` thất bại ở bước kiểm tra biên dịch hoặc bước ghi file thực thi đích (đường dẫn ghi không có quyền, ổ đĩa đầy...) - khác với `E0001`/`E0002` là lỗi của chính chương trình nguồn, lỗi này là lỗi của thao tác đóng gói.
- Khối in ra:

```text
BuildFailed [E2007]
    = build failed with exit code 2
    = hint: fix the compile diagnostic above first, then rebuild with 'ko build <file.ko>'
```

- Cách sửa: nếu mã thoát trong dòng giải thích là 2 thì sửa lỗi biên dịch được in ngay phía trên trước; nếu là lỗi ghi file thì kiểm tra quyền thư mục đích và dung lượng đĩa.

## Sở hữu kênh ra

- Stdout thuộc về chương trình người dùng và các kết quả hợp lệ của CLI (help, `--version`, JSON của `module search`, output của chương trình); stderr thuộc về chẩn đoán của hệ thống. Hai kênh không trộn: một chương trình in dữ liệu ra stdout không bị khối chẩn đoán chèn vào giữa chừng vì khối chỉ xuất hiện khi chương trình đã bị lỗi dừng hoặc chưa từng chạy.
- Trong REPL, prompt và output của khối đi ra stdout như chạy file, khối chẩn đoán và dòng `exit code: <n>` đi ra stderr rồi phiên tiếp tục đọc khối sau - lỗi một khối không bao giờ phóng khối chẩn đoán lên stdout làm bẩn kết quả của các khối trước.
- Tiến trình con mà hệ thống gọi hộ (installer gọi `git`/trình biên dịch mẫu...) có stdout/stderr bị thu lại: thành công thì bỏ, thất bại thì gấp thành dòng giải thích của khối `E2005`/`E1018` tương ứng - stderr của người dùng không bao giờ chứa output thô của tiến trình con.

## Hàm trong src chịu trách nhiệm

- `src/parser.zig`: `printDiagnosticSlice` (1436, in `error: <message> at <dòng>:<cột>..<dòng>:<cột>`) và `printDiagnosticSliceWithSource` (khoảng 1445, in `<dòng>:<cột>: error: <message>` kèm dòng nguồn và gạch `^^^^` theo span 1461-1479) là phần gần mẫu đích nhất -> đích: `src/frontend/diagnostics.zig` (bổ sung mã `E####`, dòng giải thích và `hint`).
- `src/vm.zig`: `raiseError` (804) hiện đặt cờ lỗi và in `<TênLỗi>: <chi tiết>` qua `stdoutWriter()` (121) - cả khi lỗi còn bắt được bằng `<catch>`; `setOutputWriter` (96) chuyển hướng ghi cho test -> đích: `src/runtime/dispatch.zig` (phóng khối chẩn đoán ra stderr thật, chỉ khi lỗi thoát ra khỏi mọi handler, kèm mã `E1xxx`).
- `src/main.zig`: các điểm in CLI qua `std.Io.File.stderr()` với mẫu tự do từng lệnh (`Error: ...` khoảng 184-188 và 208-211, lính canh shell 78-82, cài đặt/tìm kiếm 244-316, build 366-369) và ánh xạ mã thoát của `executeCode` (parse lỗi về 2 khoảng 583-606, hết đầu vào về 4 và lỗi runtime về 3 ở 624-626) -> đích: `src/cli.zig` cùng một hàm phóng khối chẩn đoán dùng chung cho compile/runtime/CLI.
- `src/installer.zig`: các lỗi Zig `InvalidLibraryName` (29), `LibraryNotFound` (43), `CommandFailed` (72), `NoZipFile` (230), `ZipSlip` (346), `CommandTimeout` (360) mà `main.zig` đang in dạng `{any}` thô -> đích: ánh xạ sang nhóm `E2003`-`E2006` với dòng giải thích nêu bước đường ống thất bại.
- **Ghi chú đồng bộ đã biết:** trong `src/` hiện tại chưa tồn tại mã `E####` nào và ba hệ thống con in chẩn đoán theo ba mẫu khác nhau (parser có vị trí+dòng nguồn, VM in `Tên: chi tiết` ra stdout, CLI in `Error:` một dòng ra stderr); file này chuẩn hóa cả ba về một mẫu kèm mã - là việc cài đặt đích, không mô tả hành vi hôm nay của bản VM.

## Lỗi có thể xảy ra

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| Khối chẩn đoán của chính lần thất bại | Mọi lỗi trong bảng danh mục (biên dịch in trước khi chạy, runtime chưa bắt in lúc dừng, CLI/IO in thay cho thông điệp một dòng tự do của bản hiện tại) | Stderr, kèm mã thoát theo nhóm `E####` |
| Ghi stderr thất bại (kênh đóng/gãy) | Stderr bị đóng, chuyển vào đường ống đã đóng, hết đĩa khi stdout/stderr cùng trỏ một file đầy | **Quyết định thiết kế:** bỏ qua lỗi ghi - chương trình đã thất bại sẵn, mã thoát không đổi và không có đường dự phòng để báo lại (**không** được đổi sang in ra stdout) |
| Lỗi đã bắt bị in thừa | Bản hiện tại in dòng lỗi ngay lúc phát sinh qua `stdoutWriter()` kể cả khi `<catch>` bắt được | Sai lệch hiện trạng đã biết, phải sửa theo quy tắc 1 ở mục Quy tắc phóng |
| Trộn kênh trong REPL | Khối chẩn đoán của một khối lỗi lọt lên stdout làm bẩn output của các khối trước | Sai lệch phải tránh: chẩn đoán và `exit code: <n>` luôn ở stderr |

## Ví dụ tổng hợp

```text
--- chạy file có lỗi biên dịch (thoát 2, không có output stdout nào) ---
SyntaxError [E0001] at main.ko:3:14
    int(100 ~hp
             ^
    = expected ')' before '~hp'
    = hint: close the parenthesis: int(100)~hp

--- chạy chương trình lỗi runtime không ai bắt (stdout đã có 'start' từ trước, thoát 3) ---
start
IndexError [E1003] at main.ko:12:5
    int(ages<5>)~x
        ^^^
    = index 5 is outside the sequence of length 4 (valid: 0..3)
    = hint: check <len>^(ages) before accessing, or slice with ages<0:4>

--- lỗi CLI khi cài module (thoát 1) ---
ModuleInstallFailed [E2005]
    = installation failed at step 'clone': repository not reachable
    = hint: check the network connection and the module name, then retry 'ko module install <name>'
```

Kết quả kỳ vọng: khối biên dịch xuất hiện trước mọi output và chương trình không chạy; khối runtime xuất hiện sau output hợp lệ `start` đã in trước đó (không có rollback) với mã thoát 3; khối CLI mang tên lỗi và mã `E2005` với bước đường ống thất bại trong dòng giải thích, thay cho dòng `Installation failed: ...` một dòng của bản hiện tại.

## Giới hạn đã biết

- Không có stack trace và không có danh sách các điểm gọi ở v1: khối chẩn đoán chỉ cho vị trí phát lỗi trực tiếp - muốn biết đường đi của lần gọi thì tự in ngữ cảnh trong hàm gọi.
- Không có hệ thống warning/cảnh báo không chặn (mọi chẩn đoán đều đi kèm dừng chương trình hoặc dừng biên dịch) và không có bộ máy dịch thông điệp theo ngôn ngữ - dòng giải thích/`hint` luôn là tiếng Anh kỹ thuật theo mẫu.
- Mã `E####` chỉ ổn định trong nội bộ hệ thống: script ngoài được khuyến khích rẽ nhánh theo tên lỗi và mã thoát, việc khớp nguyên văn câu giải thích không được bảo đảm qua các phiên bản.

## Checklist kiểm thử

1. Mẫu khối: mọi chẩn đoán đủ dòng 1 tên lỗi + mã `E####` + vị trí (hoặc ngữ cảnh lệnh/đường dẫn khi không có vị trí), dòng nguồn + gạch `^^^^` đúng span và thẳng hàng với tab, dòng `=` và `= hint:` đều có mặt.
2. Kênh ra: chẩn đoán chỉ có ở stderr; stdout của chương trình nguyên vẹn trước lỗi và không bị khối chẩn đoán xen giữa; lỗi đã bắt bằng `<catch>` không in gì ở tầng hệ thống.
3. Mã và mã thoát: từng tên lỗi trong bảng danh mục cho đúng mã `E####` và mã thoát theo nhóm (2 cho `E0xxx`, 3 cho `E1xxx`, 4 cho `E1013` chưa bắt, 1 cho `E2xxx`); cùng một đầu vào luôn ra cùng một mã.
4. REPL và CLI: lỗi một khối trong REPL in khối chẩn đoán + `exit code: <n>` ra stderr và phiên tiếp tục; lệnh thiếu đối số/lệnh lạ in khối `E2001` thoát 1; cài module thất bại in khối `E2003`-`E2006` theo đúng bước hỏng.
5. Trường hợp biên: hướng stderr vào pipe/file đã đóng hoặc đặt `NO_COLOR` thì mã thoát không đổi, không có chẩn đoán nào lọt sang stdout, và văn bản thuần khi không phải TTY giống hệt nội dung khi là TTY.