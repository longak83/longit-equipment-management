# ERP Browser Bridge (read-only preview)

## Mục tiêu
Tiện ích Manifest V3 đọc bản phản hồi JSON mà chính ERP đã tải qua API `GetAllWithBriefLatest`, sau đó chỉ giữ các trường phục vụ đối chiếu nhân sự:
- Mã nhân viên
- Họ và tên
- ID/tên đơn vị
- ID/tên phòng ban
- ID/tên chức danh

Không đọc, lưu hoặc chuyển tiếp Authorization header, Bearer Token, Cookie, CCCD, ngày sinh, địa chỉ, điện thoại, email, BHXH hoặc dữ liệu lương.

## Cài thử trên Chrome/Brave
1. Tải thư mục `browser-extension` về máy.
2. Mở `chrome://extensions` (Brave: `brave://extensions`).
3. Bật Developer mode.
4. Chọn Load unpacked và chọn thư mục `browser-extension`.
5. Mở/ tải lại ERP, đăng nhập theo quy trình bình thường và mở màn hình danh sách nhân viên để ERP tự gọi API.
6. Mở Quản trị hành chính tại `https://longak83.github.io/longit-equipment-management/`.

## Giới hạn của bản thử nghiệm
Đây là cầu nối đọc dữ liệu và xem trước, chưa ghi vào Supabase. Dữ liệu tạm được giữ trong `chrome.storage.session` và mất khi phiên trình duyệt kết thúc. Không có chức năng tự đăng nhập ERP, không gọi API ERP chủ động và không tự làm mới token. Nếu ERP không tải API danh sách nhân viên trong phiên đó, tiện ích không có dữ liệu để chuyển tiếp.

## Lưu ý
Chỉ cài và sử dụng trên máy tính được phép truy cập ERP. Không chia sẻ thư mục tiện ích đã chỉnh sửa hoặc dữ liệu nhân sự ra ngoài phạm vi được công ty cho phép.
