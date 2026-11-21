# Đóng góp và phát triển

## Môi trường

- Windows và PowerShell 7; GUI dùng WinForms có sẵn.
- Pester 6.2.0 được giữ nguyên bộ trong `config/PowerShell/Modules/Pester`.
- Test runner nạp bản Pester trong repo, không cần chạy installer hay cài module toàn máy.

## Cấu trúc cần giữ trong Git

- `windots-gui.ps1` và `start-gui.cmd` ở thư mục gốc: cửa sổ WinForms cho cài đặt, debloat, sao lưu và kiểm tra hệ thống kèm launcher double-click.
- `scripts/`: toàn bộ script và helper hỗ trợ (`install.ps1`, `backup.ps1`, `doctor.ps1`, `uninstall-app.ps1`, `app-inventory.ps1`, `debloat-app.ps1`, `debloat.cmd`, `common.ps1`, `debloat-catalog.ps1`, `gui-logic.ps1`, `gui-runner.ps1`).
- `config/`: cấu hình PowerShell, manifest `apps.json` (catalog + profile cài đặt) và dependency được đóng gói có chủ đích.
- `tests/`: test, helper và runner.
- `README.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, `.gitignore`, `.gitattributes`.

Kế hoạch sprint, cấu hình agent cá nhân và kết quả test không thuộc mã nguồn phát hành. Không đưa log, backup tạm hoặc thông tin xác thực vào commit. Không dùng `git clean` khi chưa kiểm tra các file chưa được theo dõi.

## Quy trình thay đổi

Theo mô hình nhánh trong README: `feature/*` từ `develop`; `release/*` và `hotfix/*` phục vụ phát hành. Trước khi commit:

```powershell
pwsh -NoProfile -File .\tests\Run-Tests.ps1
pwsh -NoProfile -File .\windots-gui.ps1 -SelfTest
git diff --check
git status --short
```

Kiểm tra diff, rồi chỉ stage các file thuộc thay đổi mong muốn. Mã mới trong `scripts/` và `tests/` phải được đưa vào commit; file chưa tracked không đồng nghĩa với file thừa.

## Quy ước triển khai và review

- GUI là wrapper gọi script hiện có. Lệnh xem trước phải khớp tham số thực thi.
- Giữ logic dựng tham số có thể kiểm thử độc lập; không chạy entrypoint GUI khi nạp hàm vào test.
- Thu stdout/stderr bất đồng bộ; không chặn UI thread và không đóng writer trước khi tác vụ copy kết thúc.
- Sau hộp thoại, kiểm tra lại danh tính tiến trình trước khi dừng hoặc đóng để tránh tác động tới lần chạy mới.
- Kiểm thử Apply bằng mock/stub; chỉ dùng Dry Run với script debloat thật. Dừng tiến trình không hoàn tác thay đổi.
- Quyền admin và phạm vi user phải được mô tả đúng. Restore point là best-effort; exit 0 không thay thế việc đọc cảnh báo.
- Launcher `.cmd` dùng ASCII và CRLF; không đổi định dạng tùy theo cấu hình Git cá nhân.
- Khi giao sub-agent, chia quyền sở hữu file rõ ràng; người tích hợp rà soát kết quả và chạy lại kiểm thử.

Suite chỉ ghi `testResults.xml` khi truyền `-EmitTestResult`; file này được Git bỏ qua và có thể xoá sau khi kiểm tra.
