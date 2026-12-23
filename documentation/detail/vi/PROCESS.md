# Hiển thị tiến trình ra terminal (Process) — Chi tiết

File chi tiết đồng hành với `SPECIFICATION.md` Phần XIII (hiển thị trong process manager) và mục chạy chương trình trong `CLI.md` (tên nguồn truyền vào tầng thực thi). File này ghi một quyết định hiển thị duy nhất: **tiêu đề tiến trình là một dòng, cập nhật tại chỗ khi hàm đang chạy thay đổi — không in thêm dòng nào ra terminal theo mỗi lần gọi/trả hàm.** Ngữ nghĩa lệnh và kênh ra vào thuộc `CLI.md` và `STDERR.md`; file này chỉ sở hữu dạng hiển thị của tiến trình.

## Tổng quan: hiện tại hiển thị như thế nào

Khi một binary đã tạo chạy, nó tự hiển thị trong process manager bằng định dạng một dòng `file:main-function` (SPEC Phần XIII). Ví dụ hai trạng thái của cùng một tiến trình:

| Trạng thái đang chạy | Hiển thị |
|---|---|
| Đang ở khối `main` | `test.ko:main` |
| Đã vào hàm `test_func` | `test.ko:main-test_func` |

Hiển thị này cho phép công cụ bên ngoài và debugger theo dõi file, main block hoặc hàm nào đang thực thi hiện tại.

## Nguồn tên hiển thị

- Phần gốc trước dấu `:` là **tên nguồn do `CLI.md` truyền vào tầng thực thi**: đường dẫn file như đã cho khi chạy file, hoặc `<repl>` khi chạy mã inline, hoặc `<standalone>` khi chạy artifact độc lập (`CLI.md` mục chạy chương trình).
- Phần `main` cố định cho khối chương trình chính; khi một hàm đang chạy, tên hàm hiện tại được nối thêm sau dấu `-` (`main-test_func`, SPEC Phần XIII).
- File này không định nghĩa lại cách phân loại file/inline hay cách đặt tên nguồn — quy tắc đó thuộc `CLI.md`; đổi tên nguồn ở `CLI.md` thì hiển thị ở đây đổi theo cùng giá trị gốc đó.

## Cập nhật tại chỗ, không ghi nhiều dòng liên tiếp

**Quyết định thiết kế:**

- Vào một hàm: hậu tố đang chạy đổi sang tên hàm đó trên **cùng một dòng** tiêu đề; hàm trả về: dòng quay lại `file:main`. Mỗi lần đổi trạng thái là một lần viết lại dòng hiện tại, không phải một dòng lịch sử mới.
- Việc đổi hàm **không in dòng nào** ra stdout hay stderr: tiêu đề tiến trình nằm ngoài hai kênh dữ liệu của chương trình, nên output chương trình giữ nguyên từng byte như thể không có hiển thị tiến trình.
- Hệ quả kiểm thử được: một chương trình gọi hàm lồng nhau nhiều lần vẫn chỉ có một dòng tiêu đề tại một thời điểm, và chụp stdout của chương trình không chứa bất cứ dòng hiển thị tiến trình nào.

## Tách kênh đầu ra

- **Tiêu đề tiến trình** (mục trên): chỉ để process manager/debugger quan sát trạng thái đang chạy; không phải dữ liệu.
- **stdout**: trợ giúp, phiên bản, kết quả lệnh quản lý thư viện và toàn bộ dữ liệu chương trình in ra — theo quy tắc kênh ở `CLI.md`.
- **stderr**: chẩn đoán biên dịch/chạy và lỗi lệnh — mẫu khối và mã `E####` thuộc `STDERR.md`. REPL in prompt và `exit code: <n>` theo quy tắc của `CLI.md`, không phải theo hiển thị tiến trình.

## Trạng thái hiện tại

Phần này là chuẩn thiết kế đích trong SPEC. Trong `src/` hiện tại chưa có mã đặt lại tiêu đề tiến trình (không có chỗ nào đổi `argv[0]` hay đặt tên tiến trình cho binary đã tạo) — binary chạy thật vẫn mang tên mặc định của file thực thi. Khi cài đặt đích, cơ chế đặt tiêu đề thuộc tầng chạy chương trình mà `CLI.md` mô tả (sau khi tên nguồn đã được truyền vào), với ngữ nghĩa một-dòng-tại-chỗ ở trên; file đích chịu trách nhiệm cụ thể xem mục tương ứng trong `CLI.md`.

## Kiểm thử

1. Chạy đường dẫn `main` -> vào hàm -> trả về: tiêu đề lần lượt là `file:main`, `file:main-<hàm>`, rồi quay lại `file:main` trên cùng một dòng.
2. Chụp stdout/stderr của chương trình có gọi hàm lồng nhau: không xuất hiện dòng hiển thị tiến trình nào trong dữ liệu ra.
3. Chạy inline và standalone: phần gốc của tiêu đề lần lượt là `<repl>` và `<standalone>` thay cho đường dẫn file.

---