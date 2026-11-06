# Changelog

Mọi thay đổi đáng chú ý của repo này được ghi ở đây.
Định dạng theo [Keep a Changelog](https://keepachangelog.com/vi/1.1.0/) và [Semantic Versioning](https://semver.org/lang/vi/).

## [Unreleased]

### Added

- `install.ps1`: **quay lại opencode v2** qua Scoop, tức revert thay đổi ở 1.2.0 (nơi opencode bị thay bằng DeepSeek Harness) — CLI `versions/opencode2` (lệnh `opencode`) và desktop `versions/opencode2-desktop`; bucket `versions` được thêm vào `$Buckets`. Không còn tải installer từ `opencode.ai`.

### Changed

- `README.md`: viết lại gọn hơn, bỏ các mô tả không còn đúng (chi tiết git flow cũ, SHA-512, phạm vi xoá Edge) và ghi rõ phạm vi của `-AllUsers`, `-Mirror`, `-RemoveEdgeProfile`.

### Removed

- `install.ps1`: bỏ **DeepSeek Harness** (tải installer từ `download.deepseek.com`, kiểm tra SHA-512, cài silent per-user) cùng shim lệnh `dsh` trong `~\.local\bin` và bước thêm thư mục đó vào PATH — đảo ngược thay đổi ở 1.2.0.
- `install.ps1`: tự gỡ các gói Scoop v1 `opencode` và `opencode-desktop` trước khi cài v2, đồng thời xoá các shim cũ `dsh`, `dsh.cmd`, `opencode`, `opencode.cmd` trong `%USERPROFILE%\.local\bin`.

### Fixed

- `install.ps1`: `-SymlinkConfig` không còn xoá mất profile gốc khi tạo symlink thất bại; file đang có luôn được sao lưu `*.bak.<thời-gian>` trước khi thay, và lỗi ở một file không dừng cả bước khôi phục.
- `install.ps1`: đọc feed cập nhật chịu được URL tương đối hoặc có dấu cách; version lạ bị từ chối trước khi dùng làm tên file tạm; kiểm tra exit code của installer và dùng tên file tạm ngẫu nhiên.
- `install.ps1`: chạy installer Scoop như một script riêng thay cho `Invoke-Expression`; bucket được suy ra từ danh sách app nên `-Apps` với bucket khác hoạt động; app cài lỗi được đưa vào danh sách thử lại.
- `install.ps1`: kiểm tra SHA-512 chạy được trên mọi PowerShell 7 (không phụ thuộc `[Convert]::FromHexString`) và so sánh hash phân biệt chữ hoa/thường.
- `backup.ps1`: `-Mirror` chỉ chạy khi đích nằm trong repo, tôn trọng các mẫu `*.bak*`/`*.log`/`*.tmp`; lỗi ở một file không làm hỏng cả bản snapshot; `-Destination` tương đối tính từ thư mục repo.
- `debloat-app.ps1`: bản provisioned được tra theo đúng identity (trước đây hầu như không bị xoá), lỗi truy vấn Appx được báo thay vì coi là "not installed", và script trả exit code 1 khi còn việc chưa xử lý.
- `debloat-app.ps1`: `-RemoveEdgeProfile` dùng được độc lập; gói Edge MSIX chỉ bị gỡ khi xoá dữ liệu, tránh mất bookmark/history ngoài ý muốn; `-IncludeXbox`/`-All` không còn gỡ `XboxIdentityProvider`/`Xbox.TCUI`; lỗi ghi registry không dừng cả script.
- `debloat.cmd`: tham số có dấu cách được truyền đúng qua UAC và exit code phản ánh kết quả thật (kể cả khi UAC bị huỷ).

## [1.2.0] - 2026-11-04

### Added

- `debloat.cmd`: launcher cho debloat — tự tìm `pwsh`, xin quyền admin, chạy với `-NoExit` để cửa sổ không đóng mất kết quả.
- `install.ps1`: cài **Telegram Desktop** (`extras/telegram`) trong danh sách app mặc định; Scoop giữ `tdata` khi cập nhật.
- `install.ps1`: cài **Discord** (`extras/discord`, bản portable) trong danh sách app mặc định; Scoop giữ `data`/`log` khi cập nhật.
- `debloat-app.ps1`: tham số `-RemoveEdgeProfile` xoá dữ liệu duyệt web Edge của user hiện tại (`%LOCALAPPDATA%\Microsoft\Edge`: bookmark, password, history, cookie) cùng các thư mục Edge cũ; dùng kèm `-RemoveEdge`.
- `install.ps1`: cài **DeepSeek Harness** desktop từ feed chính thức `download.deepseek.com` (kiểm tra SHA-512, cài silent per-user) và tạo shim lệnh `dsh` trong `~\.local\bin` trỏ vào CLI đi kèm app.

### Changed

- `install.ps1`/`backup.ps1` yêu cầu **PowerShell 7** (`#Requires -Version 7.0`). `debloat-app.ps1` tự kiểm tra phiên bản, bỏ phần tự khởi động lại trong Windows PowerShell 5.1 và nạp trực tiếp module `Appx`/`Dism` trên PowerShell 7.6.9.
- `debloat-app.ps1` khi bị chạy bằng Windows PowerShell 5.1 (ví dụ right-click → "Run with PowerShell") sẽ hiện thông báo rõ ràng và giữ cửa sổ 20 giây thay vì đóng ngay.
- `install.ps1`: bước cài OpenCode V2 được thay bằng DeepSeek Harness; phần summary kiểm tra `dsh` thay cho `opencode`.

### Removed

- Cấu hình Windows PowerShell 5.1 (`config/WindowsPowerShell`); chỉ giữ `config/PowerShell` cho PowerShell 7. `install.ps1`/`backup.ps1` không còn đọc/ghi `Documents\WindowsPowerShell`.
- `install.ps1`: bỏ tính năng cài OpenCode V2 (tải từ `opencode.ai`, tạo shim `opencode`, tự gỡ bản OpenCode V1 cài bằng Scoop).

### Fixed

- `install.ps1`: tự dọn user PATH và các biến môi trường dev phổ biến (`JAVA_HOME`, `GHIDRA_INSTALL_DIR`, `MAVEN_HOME`, `M2_HOME`, `GRADLE_HOME`, `ANDROID_HOME`, `ANDROID_SDK_ROOT`, `NVM_HOME`, `NVM_SYMLINK`) nếu trỏ tới đường dẫn không còn tồn tại, đồng thời bỏ mục PATH trùng — khắc phục lỗi *"The system cannot find the path specified."*.
- `debloat-app.ps1 -RemoveEdge` hoạt động thực tế trên Windows 11 24H2+ (26300): nếu Microsoft chặn uninstaller command line (exit code 93/532), script tự xoá `Microsoft\Edge` + `Microsoft\EdgeCore`, uninstall/App Paths/StartMenuInternet/EdgeUpdate ClientState và shortcut; giữ nguyên Edge WebView2 + Edge Update, đồng thời thêm `DoNotUpdateToEdgeWithChromium`. Đã test gỡ Edge 156.0.4314.58, WebView2 156.0.4314.58 vẫn chạy.

## [1.1.0] - 2026-10-31

### Added

- Mục "Quy trình Git (git flow)" trong README.
- `debloat-app.ps1`: tham số `-RemoveEdge` gỡ Microsoft Edge (app Appx + bản desktop qua `setup.exe`), xoá shortcut và chặn Edge Update/Windows Update cài lại, trong khi vẫn giữ Edge WebView2 và bật cập nhật WebView2.

### Changed

- `install.ps1`: chuyển OpenCode từ Scoop `opencode-desktop` (V1, 1.19.x) sang OpenCode **V2** desktop chính thức (tải từ `opencode.ai`, cài silent per-user), tự gỡ bản V1 Scoop nếu có và vẫn tạo shim lệnh `opencode` trỏ vào CLI đi kèm.

## [1.0.0] - 2026-10-31

### Added

- `install.ps1`: cài Scoop, bucket `extras`/`nerd-fonts`, app list (Sublime Text 4, Node.js LTS, VS Code, Google Chrome stable, Python, OpenCode + CLI shim), khôi phục cấu hình PowerShell kèm backup `*.bak.<timestamp>`.
- `backup.ps1`: chụp cấu hình PowerShell (`Documents\PowerShell`, `Documents\WindowsPowerShell`) vào `config/`, hỗ trợ `-Mirror` và `-Destination`.
- `debloat-app.ps1`: dọn app rác Windows 11 với `-DryRun`, nhóm tuỳ chọn Xbox / Phone Link / OneDrive, tắt Copilot / Widgets / tìm kiếm Bing, danh sách `$Protected` chống xoá nhầm app hệ thống.
- Hỗ trợ cả PowerShell 7.6.9 và Windows PowerShell 5.1 (`debloat-app.ps1` tự relaunch sang 5.1 vì Appx cmdlets chỉ có ở đó).

### Notes

- `config/` chứa profile PowerShell mẫu của máy phát triển, dùng trực tiếp khi dựng máy mới.
