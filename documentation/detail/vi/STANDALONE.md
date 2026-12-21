# Executable độc lập (Standalone) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần XVI (mô hình thực thi, liên kết native) và XVII.2 (file `standalone.zig` trong cây đích), mở rộng mục `ko build` của `CLI.md`. Đây là **thiết kế đích** cho artifact chạy độc lập của `.ko`: chương trình được biên dịch AOT thành binary native liên kết sẵn cùng thư viện runtime, kèm footer ở cuối file mang toàn văn mã nguồn phục vụ chẩn đoán. Các quy tắc dưới đây là chuẩn thiết kế để cài đặt/kiểm thử đối chiếu; điểm nào bản đóng gói hiện tại (sao chép binary compiler + nối source) khác đích được ghi rõ ở mục Hàm trong src. File liên quan: lệnh `build` và mã thoát xem `CLI.md`; khối chẩn đoán kèm vị trí nguồn xem `STDERR.md`; liên kết native xem `IR.md`/`ABI.md`; giới hạn đầu vào xem `INPUT.md`.

## Tổng quan

Một artifact standalone là **một file thực thi native duy nhất** chứa sẵn chương trình đã biên dịch (mã máy do backend sinh ra và liên kết cùng thư viện runtime) - người dùng chạy nó trực tiếp, không cần binary `ko` và không cần file `.ko` đi kèm. Cuối file có thêm **footer 16 byte** (độ dài payload + magic) đứng sau toàn bộ mã nguồn nhúng, với hai vai trò: nhận diện artifact lúc khởi động và cung cấp lại mã nguồn cho khối chẩn đoán (dòng nguồn + gạch span) khi chương trình lỗi. `ko build` là lệnh tạo artifact duy nhất; binary `ko` gốc không bao giờ mang footer.

| Khái niệm | Là gì |
|-----------|-------|
| Artifact | File thực thi native tại `build/<stem>` - chạy trực tiếp là chạy chương trình đã biên dịch trong nó |
| Payload | Toàn văn mã nguồn `.ko` đã đóng gói, nằm ngay trước footer, chỉ đọc lại cho chẩn đoán/chứng thực nguồn gốc chứ không biên dịch lại lúc chạy |
| Footer | 16 byte cuối file: `u64` little-endian độ dài payload + `u64` little-endian magic `0x4B4F5F5341414E44` (`KO_SSTAND`) |

## Cú pháp

- Lệnh đóng gói: `ko build <file.ko>` - đúng một đối số đường dẫn file nguồn; thiếu đối số là `UsageError [E2001]` thoát 1 như mọi lệnh CLI (xem `CLI.md`).
- Đường ra cố định `build/<tên-file-bỏ-đuôi-.ko>` trong thư mục hiện tại (`ko build hello.ko` ra `build/hello`); thư mục `build/` được tạo nếu chưa có. Không có tuỳ chọn đường ra ở v1 (**quyết định thiết kế** đã chốt) - muốn đặt tên khác thì đổi tên file nguồn khi build hoặc đổi tên artifact sau đó.
- Cấu trúc file artifact theo thứ tự: `<mã máy chương trình + runtime đã liên kết> <payload nguồn> <footer 16 byte>`. Bộ nạp của hệ điều hành bỏ qua phần đuôi nối thêm sau ảnh thực thi; chỉ mã tự đọc của artifact mới đụng vào payload/footer.

### Ví dụ

```bash
ko build hello.ko        # kiểm tra biên dịch + biên dịch AOT + liên kết + nối footer
./build/hello            # chạy chương trình đã biên dịch trong artifact, bỏ qua mọi argv
./build/hello --help     # vẫn chạy chương trình với stdin đó, --help không có tác dụng
```

## Logic đóng gói và khởi động

Đóng gói (`ko build <file.ko>`) chạy theo đúng thứ tự sau:

1. **Đọc nguồn:** đọc toàn văn file nguồn từ đối số; đọc thất bại là `FileError [E2002]` kèm đường dẫn, thoát 1 và không tạo artifact. Nguồn vượt giới hạn đọc của tầng CLI hiện tại (10 MB) cũng dừng ở bước này bằng cùng họ lõi `FileError` với gợi ý thu nhỏ file.
2. **Kiểm tra biên dịch:** chạy lex/parse và các kiểm tra tĩnh của đích trên toàn bộ nguồn; lỗi in khối chẩn đoán `E0001` ra stderr và thoát 2. Bước này **không chạy thử chương trình** (không tác dụng phụ lúc build) theo quyết định ở `CLI.md` - bản hiện tại đang chạy thử trước khi đóng gói là điểm phải sửa.
3. **Biên dịch AOT và liên kết:** backend sinh mã máy cho chương trình, liên kết cùng thư viện runtime thành ảnh thực thi hoàn chỉnh trong bộ nhớ; thất bại ở bước liên kết là `BuildFailed [E2007]` thoát 1.
4. **Nối payload và footer:** nối toàn văn nguồn rồi footer 16 byte (độ dài payload little-endian + magic) vào cuối ảnh; ghi file ra `build/<stem>` (tạo mới hoặc ghi đè artifact cũ cùng tên) và đặt quyền thực thi bằng API file của Zig trên các nền tảng hỗ trợ. Chỉ ghi ra đĩa sau khi mọi bước trên thành công - build thất bại không tạo artifact mới và không đụng vào artifact cũ còn nguyên vẹn.
5. **Báo cáo:** in ra stdout đúng một dòng `Built standalone: build/<stem>` và thoát 0. Mọi thông điệp khác (tiến trình con, chi tiết liên kết) chỉ xuất hiện trong dòng giải thích của khối `E2007` khi hỏng, không đổ thô ra stdout/stderr (xem `STDERR.md`).

Khởi động của mọi binary `ko`/artifact diễn ra theo đúng thứ tự sau:

1. **Đọc đuôi file của chính tiến trình:** đọc 16 byte cuối của file thực thi đang chạy để tìm magic; không thấy magic thì chạy như compiler `ko` bình thường (mọi lệnh CLI có hiệu lực).
2. **Footer hỏng là lỗi cứng (quyết định đã chốt):** thấy magic ở cuối file nhưng độ dài payload bằng 0 hoặc vượt quá dung lượng file thì in khối chẩn đoán `BuildFailed [E2007]` (dòng giải thích nêu file thực thi và tình trạng footer) ra stderr và thoát 1 - không lặng lẽ chạy như compiler như bản hiện tại.
3. **Standalone hợp lệ:** footer đúng định dạng thì vào chế độ standalone và **bỏ qua toàn bộ argv** (xem mục dưới) trước mọi xử lý dòng lệnh khác.
4. **Chạy chương trình đã biên dịch trong artifact** với tên nguồn `<standalone>`; mã thoát của chương trình truyền thẳng thành mã thoát tiến trình theo bảng ở `CLI.md` (gồm cả mã 5 mức tiến trình). Payload nguồn được giữ trong bộ nhớ chỉ để khối chẩn đoán trích dòng nguồn khi cần.

## Truyền dữ liệu vào chương trình standalone

- **argv bị bỏ qua hoàn toàn ở v1 (quyết định đã chốt):** chương trình standalone không đọc đối số dòng lệnh bằng bất kỳ cơ chế nào - truyền argv vào nó không phải lỗi nhưng cũng không có tác dụng, kể cả các cờ của compiler như `--help`/`--version` (chúng vẫn chạy chương trình nhúng).
- Ngôn ngữ `.ko` v1 không có cơ chế đọc argv: cách truyền dữ liệu vào chương trình (dù chạy bằng `ko` hay standalone) là qua `<input>`/stdin theo `INPUT.md`, qua file mà chương trình tự mở bằng module, hoặc xây dựng dữ liệu vào sẵn trong mã nguồn. Cơ chế `<argv>` cho các phiên bản sau là một file detail riêng (ví dụ `ARGS.md`) khi được thiết kế, không thuộc phạm vi file này.
- **Không dùng standalone làm compiler (quyết định đã chốt):** vì standalone bỏ qua argv và luôn chạy chương trình nhúng, nó không thể gọi lại các lệnh biên dịch (`build` tạo artifact lồng, `run`, `module install`...) từ bên trong. Mọi lệnh biên dịch/đóng gói phải chạy qua binary `ko` gốc (binary không mang footer); hệ quả là bài toán "nền đóng gói trùng footer cũ" không tồn tại ở mô hình AOT này - ảnh liên kết luôn là ảnh mới từ backend, không có payload cũ để cắt hay nối tiếp.

