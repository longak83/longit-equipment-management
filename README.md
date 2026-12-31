# Quản trị hành chính — Hệ thống quản trị nội bộ

© 2026 Quản trị hành chính.

Ứng dụng nội bộ quản lý tài sản, thiết bị, bảo trì, dịch vụ thuê ngoài, điện nước và tài khoản người dùng. Giao diện web tĩnh dùng Supabase Auth, PostgreSQL/RLS và Supabase Edge Functions cho các thao tác quản trị đặc quyền.

## Hiện đã có trong bộ mã nguồn
- `index.html`: giao diện Quản trị hành chính, đăng nhập Supabase Auth, danh mục tài sản và trang quản lý tài khoản chỉ dành cho Admin.
- `supabase/schema.sql`: schema PostgreSQL và RLS cho các bảng nghiệp vụ; vai trò `admin`, `editor`, `viewer`.
- `supabase/migrations/20261028_admin_user_management.sql`: khóa quyền tự nâng vai trò, chỉ Admin được quản trị bảng vai trò.
- `supabase/functions/admin-users/index.ts`: Edge Function bảo vệ bằng JWT + kiểm tra vai trò Admin, dùng service-role key chỉ ở phía server để tạo tài khoản, đổi vai trò, vô hiệu hóa/kích hoạt và liệt kê tài khoản.
- Không nhúng dữ liệu tài sản thật vào mã nguồn. Khi chưa cấu hình Supabase, ứng dụng không ghi dữ liệu và không giả lập đăng nhập.

## Triển khai

### 1. Tạo Supabase project
1. Tạo project tại https://supabase.com/.
2. Mở **SQL Editor → New query**, dán toàn bộ `supabase/schema.sql`, chạy một lần.
3. Vào **Project Settings → API** (hoặc Connect), lấy **Project URL** và **publishable key/anon key**.
4. Mở `index.html`, tìm hai dòng đầu phần script:
   ```js
   const SUPABASE_URL='';
   const SUPABASE_ANON_KEY='';
   ```
   Điền URL và publishable/anon key. Chỉ dùng key công khai dành cho frontend; tuyệt đối không dùng `service_role`/secret key trong trình duyệt.

### 2. Cấp quyền Admin đầu tiên
1. Tạo tài khoản đầu tiên trong **Supabase → Authentication → Users → Add user**.
2. Trong SQL Editor, cấp vai trò Admin bằng email đã tạo (thay email mẫu):
   ```sql
   insert into public.user_roles(user_id, role)
   select id, 'admin' from auth.users where lower(email) = lower('admin@example.com')
   on conflict (user_id) do update set role = 'admin';
   ```
3. Chỉ thực hiện bootstrap này cho tài khoản quản trị tin cậy đầu tiên. Không cho người dùng tự đăng ký hoặc tự cập nhật vai trò.
4. Chạy migration `supabase/migrations/20261028_admin_user_management.sql` trong **SQL Editor** của project hiện có.

### 3. Triển khai Edge Function quản lý tài khoản
1. Cài đặt và đăng nhập Supabase CLI, liên kết đúng project ID.
2. Đảm bảo secret `SUPABASE_SERVICE_ROLE_KEY` có trong môi trường Edge Functions của project. Lấy key từ Supabase Dashboard; **không commit key vào repository, không đưa vào `index.html`**.
3. Từ thư mục repository, triển khai:
   ```bash
   supabase functions deploy admin-users
   ```
4. Xác nhận Function `admin-users` đã deploy thành công trong Supabase Dashboard.
5. Đăng nhập bằng Admin trên website để mở **Tài khoản người dùng**. Admin có thể tạo user với email, mật khẩu ban đầu (tối thiểu 8 ký tự) và vai trò Admin/Editor/Viewer.
6. Gửi mật khẩu ban đầu qua kênh riêng an toàn và yêu cầu người dùng đổi mật khẩu sau lần đăng nhập đầu tiên. Hiện ứng dụng không tự gửi email mời hoặc tự ép đổi mật khẩu.

