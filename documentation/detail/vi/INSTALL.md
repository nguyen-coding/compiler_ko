# Cài đặt thư viện (`ko module install`) - Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần VII.4 (hệ thống quản lý thư viện bên ngoài) và ABI.md (hợp đồng nạp module). Đây là **thiết kế đích** cho quá trình cài đặt một thư viện về máy (bản chưa cài đặt xong): mọi quy tắc dưới đây là chuẩn thiết kế để cài đặt và kiểm thử đối chiếu, kể cả những điểm SPEC còn để mở đều được quyết định tường minh trong file này (đánh dấu **Quyết định thiết kế**). File liên quan: dùng module sau khi cài xem `IMPORT.md`; các lệnh `module list/search/plugins` xem `CLI.md`; tổ chức file xem `file-organization.md`.

## Tổng quan: đường ống cài đặt

`ko module install <tên>` tải một thư viện từ Module Store về kho cục bộ của workspace, biên dịch nó thành thư viện dùng chung theo hợp đồng ABI, và đăng ký nó vào kho để các chương trình import được ngay sau đó. Đường ống tự động gồm các bước sau (theo luồng ở SPEC VII.4.C):

```text
1. Validate tên thư viện
2. Truy vấn Module Store: GET <base>/api/module/<tên> -> lấy githubLink
3. git clone repo vào thư mục tạm riêng
4. Kiểm tra gói: phải chứa đúng một file .zip của thư viện
5. Validate các mục trong .zip, rồi giải nén
6. Phân tích gói: đọc module.json, xác định ngôn ngữ/bộ biên dịch đã đăng ký
7. Biên dịch/liên kết thành thư viện dùng chung của module
8. Đăng ký vào kho cục bộ; dọn thư mục tạm (thất bại ở bất kỳ bước nào cũng tự dọn)
```

Mọi thất bại của đường ống đều là lỗi ở **tầng CLI** (thông điệp ra stderr, thoát 1 - xem CLI.md mục Mã thoát), không phải lỗi `.ko` bắt được bằng `<catch>`: cài đặt là việc của người vận hành dòng lệnh, không phải của chương trình đang chạy.

## Bước 1: Validate tên thư viện

- Tên được truyền cho `ko module install <tên>` phải khớp mẫu tên một thư viện: không rỗng, chỉ chứa ký tự chữ/số/gạch dưới/gạch ngang, và không chứa dấu chấm hay đường dẫn (**quyết định thiết kế**, khớp bộ kiểm tra tên hiện có ở tầng CLI).
- Tên không hợp lệ là lỗi sử dụng: in ra stderr và thoát 1 **trước khi chạm mạng** - không có truy vấn REST, không có clone nào được khởi động với tên chưa qua validate.
- Tra cứu theo tên phân biệt hoa thường như đúng tên đã đăng ký trên store.

## Bước 2: Truy vấn Module Store

- Gửi `GET <base>/api/module/<tên>` với `<base>` là `KO_MODULE_STORE_URL` nếu đặt, ngược lại là địa chỉ mặc định trong SPEC VII.4.B. Store công khai cho các truy vấn này - không cần khóa API (**quyết định thiết kế** giữ nguyên như ghi chú đồng bộ trong SPEC XI: không nhúng khóa nào vào binary hay mã nguồn).
- Phản hồi chứa siêu dữ liệu thư viện, trong đó trường `detail.githubLink` là địa chỉ kho nguồn để clone ở bước 3. Thiếu trường này, phản hồi không phải JSON hợp lệ, HTTP lỗi, hoặc thư viện không tồn tại (404) đều dừng đường ống tại đây với thoát 1 - chưa có thư mục tạm nào được tạo ngoài bước chuẩn bị cục bộ.
- Chính truy vấn này (danh sách theo từ khóa) cũng là nền của `ko module search` - search chỉ đọc phản hồi dạng JSON từ endpoint danh sách và in ra stdout, không tải hay cài gì (xem CLI.md).

## Bước 3: Clone vào thư mục tạm

- Clone toàn bộ repo tại `githubLink` bằng `git clone` vào một thư mục tạm **duy nhất của lần cài này** (`/tmp/.ko_temp_<dấu thời gian>` ở bản hiện tại; **quyết định thiết kế**: thư mục tạm theo hệ điều hành của tiến trình, mọi thành phần đường dẫn đều do tiến trình tự sinh, không lấy từ dữ liệu ngoài).
- Lệnh clone chạy với giới hạn thời gian (30 giây ở bản hiện tại): quá hạn, clone thất bại hoặc repo không truy cập được đều dừng đường ống, dọn toàn bộ thư mục tạm và thoát 1.
- Thư mục tạm là vùng làm việc kín của lần cài: không file nào ngoài đường ống đọc/ghi vào nó trong lúc cài.

## Bước 4: Kiểm tra gói `.zip`

Đúng hai trường hợp, kiểm tra trên **toàn bộ cây thư mục đã clone**:

- **Có `.zip`:** giữ lại **chỉ** file `.zip` của thư viện, xóa mọi file/thư mục còn lại trong thư mục tạm (**quyết định thiết kế**: nếu có nhiều file `.zip` thì lần cài thất bại - một gói chỉ được chứa đúng một file `.zip` của thư viện).
- **Không có `.zip`:** hủy toàn bộ dữ liệu đã clone và dừng ngay với thoát 1. Một repo không đóng gói thư viện thành `.zip` không được cài đặt dù nội dung của nó có biên dịch được hay không.

## Bước 5: Validate và giải nén `.zip`

- Trước khi giải nén, kiểm tra **đường dẫn trong từng mục của `.zip`**: mục tuyệt đối hoặc chứa `..` thoát khỏi thư mục đích khiến lần cài thất bại và toàn bộ thư mục tạm bị dọn (chống zip-slip).
- Giải nén vào thư mục con `extracted` riêng trong thư mục tạm; từ đây đường ống chỉ làm việc với cây đã giải nén.

## Bước 6: Phân tích gói

- Đọc `module.json` ở gốc cây đã giải nén (đích đến cuối cùng của bước 8): các trường tối thiểu là `name`, `version`, `language` (và `builtin` - tùy chọn, mặc định false) - đúng các trường mà `ko module list` quét và hiển thị. Thiếu file, JSON hỏng hoặc thiếu trường bắt buộc là thất bại của lần cài.
- Xác định **bộ biên dịch** từ trường `language` (và `compiler` nếu manifest có khai báo): chỉ các ngôn ngữ có bộ biên dịch đã đăng ký trong build của toolchain mới được chấp nhận; ngôn ngữ không đăng ký là thất bại của lần cài kèm thông điệp nêu rõ ngôn ngữ đã gặp (**quyết định thiết kế**).

## Bước 7: Biên dịch/liên kết

- Biên dịch module theo bộ biên dịch đã xác định thành thư viện dùng chung xuất khẩu đúng hợp đồng ABI (init + bảng xuất khẩu, xem ABI.md), với giới hạn thời gian cho từng lệnh con (30 giây ở bản hiện tại).
- Lệnh con thất bại hoặc quá hạn dừng đường ống: thư mục tạm bị dọn, kho cục bộ giữ nguyên như trước lần cài (kể cả khi đang cài lại một tên đã có - **quyết định thiết kế**: bản cũ chỉ bị thay sau khi bản mới cài thành công toàn bộ).
- Sau biên dịch, kiểm tra sơ bộ thư viện sinh ra mở được và bảng xuất khẩu đọc được ở mức tiêu đề (tên/phiên bản ABI) trước khi đăng ký - thư viện không đạt kiểm tra này bị coi như biên dịch thất bại.

## Bước 8: Đăng ký vào kho cục bộ

- Sao chép thư mục module đã biên dịch kèm `module.json` vào kho cục bộ của workspace: bản hiện tại là `src/module/<tên>/` trong thư mục làm việc hiện tại (đúng nơi `ko module list`/khởi động chương trình quét manifest), cây đích là `src/modules/<tên>/` (xem file-organization.md) - một lần cài chỉ ghi vào đúng một trong hai vị trí theo cây đang dùng của workspace, không ghi cả hai.
- Đăng ký hoàn tất khi manifest đã nằm trong kho và thư viện dùng chung của nó mở được từ vị trí mới; từ lúc này `@import($<Tên>)~<alias>` trong chương trình biên dịch được sẽ phân giải tới module vừa cài (xem IMPORT.md).
- Dọn thư mục tạm ở mọi kết cục thành công/thất bại. In thông điệp thành công ra stdout và thoát 0.

## Cài lại, cập nhật và các lệnh liên quan

- **Cài lại cùng tên:** chạy lại đường ống từ đầu; bản mới chỉ thay bản cũ ở bước 8 khi đã thành công toàn bộ - thất bại giữa chừng giữ nguyên bản cũ đang dùng được. Không có cờ phiên bản trong cú pháp hiện tại (**quyết định thiết kế**: tên thư viện trên store luôn là bản mới nhất của nó).
- **`ko module list`** không thuộc đường ống này: nó chỉ quét manifest trong kho cục bộ và in ra, không chạm mạng (CLI.md).
- **`ko module search <truy vấn>`** chỉ tra cứu danh sách trên URL và trả JSON ra stdout, không tải/cài gì (CLI.md).
- Không có lệnh gỡ cài đặt (uninstall) trong thiết kế hiện tại (**quyết định thiết kế**): muốn gỡ một module, xóa thư mục của nó trong kho cục bộ bằng tay.
- `ko module install` không tự sửa mã nguồn chương trình nào: sau khi cài, người dùng tự thêm dòng `@import` vào chương trình của mình.

## Thất bại và thông điệp