## Giới hạn kích thước và toàn vẹn

- Payload nguồn bị giới hạn bởi giới hạn đọc file ở bước đóng gói (10 MB của tầng CLI hiện tại) và bởi việc đọc ngược từ cuối file lúc khởi động (footer nằm đúng 16 byte cuối bất kể dung lượng artifact); artifact tự nó không có trách nhiệm kiểm tra tổng dung lượng ngoài việc footer phải khớp phần đuôi còn lại của file.
- Mã nguồn nằm trong artifact dưới dạng văn bản thuần ngay trước footer: **standalone không phải bảo vệ mã nguồn** - bất kỳ ai có file artifact cũng trích ra đọc được toàn văn chương trình. Đây là thiết kế phân phối tiện lợi, không phải đóng gói chống dịch ngược.
- Việc nối payload/footer sau ảnh thực thi làm mất hiệu lực mọi chữ ký số cấp file (nếu có) đè lên toàn bộ file; các nền tảng yêu cầu chữ ký trên toàn bộ ảnh phân phối cần ký lại sau bước đóng gói nếu muốn giữ đường phân phối đó.

## Hàm trong src chịu trách nhiệm

- `src/main.zig` (hiện tại): hằng `STANDALONE_FOOTER_MAGIC` (467, `0x4B4F5F5341414E44`); `buildStandalone` (472, tạo `build/`, sao chép binary compiler hiện tại làm nền (giới hạn đọc 512 MB), nối source + footer 16 byte little-endian (516-520), chạy `chmod +x` qua tiến trình con rồi in `Built standalone: {s}` ra stdout (529)); `readStandaloneSource` (537, đọc toàn bộ file thực thi rồi kiểm tra >= 16 byte, magic 8 byte cuối, payload_len khác 0 và không vượt dung lượng - sai thì coi như compiler thường); điểm vào standalone trước mọi xử lý argv (197-202, chạy `executeCode` với tên nguồn `<standalone>`); đường `ko build` hiện chạy thử chương trình trước khi đóng gói (khoảng 355-372). `readSourceFile` áp giới hạn đọc 10 MB cho file nguồn.
- Đích: `src/cli.zig` (phân phối lệnh `build` và điểm vào khởi động), `src/backend/standalone.zig` (ghi/đọc footer theo cấu trúc ở SPEC XVII.2), `src/backend/codegen.zig` (bước liên kết AOT tạo ảnh nền thay cho sao chép binary compiler).
- **Ghi chú đồng bộ đã biết:** bản hiện tại đóng gói bằng cách sao chép binary compiler và lúc chạy đọc source nhúng ra thực thi lại từ đầu, còn đích ở file này là binary AOT liên kết sẵn chương trình (payload chỉ còn cho chẩn đoán) với footer hỏng là lỗi cứng thoát 1 - hai khác biệt này là việc cài đặt đích, không mô tả hành vi hôm nay.

## Lỗi có thể xảy ra