**Lưu ý bảo mật:** không tạo chức năng đăng ký công khai. Chỉ Admin được phép cấp vai trò. RLS phải được kiểm thử trên dữ liệu thật; không bật đọc công khai mặc định cho dữ liệu nội bộ.
1. Giải nén ZIP.
2. Trong repository `longak83/longit-equipment-management`, upload `index.html`, `README.md` và thư mục `supabase` (các file nằm ở root repository, không để lồng thêm thư mục `longit-v2`).
3. Commit lên nhánh `main`.
4. Vào **Settings → Pages → Deploy from a branch → `main` → `/(root)` → Save**.
5. Địa chỉ dự kiến: `https://longak83.github.io/longit-equipment-management/`. Trang quản lý tài khoản chỉ hiện với Admin; thao tác đặc quyền được xác thực lại trong Edge Function.

## Mô hình dữ liệu
- `assets`: dữ liệu tài sản chung; mã tài sản duy nhất.
- `asset_categories`, `asset_attribute_definitions`, `asset_attribute_values`: nhóm và thuộc tính mở rộng.
- `maintenance_records`: sự cố, sửa chữa, bảo trì, kiểm định.
- `asset_assignments`, `asset_transfers`: bàn giao và điều chuyển.
- `departments`, `locations`: danh mục tổ chức/vị trí.
- `profiles`, `user_roles`: hồ sơ và phân quyền người dùng.
- `audit_logs`: nhật ký thay đổi cho bảng tài sản.
- `module_permissions`: phân quyền theo module và thao tác; hiện triển khai cho module phương tiện (xem/thêm/sửa/xóa mềm/xuất báo cáo).
- Nhật ký bất biến cho tài sản, đăng kiểm/bảo hiểm, hồ sơ sửa chữa và thay đổi phân quyền module; lưu dữ liệu trước/sau và actor.
- Xóa mềm hồ sơ xe và hồ sơ sửa chữa; Admin có thể xem hồ sơ xe đã xóa và khôi phục từ danh mục tài sản.

### 4. Phân quyền module phương tiện và nhật ký thao tác
1. Chạy migration `supabase/migrations/20261029_vehicle_permissions_audit_soft_delete.sql` trong **Supabase SQL Editor** sau khi các migration về tài sản, tài khoản và `vehicle_details` đã được áp dụng.
2. Trong **Tài khoản người dùng**, bấm **Quyền phương tiện** ở tài khoản cần phân công, rồi chọn quyền xem/thêm/sửa/xóa mềm/xuất báo cáo. Khi đã có cấu hình riêng cho module `vehicles`, các quyền này thay thế quyền Editor mặc định đối với dữ liệu ô tô.
3. Xóa hồ sơ xe là xóa mềm; dữ liệu vẫn còn trong database và audit log. Admin có thể bật **Hiện hồ sơ đã xóa** để khôi phục.
4. Hồ sơ sửa chữa của xe cũng hỗ trợ xóa mềm; nhật ký lưu người thao tác, thời điểm và bản ghi trước/sau. Không cấp quyền ghi trực tiếp vào `audit_logs`.
5. Migration chỉ được thêm vào repository; **chưa tự chạy trên Supabase**. Chạy migration trên đúng project trước khi sử dụng các nút mới.

## Kiểm tra trước khi sử dụng thật
- Thử bằng ba tài khoản `admin`, `editor`, `viewer`; xác nhận viewer không thể ghi dữ liệu ngay cả khi gọi API trực tiếp.
- Xác nhận người không phải Admin nhận HTTP 403 từ Edge Function; không thể tự nâng vai trò qua REST API.
- Kiểm tra tạo tài khoản, email trùng, mật khẩu yếu, đổi vai trò, vô hiệu hóa/kích hoạt và bảo vệ Admin cuối cùng.
- Kiểm tra audit log, sao lưu và khôi phục dữ liệu.
- Tên hiển thị hiện tại là **Quản trị hành chính**; tên repository/URL GitHub vẫn là `longit-equipment-management` để không làm hỏng đường dẫn website.


