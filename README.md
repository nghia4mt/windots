# Windots

Bộ công cụ giúp thiết lập nhanh máy Windows 11 sau khi cài lại: cài ứng dụng qua **Scoop / Winget**, sao lưu & khôi phục cấu hình, dọn app rác, kiểm tra sức khoẻ môi trường và gỡ sạch ứng dụng kèm file thừa — tất cả trong một giao diện trực quan, chạy lại nhiều lần không hỏng máy.

---

## Bắt đầu nhanh (cho người mới)

### 1. Yêu cầu
- Windows 10/11 và **PowerShell 7** (`pwsh`).
- Nếu máy chưa có PowerShell 7, mở Terminal và chạy 1 lệnh:
  ```powershell
  winget install Microsoft.PowerShell
  ```

### 2. Mở giao diện Windots
Double-click file **`start-gui.cmd`** ở thư mục gốc (hoặc chạy trong PowerShell 7):

```powershell
pwsh -NoProfile -File .\windots-gui.ps1
```

> **Mẹo quyền hạn:**
> - **Cài Scoop & app:** mở cửa sổ **bình thường** (không cần *Run as administrator*).
> - **Dọn app rác toàn máy / gỡ OneDrive / gỡ app hệ thống (Win32 Machine):** mở PowerShell bằng **Run as administrator** rồi chạy `.\windots-gui.ps1` (hoặc double-click `scripts\debloat.cmd`).

---

## 6 tính năng chính trên giao diện

| Tab | Công dụng | Điểm nổi bật |
|---|---|---|
| **Install** | Cài app & khôi phục cấu hình | Tự cài Scoop nếu chưa có, chọn sẵn profile (`Default` / `Minimal` / `Full Dev + AI`), gồm **Neovim**, **Antigravity IDE**, VS Code, Node.js, Python, Git... Hỗ trợ cài thêm gói `bucket/app` và `winget:<id>`. |
| **Debloat Windows** | Dọn app rác có sẵn của Windows 11 | Bấm **Scan PC** để lọc app đang có trong 42 app hỗ trợ, xem trước an toàn bằng **Preview cleanup** rồi mới áp dụng. Tự bảo vệ Store, Terminal, Calculator, WebView2... |
| **Backup & Config** | Sao lưu cấu hình vào `config\` | Sao lưu PowerShell 7 + tuỳ chọn **Neovim**, **Windows Terminal**, **VS Code** (`settings.json`, `extensions.txt`), **Git** (`.gitconfig`). Có nút **Preview diff** xem thay đổi trước khi copy. |
| **Doctor & Maintenance** | Kiểm tra & bảo trì môi trường | Phát hiện PATH/biến môi trường chết, kiểm tra phiên bản công cụ/IDE; tuỳ chọn cập nhật (`scoop update *`) và dọn cache Scoop. |
| **Uninstall Apps** | Quét & gỡ sạch app đã cài | Bấm **Scan PC** để quét app **Win32**, **Scoop** và **Microsoft Store**, lọc tìm nhanh, xem trước bằng **Preview uninstall** rồi gỡ sạch kèm dọn thư mục dữ liệu thừa (`purge`). |
| **Performance & Privacy** | Tắt animation, Recent files & quảng cáo/theo dõi | Tắt toàn bộ hiệu ứng chuyển động Windows, tắt sạch **Recent files / Quick Access / Jump Lists** (kèm xoá lịch sử), chặn **trình theo dõi, telemetry & quảng cáo** (Advertising ID, Start/Settings/Explorer/Lock Screen ads, `DiagTrack` khi chạy Admin), tuỳ chọn tắt độ trong suốt và khôi phục mặc định bất cứ lúc nào. |

Mọi thao tác trên GUI đều hiển thị **chính xác lệnh sẽ chạy**, hỏi xác nhận trước khi thực thi và ghi log trực tiếp (log lưu tại `%TEMP%\windots-gui\`).

---

## Dùng qua dòng lệnh (CLI)

Nếu muốn chạy nhanh trong PowerShell 7 mà không cần mở giao diện:

```powershell
# 1. Cài đầy đủ (Scoop + 15 app mặc định + khôi phục cấu hình + thiết lập Terminal)
pwsh -ExecutionPolicy Bypass -File .\scripts\install.ps1

