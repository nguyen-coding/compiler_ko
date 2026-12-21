# Giao diện dòng lệnh (CLI) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần VII.4 (lệnh cài đặt module), XI (trạng thái triển khai) và XIII (hiển thị tiến trình). Đây là **thiết kế đích** cho CLI của `.ko` (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**). File liên quan: tổ chức file xem `file-organization.md` (điểm chèn lệnh CLI mới); nhập liệu của chương trình xem `INPUT.md`; xuất dữ liệu xem `PRINT.md`.

## Tổng quan: các lệnh

| Lệnh | Cú pháp | Mục đích | Mã thoát khi thành công |
|------|---------|----------|--------------------------|
| Chạy file (mặc định) | `ko <file.ko>` | Biên dịch và chạy một file chương trình | 0 |
| Chạy file/inline | `ko run <file.ko>` hoặc `ko run '<mã .ko>'` | Chạy file, hoặc chạy trực tiếp đoạn mã truyền qua đối số | 0 |
| REPL | `ko repl` | Phiên tương tác đọc từng khối lệnh từ stdin | 0 khi thoát sạch bằng `exit`/`quit`/EOF |
| Đóng gói độc lập | `ko build <file.ko>` | Kiểm tra chương trình rồi đóng gói thành executable đứng một mình tại `build/<tên>` | 0 |
| Cài thư viện | `ko module install <tên>` | Tải, kiểm tra và cài một thư viện từ Module Store | 0 |
| Liệt kê thư viện | `ko module list` | Danh sách module trong kho cục bộ | 0 |
| Tìm thư viện | `ko module search <truy vấn>` | Tra cứu thư viện theo tên trên URL Module Store, trả JSON ra stdout | 0 |
| Danh sách plugin | `ko module plugins` | Các thư mục plugin đã quét được | 0 |
| Phiên bản | `ko --version` | In phiên bản compiler | 0 |
| Trợ giúp | `ko --help` (hoặc `-h`) | In trợ giúp | 0 |
| Completion | `ko --generate-completion <bash|zsh|fish>` | In script hoàn thành dòng lệnh cho shell | 0 |

Ngoài các lệnh trên, một executable đã đóng gói bằng `ko build` **bỏ qua toàn bộ argv** và chạy chương trình nhúng bên trong nó (xem Xây dựng độc lập).

## Luồng phân tích tham số

Thứ tự ưu tiên khi khởi động tiến trình `ko`:

1. **Chương trình nhúng (standalone):** nếu chính executable đang chạy chứa footer chương trình do `ko build` đóng gói, nó chạy chương trình đó ngay và không xem argv nữa.
2. **Không có đối số:** in hướng dẫn sử dụng và lỗi `No command specified` ra stderr, thoát 1.
3. **Cờ toàn cục:** `--version`, `--help`/`-h` xử lý ngay tại vị trí đối số đầu tiên.
4. **Lệnh con:** `module install`, `module list`, `module search`, `module plugins`, `run`, `build`, `repl`, `--generate-completion` vào nhóm `module`; `ko module` không kèm lệnh con hoặc lệnh con lạ dưới `module` là lỗi sử dụng (stderr, thoát 1) - mỗi lệnh tiêu thụ các đối số còn lại của nó theo cú pháp riêng; thiếu đối số bắt buộc là lỗi sử dụng (stderr, thoát 1).
5. **Mặc định:** đối số đầu tiên không khớp lệnh nào được coi là đường dẫn file `.ko` và chạy trực tiếp (đó là lý do `ko file.ko` và `ko run file.ko` tương đương nhau).

**Quyết định thiết kế:** chỉ đối số đầu tiên sau tên lệnh được tiêu thụ; các đối số thừa sau đó bị bỏ qua như bản hiện tại (chương trình `.ko` không có argv theo ngữ nghĩa của ngôn ngữ, nên không có đường truyền dữ liệu nào bị mất). Một đối số bắt đầu bằng `-` mà không khớp lệnh/cờ nào được coi là lỗi sử dụng ở bản đích (stderr + thoát 1) thay vì rơi xuống đường dẫn file như bản hiện tại.

### Đầu ra và luồng chuẩn

- Trợ giúp, phiên bản, kết quả `module list`/`module search`, script completion và toàn bộ dữ liệu chương trình in ra **stdout**.
- Lỗi sử dụng lệnh, chẩn đoán biên dịch/chạy và thông điệp lỗi của các lệnh quản lý thư viện in ra **stderr**.
- Chương trình `.ko` dùng stdin của tiến trình cho `<input>`; ở chế độ `repl`, cùng stdin đó là nơi đọc lệnh tương tác (xem REPL).

## Chạy chương trình: mặc định, `run` và inline