### Tên đăng nhập nội bộ
- Admin tạo tài khoản bằng tên đăng nhập ngắn (3–32 ký tự: chữ không dấu, số, dấu chấm, gạch dưới hoặc gạch ngang).
- Hệ thống ánh xạ tên đăng nhập sang định danh Supabase nội bộ `username@longit.local`; nhân viên chỉ cần nhập tên đăng nhập khi tạo và đăng nhập.
- Tài khoản email hiện có tiếp tục đăng nhập bằng email như trước.


### Quản lý tài khoản — các chức năng bổ sung
- Trong trang tài khoản, Admin có thể sửa họ tên/tên đăng nhập hoặc email, đặt lại mật khẩu, thay đổi vai trò, vô hiệu hóa/kích hoạt và lưu trữ/khôi phục tài khoản.
- Lưu trữ sẽ khóa đăng nhập nhưng không xóa hồ sơ nghiệp vụ; thao tác được ghi vào nhật ký. Không thể lưu trữ Admin cuối cùng đang hoạt động.
- Phân quyền module cho phép cấu hình xem/thêm/sửa/xóa/xuất cho Phương tiện, Tài sản & thiết bị, Sửa chữa/bảo trì, Dịch vụ thuê ngoài, Điện nước, Báo cáo và Nhập dữ liệu.
- Lưu ý: cấu hình quyền hiện được thực thi trực tiếp bởi RLS cho module Phương tiện. Với các module còn lại, cần bổ sung và kiểm thử các chính sách RLS cụ thể cho từng bảng trước khi coi phân quyền đó là giới hạn bảo mật có hiệu lực.
- Edge Function dùng secret key mặc định từ `SUPABASE_SECRET_KEYS`; không đưa khóa bí mật vào mã frontend.


### 5. Thực thi phân quyền module tại cơ sở dữ liệu
1. Sau khi các migration nền đã được áp dụng, chạy `supabase/migrations/20261030_enforce_module_permissions.sql` trong Supabase SQL Editor.
2. Migration áp dụng quyền Xem/Thêm/Sửa/Xóa cho các module Phương tiện, Tài sản & thiết bị, Sửa chữa/bảo trì, Bản quyền & gia hạn, Dịch vụ thuê ngoài và Điện nước tại RLS; các API trực tiếp cũng chịu cùng chính sách.
3. Khi Admin lưu cấu hình quyền module cho một tài khoản, các quyền tương ứng trở thành cấu hình riêng của tài khoản đó. Tài khoản chưa có cấu hình riêng vẫn giữ hành vi tương thích Admin/Editor/Viewer hiện tại.
4. Quyền **Xuất** được lưu trong `module_permissions`, nhưng cần nối với từng nút xuất dữ liệu trên giao diện. RLS không có quyền xuất riêng; dữ liệu xuất vẫn phụ thuộc quyền đọc của module.
5. Sau khi chạy migration, kiểm thử bằng tài khoản Admin, Editor và Viewer; đặc biệt thử gọi API trực tiếp khi quyền Xem/Thêm/Sửa/Xóa bị tắt. Không chỉ dựa vào việc ẩn nút trên giao diện.