# Cài riêng vài ứng dụng (hỗ trợ cả Scoop và Winget)
.\scripts\install.ps1 -SkipConfig -Apps "main/neovim,extras/antigravity-ide,winget:Git.Git"

# Chỉ khôi phục cấu hình PowerShell & editor
.\scripts\install.ps1 -SkipScoop -SkipApps

# 2. Sao lưu cấu hình đang dùng (thêm -DryRun để chỉ xem trước)
.\scripts\backup.ps1 -All
.\scripts\backup.ps1 -All -DryRun

# 3. Dọn app rác Windows 11 (luôn nên chạy -DryRun trước)
.\scripts\debloat-app.ps1 -DryRun
.\scripts\debloat-app.ps1 -All

# 4. Kiểm tra môi trường & bảo trì Scoop
.\scripts\doctor.ps1
.\scripts\doctor.ps1 -UpdateScoop -CleanupScoop

# 5. Quét & gỡ sạch ứng dụng đã cài
.\scripts\uninstall-app.ps1 -List
.\scripts\uninstall-app.ps1 -Apps "scoop:7zip" -CleanLeftovers -DryRun

# 6. Tắt / khôi phục animation, Recent files & trình theo dõi/quảng cáo Windows
.\scripts\tweaks.ps1 -Action DisableAnimations -DisableRecentFiles -DisableTelemetryAds -DryRun
.\scripts\tweaks.ps1 -Action DisableAnimations -DisableRecentFiles -DisableTelemetryAds -DisableTransparency
.\scripts\tweaks.ps1 -Action RestoreAnimations -DisableRecentFiles -DisableTelemetryAds
```

---

## Tuỳ chỉnh danh sách ứng dụng

Mở [config/apps.json](config/apps.json) để thêm/bớt app mặc định hoặc chỉnh các profile (`Default`, `Minimal`, `Full Dev + AI`). Cả CLI và GUI đều đọc chung từ file này.

Tìm tên gói Scoop bằng lệnh:
```powershell
scoop search <tên-app>
```

---

## Cấu trúc thư mục

```text
windots/
├─ start-gui.cmd             # Double-click để mở nhanh GUI
├─ windots-gui.ps1           # Giao diện WinForms chính (6 tab)
├─ config/
│  ├─ apps.json              # Danh sách app, bucket & profile dùng chung
│  └─ PowerShell/            # Cấu hình PowerShell 7 sao lưu sẵn
├─ scripts/
│  ├─ install.ps1            # Cài Scoop/Winget, app & khôi phục cấu hình
│  ├─ backup.ps1             # Sao lưu cấu hình PowerShell/Neovim/Terminal/VS Code/Git
│  ├─ debloat-app.ps1        # Dọn app rác Windows 11 (+ debloat.cmd)
│  ├─ doctor.ps1             # Kiểm tra sức khoẻ môi trường & bảo trì Scoop
│  ├─ uninstall-app.ps1      # Quét & gỡ sạch ứng dụng (+ app-inventory.ps1)
│  ├─ tweaks.ps1             # Tắt / khôi phục toàn bộ animation & độ trong suốt Windows
│  └─ common.ps1             # Helper dùng chung (+ gui-logic.ps1, gui-runner.ps1)
└─ README.md / CHANGELOG.md / CONTRIBUTING.md
```

---

## Lưu ý nhanh

- Sau khi cài xong ứng dụng hoặc khôi phục profile, **mở một cửa sổ terminal mới** để nhận PATH và cấu hình mới.
- Các ứng dụng hệ thống quan trọng (Store, Terminal, Notepad, Photos, Edge WebView2, VC++ runtime...) luôn nằm trong danh sách bảo vệ và không bao giờ bị gỡ nhầm.
- Kiểm tra nhanh GUI không cần mở cửa sổ: `pwsh -NoProfile -File .\windots-gui.ps1 -SelfTest`.
- Quy ước đóng góp và lịch sử thay đổi xem tại [CONTRIBUTING.md](CONTRIBUTING.md) và [CHANGELOG.md](CHANGELOG.md).