| Giai đoạn | Thất bại điển hình | Kết quả |
|-----------|---------------------|---------|
| Validate tên | Tên rỗng/chứa ký tự ngoài mẫu | Stderr + thoát 1, chưa chạm mạng |
| Truy vấn store | Không kết nối được, 404, phản hồi hỏng, thiếu `githubLink` | Stderr + thoát 1, không có thư mục tạm cần dọn |
| Clone | Repo không truy cập được, clone quá hạn hoặc thất bại | Dọn thư mục tạm, stderr + thoát 1 |
| Kiểm tra gói | Không có `.zip`; nhiều `.zip` | Dọn toàn bộ dữ liệu đã clone, stderr + thoát 1 |
| Validate `.zip` | Mục zip thoát thư mục đích (zip-slip) | Dọn thư mục tạm, stderr + thoát 1, không giải nén |
| Phân tích gói | Thiếu `module.json`/thiếu trường bắt buộc; ngôn ngữ không có bộ biên dịch đã đăng ký | Dọn thư mục tạm, stderr nêu rõ nguyên nhân + thoát 1 |
| Biên dịch | Lệnh con lỗi/quá hạn; thư viện sinh ra không mở được/không đọc được bảng xuất khẩu | Dọn thư mục tạm, giữ nguyên bản cũ nếu có, stderr + thoát 1 |
| Đăng ký | Không ghi được vào kho cục bộ | Dọn thư mục tạm, stderr + thoát 1 |

## Hàm/file chịu trách nhiệm (thiết kế đích)

| File đích | Trách nhiệm | Hàm/entrypoint thiết kế |
|-----------|-------------|-------------------------|
| `src/installer.zig` | Toàn bộ đường ống cài đặt: validate tên, truy vấn chi tiết thư viện, clone, kiểm tra/giữ `.zip`, validate+giải nén, đăng ký vào kho, tự dọn khi thất bại | `Installer.installLibrary`, `Installer.searchLibraries`, `cloneRepo`, `validateZipEntries`, `runCommand` (có timeout) |
| `src/import_subsystem/module_store.zig` | Client REST của Module Store dùng chung cho cài đặt và tìm kiếm: dựng URL từ base cấu hình, gửi GET, đọc JSON | `fetchLibraryDetail`, `fetchLibraryList` |
| `src/import_subsystem/loader.zig` | Mở thư viện đã cài, kiểm tra phiên bản ABI và bảng xuất khẩu ở lần dùng đầu (cũng là kiểm tra sau biên dịch ở bước 7) | `loadModule` phía kiểm tra |
| `src/main.zig` | Điều phối lệnh `ko module install` (đọc tên, gọi installer, ánh xạ kết quả thành mã thoát), quét kho cục bộ cho `ko module list` | nhánh lệnh trong dispatch, `scanModuleStore`, `scanPluginDir` |
| `src/semantic/resolver.zig` | Phía chương trình: phân giải manifest của module đã cài khi xử lý `@import` (xem IMPORT.md) | `resolveImport` phía kho cục bộ |

Ghi chú hiện trạng (không phải chuẩn đích): đường ống đã có trong `src/installer.zig` - hằng số base `https://ko-lang.ai.studio` (dòng 3), thư mục tạm `/tmp/.ko_temp_<mốc thời gian>` (12), truy vấn danh sách ở `/api/module` (65) và chi tiết ở `/api/module/<tên>` (133), clone bằng `git clone` (209), validate zip (331) rồi giải nén vào `<temp>/extracted`, đăng ký vào `src/module/<tên>` kèm `module.json` (314-319), và `runCommand` có timeout 30 giây (358). Các điểm khác thiết kế đích trong file này: lệnh CLI hiện tại vẫn là dạng cũ `-install` ở `args[1]` (xem ghi chú ở CLI.md), thư mục tạm còn cố định đường dẫn `/tmp` kiểu Unix, và bước biên dịch chưa có vòng kiểm tra mở-thư-viện trước khi đăng ký như bước 7 mô tả.

## Checklist kiểm thử cài đặt

1. Validate: tên rỗng/chứa `/`, `.` hoặc ký tự ngoài mẫu bị từ chối trước mọi truy vấn mạng (kiểm bằng không có yêu cầu nào được gửi).
2. Truy vấn: thư viện tồn tại lấy đúng `githubLink`; 404, store không kết nối được, phản hồi thiếu trường đều thoát 1 ở stderr mà không tạo thư mục tạm sót lại.
3. Clone/gói: repo không có `.zip` bị hủy toàn bộ; repo có đúng một `.zip` giữ lại mỗi file đó; hai `.zip` bị từ chối; clone quá hạn bị dừng đúng giới hạn.
4. Bảo mật zip: `.zip` chứa mục `../` thoát thư mục đích bị từ chối trước khi giải nén, thư mục tạm bị dọn sạch.
5. Phân tích/biên dịch: thiếu `module.json` hoặc trường bắt buộc, ngôn ngữ không đăng ký, lệnh biên dịch lỗi/quá hạn đều thoát 1 với thông điệp nêu giai đoạn; thư viện sinh ra không mở được bị từ chối ở vòng kiểm tra trước đăng ký.
6. Đăng ký: cài thành công thì `ko module list` thấy ngay module mới và chương trình `@import` nó chạy được; cài lại thất bại giữ nguyên bản cũ đang dùng được; mọi kết cục đều không còn thư mục tạm.