- `ko <file.ko>` và `ko run <file.ko>` làm đúng một việc: đọc file, biên dịch, chạy, và truyền mã thoát của `executeCode` thành mã thoát tiến trình (bảng mã thoát ở dưới). Đọc file thất bại ở bản hiện tại thoát 1 mà không in thông điệp (**quyết định thiết kế** cho bản đích: in `Error: ...` kèm đường dẫn gây lỗi ra stderr trước khi thoát 1 - sửa điểm câm lặng này).
- Phân biệt file với mã inline của `run`: đối số được coi là đường dẫn file nếu nó kết thúc bằng `.ko` **hoặc** trỏ tới một file đang tồn tại; ngược lại toàn bộ đối số được coi là mã nguồn inline (tên nguồn hiển thị `<repl>`). Hệ quả cần biết: đoạn mã inline trùng tên một file đang tồn tại trong thư mục làm việc sẽ bị đọc như file đó.
- Tên nguồn truyền vào tầng thực thi là đường dẫn file như đã cho (hoặc `<repl>`/`<standalone>`) - đây là giá trị gốc của hiển thị tiến trình `file:main-function` (SPEC Phần XIII) khi một hàm đang chạy.

## REPL: `ko repl`

### Hành vi

- In banner `ko repl (type 'exit' to quit)` rồi lặp: hiện prompt chính `ko> ` khi khối đang tích lũy rỗng/đã trọn, prompt tiếp nối `... ` khi khối còn dang dở, đọc một dòng từ stdin và tích lũy.
- Một khối được coi là trọn khi ngoặc `[ ]`, `{ }`, `( )` cân bằng, không còn chuỗi/comment chưa đóng và không âm (quy tắc `blockComplete` hiện tại); khối dư dấu đóng làm khối không bao giờ trọn và chỉ bị bỏ khi EOF tới mà khối chưa trọn.
- Gõ đúng `exit` hoặc `quit` (sau khi cắt khoảng trắng hai đầu) trong trạng thái khối rỗng/trọn thì kết thúc phiên, in `bye` và thoát 0. EOF trên stdin: nếu khối đang tích lũy là khối trọn không rỗng thì chạy nốt khối đó rồi kết thúc.
- Mỗi khối trọn được chạy như một chương trình độc lập qua cùng đường biên dịch+thực thi với chạy file; lỗi của một khối in mã thoát của nó (`exit code: <n>`) ra stderr và phiên **tiếp tục** - lỗi không giết phiên.

### Quyết định về trạng thái phiên

**Quyết định thiết kế:** bản đích giữ **một môi trường thực thi dùng chung cho cả phiên** - khai báo biến/hàm/class ở một khối nhìn thấy được ở các khối sau, đúng kỳ vọng tương tác. Bản hiện tại chạy mỗi khối bằng một lần khởi tạo thực thi mới (`executeCode` tạo Executor riêng cho từng khối), nên trạng thái không sống qua các khối - điểm này cần thay khi cài đặt đích.

**Quyết định thiết kế về `<catch>` trong REPL:** handler không bền qua các khối dù khai báo thì bền - catch nội bộ của một khối chỉ quét khi khối đó đang chạy, và catch SECTION D toàn cục khai báo ở khối 1 chỉ bảo vệ khối 1 (mỗi khối là một đơn vị biên dịch riêng, xem `CATCH.md`); nó **không** bảo vệ các khối sau. Ngoại lệ duy nhất đi theo giá trị: catch trong thân hàm/phương thức là một phần của định nghĩa hàm nên hàm khai báo ở khối 1 vẫn giữ các catch của nó khi được gọi từ khối 2.

Lưu ý tương tác với `<input>` trong khối REPL: stdin dùng chung cho lệnh tương tác và cho `<input>` của chương trình trong khối, được tiêu thụ theo thứ tự thực thi - prompt `<input>` hiện trước khi đọc như thường lệ.

## Xây dựng executable độc lập: `ko build`

- `ko build <file.ko>` tạo một bản sao của chính executable `ko` tại `build/<tên-file-không-có-đuôi-.ko>`, kèm footer chứa độ dài + magic bytes và toàn bộ mã nguồn. Khi chạy, executable đích kiểm tra footer trước mọi xử lý argv và chạy mã nhúng với tên nguồn `<standalone>` (luồng khởi động ở mục Luồng phân tích tham số).
- **Quyết định thiết kế (sửa hành vi hiện tại):** `ko build` chỉ **kiểm tra biên dịch** (lex/parse và các kiểm tra tĩnh của đích) rồi đóng gói - không chạy chương trình. Bản hiện tại chạy thử toàn bộ chương trình bằng `executeCode` trước khi đóng gói và từ chối đóng gói khi mã thoát khác 0, tức là chương trình bị thực thi một lần ngay lúc build với mọi tác dụng phụ của nó; hành vi đó phải thay bằng kiểm tra không chạy.