### 6. Nền tảng quản lý nhân sự và cơ cấu tổ chức
1. Chạy migration `supabase/migrations/20261211_hr_management_foundation.sql` trong Supabase SQL Editor.
2. Chạy tiếp `supabase/migrations/20261211_seed_company_org_structure.sql` để tạo 1 Cơ quan và 3 Xí nghiệp cùng các phòng/bộ phận lấy từ danh sách nhân sự đã cung cấp.
3. Mở **Nhân sự** sau khi đăng nhập. Admin/Editor có thể thêm, sửa, ngừng hoạt động/kích hoạt hồ sơ; Viewer chỉ xem.
4. Phạm vi BHLĐ được bật/tắt ở cấp phòng/bộ phận. Tắt phạm vi không xóa nhân viên hoặc lịch sử.
5. Thay đổi đơn vị/phòng ban được ghi vào `employee_assignment_history`. Hồ sơ nhân viên dùng mã nhân viên duy nhất; không xóa vật lý nhân viên đã có dữ liệu nghiệp vụ.
6. Danh sách nhân viên cá nhân chưa được đưa vào repository để tránh công khai dữ liệu nội bộ. Việc nhập 394 hồ sơ sẽ thực hiện trực tiếp qua chức năng nhập dữ liệu an toàn sau khi hoàn thiện ánh xạ cột.


### 7. Nhập danh sách nhân sự từ Excel
1. Chạy migration `supabase/migrations/20261212_hr_integrity_and_assignment_history.sql` sau hai migration nhân sự ở mục 6.
2. Đăng nhập Admin/Editor, mở **Nhân sự**, chọn tệp Excel/CSV và bấm **Xem trước & kiểm tra**.
3. Tệp cần có các cột tối thiểu: **Mã nhân viên, Họ và tên, Đơn vị, Phòng/Bộ phận**. Các cột Chức vụ, Phân loại lao động, Ngày vào làm là tùy chọn.
4. Chỉ các dòng hợp lệ mới được nhập. Mã nhân viên đã có sẽ cập nhật thông tin; mã mới sẽ tạo hồ sơ mới. Người không có trong tệp không bị xóa hoặc tự động nghỉ việc. Trạng thái đang làm/ngừng hoạt động hiện có được giữ nguyên khi cập nhật.
5. Hệ thống kiểm tra đơn vị và phòng/bộ phận có khớp nhau; lịch sử điều chuyển được ghi tự động trong cùng giao dịch cập nhật hồ sơ.
6. Chỉ nhập dữ liệu cần thiết cho quản lý BHLĐ. Không đưa CCCD, địa chỉ, số điện thoại, email cá nhân, thông tin BHXH hoặc dữ liệu nhạy cảm vào tệp nhập.


### 8. Điều chuyển nhân sự có ngày hiệu lực
1. Chạy migration `supabase/migrations/20261215_employee_transfer_effective_date.sql` sau các migration nhân sự ở mục 6–7.
2. Trong **Nhân sự**, dùng nút **Điều chuyển** để chọn đơn vị/phòng ban nhận, ngày hiệu lực và lý do hoặc số quyết định.
3. Hệ thống cập nhật đơn vị hiện tại và ghi lịch sử điều chuyển trong cùng giao dịch. Ngày hiệu lực tương lai chưa được hỗ trợ trong thao tác này; migration từ chối ngày tương lai để tránh cập nhật hồ sơ hiện tại trước thời điểm có hiệu lực.
4. Dùng nút **Lịch sử** để tra cứu các lần điều chuyển đã ghi nhận. Các bản ghi lịch sử cũ vẫn được giữ nguyên.
5. Sau điều chuyển, rà soát các kế hoạch BHLĐ đang ở trạng thái dự kiến. Phần cảnh báo và chốt lại danh sách nhân viên theo từng kế hoạch sẽ được hoàn thiện ở bước tiếp theo; hiện tại phần mềm không tự ý xóa dòng cấp phát.