| Lỗi | Kích hoạt bởi | Loại |
|-----|---------------|------|
| `FileError [E2002]` | File nguồn của `ko build` không đọc được (không tồn tại, không quyền, là thư mục) hoặc vượt giới hạn kích thước đọc | CLI, thoát 1, không tạo artifact |
| `SyntaxError [E0001]` | Kiểm tra biên dịch ở bước 2 của đóng gói thất bại; khối chẩn đoán in như chạy file thường | Biên dịch, thoát 2, không tạo artifact mới, artifact cũ nguyên vẹn |
| `BuildFailed [E2007]` | Liên kết AOT thất bại; ghi file `build/<stem>` thất bại (thư mục đích không ghi được...) | CLI, thoát 1 |
| `BuildFailed [E2007]` lúc khởi động | Artifact mang magic hợp lệ ở cuối file nhưng độ dài payload bằng 0 hoặc vượt dung lượng file | Khởi động, thoát 1, không chạy chương trình cũng không chạy CLI |
| Lỗi của chương trình nhúng | Chương trình đã biên dịch lỗi runtime/loại tiến trình như chạy bằng `ko` | Theo bảng mã thoát ở `CLI.md` (3/4/5), chẩn đoán dùng tên nguồn `<standalone>` |

## Ví dụ tổng hợp

```bash
ko build hello.ko
# Built standalone: build/hello

./build/hello
# Hello

./build/hello --help < in.txt
# Hello        (argv bị bỏ qua; in.txt là stdin cho <input> nếu chương trình đọc)

cp build/hello /tmp/x && printf 'tampered' >> /tmp/x && /tmp/x
# BuildFailed [E2007]
#     = corrupt standalone footer in '/tmp/x': payload length does not match file size
#     = hint: rebuild the artifact with 'ko build hello.ko' using the original ko binary
```

Kết quả kỳ vọng: build in đúng một dòng trên stdout và thoát 0; artifact chạy trực tiếp không cần `ko`; thêm argv chỉ bị bỏ qua; artifact bị nối thêm dữ liệu làm footer lệch vị trí (magic không còn ở đúng 16 byte cuối) sẽ khởi động như compiler thường nếu magic bị đẩy khỏi cuối — còn trường hợp magic còn ở cuối nhưng độ dài payload không khớp dung lượng thì thoát 1 với khối `E2007` như trên.

## Giới hạn đã biết

- Một artifact mang đúng một chương trình; không có cơ chế chọn chương trình lúc chạy (không có subcommand trong standalone), và không có cách để một artifact gọi lại compiler hay đóng gói artifact khác.
- Không có đường ra tuỳ chọn, không có nén payload và không có bảo vệ mã nguồn như mục Giới hạn kích thước đã nêu; đặt tên artifact khác `build/<stem>` phải làm thủ công sau khi build.
- Footer chỉ kiểm tra tính khớp độ dài/magic, không có checksum: sửa payload mà giữ nguyên độ dài thì artifact vẫn khởi động (với bản AOT, payload chỉ ảnh hưởng dòng nguồn trong chẩn đoán).

## Checklist kiểm thử

1. Đóng gói: `ko build <file.ko>` tạo đúng `build/<stem>` có footer hợp lệ (16 byte cuối đúng magic + độ dài), in `Built standalone: build/<stem>` ra stdout thoát 0; build không chạy thử chương trình (không tác dụng phụ) và build hỏng không tạo/sửa artifact.
2. Khởi động: binary không footer chạy mọi lệnh CLI; artifact hợp lệ bỏ qua toàn bộ argv (kể cả `--help`) và chạy chương trình đã biên dịch với mã thoát đúng bảng `CLI.md`; tên nguồn chẩn đoán là `<standalone>` và dòng nguồn trích đúng từ payload.
3. Footer hỏng: artifact có magic nhưng payload_len bằng 0/vượt dung lượng/thiếu cụt thì in khối `E2007` ra stderr và thoát 1, không chạy chương trình lẫn CLI.
4. Truyền dữ liệu: chương trình đọc stdin bằng `<input>` nhận dữ liệu khi chạy standalone như khi chạy bằng `ko`; truyền argv không đổi hành vi và không phát lỗi.
5. Không tự host: chạy `build` từ một artifact standalone không có tác dụng biên dịch nào (argv bị bỏ qua); mọi đóng gói mới đều xuất phát từ binary `ko` gốc không mang footer.