## Quản lý thư viện: `module install`, `module list`, `module search`, `module plugins`

- `ko module install <tên>`: tải thư viện từ Module Store qua đường ống cài đặt ở SPEC VII.4 (truy vấn REST, clone, kiểm tra `.zip`, phân tích ngôn ngữ, biên dịch/liên kết, đăng ký scope, tự dọn khi thất bại). Tên thư viện không hợp lệ và mọi thất bại của đường ống in ra stderr và thoát 1; thành công thoát 0.
- `ko module list`: quét kho module **cục bộ** và in từng manifest dạng `tên v<phiên bản> [<ngôn ngữ>]` ra stdout; đây là danh sách những gì đã cài sẵn trên máy, khác với `ko module search` tra cứu trên URL và trả JSON.
- `ko module search <truy vấn>`: tra cứu Module Store theo tên trên URL (`KO_MODULE_STORE_URL` nếu đặt) và in kết quả ra stdout **dạng JSON** (mảng các đối tượng thư viện theo mẫu ở SPEC VII.4.B); truy vấn rỗng/thiếu là lỗi sử dụng thoát 1, thất bại truy vấn mạng cũng thoát 1 với thông điệp ở stderr.
- `ko module plugins`: quét các thư mục plugin quy ước `libs`, `.ko/plugins` trong thư mục làm việc và `$HOME/.ko/plugins`, in những gì tìm thấy; thư mục không tồn tại được bỏ qua lặng lẽ và lệnh vẫn thoát 0.
- **Quyết định thiết kế:** địa chỉ gốc Module Store mặc định có thể bị ghi đè bằng biến môi trường `KO_MODULE_STORE_URL`; không đặt biến này thì dùng địa chỉ mặc định trong SPEC VII.4. Tên thư viện truyền cho `ko module install` phải đúng mẫu tên đã kiểm tra ở tầng cài đặt - tên chứa ký tự ngoài mẫu là lỗi sử dụng thoát 1 trước khi chạm mạng.

## Trợ giúp, phiên bản và completion

- `--help`/`-h` in trợ giúp đầy đủ (danh sách lệnh và cú pháp) ra stdout, thoát 0; không có đối số lệnh in bản hướng dẫn ngắn kèm lỗi ra stderr, thoát 1 (xem Luồng phân tích tham số).
- `--version` in `ko <phiên bản>` ra stdout, thoát 0. Phiên bản lấy từ hằng số phiên bản compile vào của chính binary đang chạy.
- `--generate-completion <bash|zsh|fish>` in script hoàn thành dòng lệnh cho shell đã chọn ra stdout, thoát 0; thiếu shell hoặc shell không hỗ trợ là lỗi stderr thoát 1. Script sinh ra phải khớp đúng tập lệnh ở bảng Tổng quan tại thời điểm phát hành.

## Mã thoát

| Mã | Ý nghĩa | Trường hợp điển hình |
|----|---------|----------------------|
| 0 | Thành công | Chạy xong, trợ giúp/phiên bản/completion, cài/tìm/liệt kê thư viện thành công, REPL thoát sạch |
| 1 | Lỗi sử dụng hoặc lỗi IO ngoài chương trình | Không có lệnh, thiếu đối số lệnh, đọc file thất bại, cài/tìm/liệt kê thư viện thất bại, lỗi đọc trong REPL |
| 2 | Lỗi biên dịch | Lỗi lexer/parser (kèm vị trí dòng:cột) ở bất kỳ đường chạy chương trình nào |
| 3 | Lỗi runtime không bắt được | Lỗi thực thi do chương trình tự phát sinh không có `<catch>` khớp |
| 4 | Hết dữ liệu đầu vào | `<input>` gặp EOF ở trạng thái không bắt được (INPUT.md) |
| 5 | Lỗi mức tiến trình | Tràn ngăn xếp do đệ quy vô hạn chạm guard của runtime; hết bộ nhớ trong lõi runtime khiến không `<catch>` nào còn chạy được (xem `ABI.md` mục Xử lý lỗi) |

Mã thoát của quá trình chạy chương trình trong REPL không kết thúc phiên - nó chỉ được in ra stderr rồi phiên tiếp tục. Riêng mã 5 là ngoại lệ: đó là lỗi mức tiến trình nên tiến trình chết ngay và phiên REPL kết thúc cùng mã 5. Executable độc lập truyền thẳng mã thoát của chương trình nhúng theo cùng bảng trên.

## Ví dụ dòng lệnh