### 9. Snapshot nhân sự và rà soát điều chuyển trong kế hoạch BHLĐ
1. Chạy migration `supabase/migrations/20261215_ppe_employee_snapshot_transfer_review.sql` sau migration điều chuyển nhân sự và các migration nền của kế hoạch BHLĐ.
2. Khi lưu phạm vi kế hoạch, hệ thống chụp danh sách nhân viên đang làm việc thuộc các phòng/bộ phận đã chọn, kèm mã, họ tên, đơn vị, bộ phận và nhóm định mức tại thời điểm chụp. Snapshot hiện có không bị ghi đè khi lưu lại bản nháp.
3. Với các kế hoạch nháp/đang rà soát đã tồn tại trước migration, hệ thống tạo snapshot nền theo dữ liệu hiện có tại thời điểm chạy migration; đây không phải dữ liệu lịch sử được khôi phục ngược.
4. Nếu nhân viên trong snapshot được điều chuyển khi kế hoạch còn ở trạng thái nháp/đang rà soát, hệ thống tự tạo một mục trong phần **Rà soát nhân sự có điều chuyển** của kế hoạch.
5. Người dùng có thể ghi nhận một trong ba phương án: giữ tại đơn vị cũ, chuyển theo đơn vị mới hoặc hủy dòng cấp phát. Quyết định được lưu cùng người xử lý và thời điểm.
6. **Lưu ý:** phiên bản này mới ghi nhận snapshot và quyết định rà soát; chưa tự động sửa số lượng hoặc phân bổ đã tính. Sau khi xử lý, cần kiểm tra và lưu lại số lượng/phân bổ trước khi chốt. Kế hoạch đã chốt không nhận cảnh báo điều chuyển mới và không bị tự động thay đổi.


## 10. Phân hệ Công tác phí
Phân hệ Công tác phí sử dụng cùng đăng nhập Longit và chỉ dành cho vai trò **Admin/Editor**.

### Cơ sở dữ liệu và kho chứng từ
1. Chạy migration `supabase/migrations/20261231_travel_expenses_module.sql` trong Supabase SQL Editor.
2. Migration tạo các bảng hồ sơ công tác phí, hóa đơn, người đi công tác, mẫu nội dung, file đính kèm và lịch sử file đã xuất; bật RLS cho các bảng mới.
3. Migration tạo bucket riêng tư `travel-expense-files` để lưu PDF/XML/ZIP/Excel và file Word/Excel đã xuất. Không đưa tệp chứng từ thật vào GitHub.
4. Chỉ Admin/Editor đọc và sửa hồ sơ; Editor chỉ sửa hồ sơ nháp. Admin có thể lưu trữ và quản trị hồ sơ.

### Python API nhập và xuất chứng từ
Frontend GitHub Pages không chạy Python. Dịch vụ API nằm tại `services/travel-expense-api` và cần được triển khai riêng bằng Docker:
1. Tạo dịch vụ Docker từ thư mục `services/travel-expense-api`.
2. Thiết lập biến môi trường:
   - `SUPABASE_URL`: URL Supabase của Longit.
   - `SUPABASE_ANON_KEY`: publishable/anon key công khai.
   - `CORS_ORIGINS`: danh sách origin được phép, mặc định gồm `https://longak83.github.io`.
3. Không cấu hình hoặc đưa service-role key vào dịch vụ này. API xác minh JWT và vai trò Admin/Editor bằng token người dùng; các thao tác lưu dữ liệu vẫn đi qua Supabase RLS.
4. Sau khi có URL HTTPS của API, điền URL gốc vào `travel-expenses-config.js`:
   ```js
   window.LONGIT_TRAVEL_EXPENSE_API_URL = "https://<your-travel-expense-api-host>";
   ```
5. Triển khai lại GitHub Pages. Endpoint kiểm tra tình trạng: `GET /health`.

### Chuyển dữ liệu từ bản local Antigravity
Trong phân hệ **Công tác phí**, chọn file `data/app_data.json` từ máy tính để nhập dữ liệu đang làm thành một hồ sơ mới. Bản local cũ không bị xóa hoặc chỉnh sửa. Các file PDF/XML gốc cần được tải lên trong hồ sơ nếu muốn lưu trữ lâu dài trên Supabase Storage.

**Giới hạn hiện tại:** PDF dạng ảnh scan không có lớp chữ/XML sẽ được cảnh báo để nhập bổ sung thủ công; dịch vụ không chạy OCR. Mẫu Word hiện giữ nguyên logic bản local: chỉ đưa hóa đơn ăn uống vào Giấy đề nghị thanh toán.