```bash
ko --version
ko --help

ko hello.ko
ko run hello.ko
ko run '[ <printf>^("hello\n") ]'   | mã inline là cả chương trình (gồm main block)
ko run '<printf>^("hello\\n")'

ko build hello.ko
./build/hello

ko module install MyLib
ko module list
ko module search My
ko module plugins

ko --generate-completion bash > ko-completion.bash
```

## Hàm/file chịu trách nhiệm (thiết kế đích)

| File đích | Trách nhiệm | Hàm/entrypoint thiết kế |
|-----------|-------------|-------------------------|
| `src/main.zig` | Entry tiến trình: ưu tiên standalone, khởi tạo arena/IO, truyền mã thoát thành mã tiến trình | `main`, `readStandaloneSource` |
| `src/cli.zig` (**file mới ở cây đích**) | Phân tích argv thành lệnh đã kiểm tra, xử lý lỗi sử dụng, in trợ giúp/phiên bản | `parseArgs`, `printHelp`/`printUsage` |
| `src/main.zig` (phần chạy chương trình) | Đọc file, đường biên dịch+thực thi dùng chung cho mọi đường chạy (file/inline/REPL/standalone) | `executeCode`, `readSourceFile`, `isFilePath` |
| `src/main.zig` (phần REPL) | Vòng lặp phiên: prompt, tích lũy khối trọn (`blockComplete`), chạy từng khối | `runRepl`, `blockComplete` |
| `src/main.zig` (phần đóng gói) | Kiểm tra biên dịch rồi đóng gói executable đứng một mình kèm footer | `buildStandalone` |
| `src/installer.zig` | Các lệnh quản lý thư viện phía cài đặt/tìm kiếm và quét kho cục bộ/plugin | `Installer.installLibrary`, `Installer.searchLibraries`, `scanModuleStore`, `scanPluginDir` |
| `src/main.zig` (phần completion) | Sinh script hoàn thành cho bash/zsh/fish | `generateBashCompletion`, `generateZshCompletion`, `generateFishCompletion`, `unsupportedShell` |

Ghi chú hiện trạng (không phải chuẩn đích): toàn bộ phân tích tham số và điều phối lệnh hiện nằm trong một hàm lớn `mainInner` ở `src/main.zig` (từ dòng 193) cùng các helper chạy chương trình trong cùng file - điểm chèn đã được chuẩn bị ở tầng `cli.zig` của cây đích (xem file-organization.md) nhưng chưa tách ra. Ba điểm khác bản đích cần sửa khi cài đặt: build hiện chạy thử chương trình trước khi đóng gói, REPL hiện khởi tạo thực thi mới cho từng khối nên trạng thái không bền qua khối, và đọc file thất bại hiện thoát 1 im lặng, và các lệnh quản lý thư viện ở trên là dạng đích - parser hiện tại vẫn nhận dạng cũ `-install`/`-list`/`-search`/`-plugins` ở `args[1]`, đổi sang nhóm `module` bỏ gạch đầu là việc sửa `mainInner`/`cli.zig` khi cài đặt.

## Checklist kiểm thử CLI

1. Phân tích tham số: không đối số, từng lệnh thiếu đối số bắt buộc, từng cờ toàn cục, đối số lạ bắt đầu bằng `-` - đúng kênh ra (stdout/stderr) và mã thoát theo bảng.
2. Chạy chương trình: file `.ko`, file không đuôi `.ko` đang tồn tại, mã inline cho `run`, mỗi đường cho đúng mã thoát 0/2/3/4 theo kết quả của chương trình; đọc file thất bại thoát 1 kèm thông điệp ở stderr ở bản đích.
3. REPL: prompt chính/tiếp nối đúng theo trạng thái trọn khối; `exit`/`quit` chỉ kết thúc khi khối rỗng; EOF chạy nốt khối trọn cuối rồi in `bye`; lỗi một khối không giết phiên; ở bản đích, khai báo của khối trước nhìn thấy được ở khối sau.
4. Standalone: `ko build` không chạy chương trình khi đóng gói ở bản đích (không tác dụng phụ lúc build); binary đã đóng gói bỏ qua mọi argv và chạy chương trình nhúng với cùng bảng mã thoát.
5. Thư viện: `module install` tên hợp lệ/không hợp lệ, `module list` chỉ liệt kê kho cục bộ (không truy vấn URL), `module search` tra URL trả JSON, `module plugins` bỏ qua thư mục vắng mặt - đúng kênh ra và mã thoát cho từng trường hợp thành công/thất bại.
6. Trợ giúp/phiên bản/completion: `--help`/`-h`, `--version` in ra stdout thoát 0; completion cho cả ba shell in đúng script và thoát 0, shell sai/thiếu thoát 1 ở stderr.