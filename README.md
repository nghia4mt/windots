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
> - **Các tính năng cần quyền Admin** (gỡ OneDrive, tạo điểm khôi phục System Restore, cài lại/sửa chữa Edge, gỡ app Win32 toàn máy): giao diện sẽ **tự động hiện popup hỏi chuyển sang quyền Administrator (UAC)** và mở lại đúng tab bạn đang làm việc — hoặc bạn có thể bấm nút **Restart as Admin** ngay trên thanh tiêu đề bất cứ lúc nào.

---

## 7 tính năng chính trên giao diện

| Tab | Công dụng | Điểm nổi bật |
|---|---|---|
| **Install** | Cài app & khôi phục cấu hình | Tự cài Scoop nếu chưa có, chọn sẵn profile (`Default` / `Minimal` / `Full Dev + AI`), gồm **Neovim**, **Antigravity IDE**, VS Code, Node.js, Python, Git... Hỗ trợ cài thêm gói `bucket/app` và `winget:<id>` (gồm tuỳ chọn **Microsoft Edge**). |
| **Debloat Windows** | Dọn app rác có sẵn của Windows 11 | Bấm **Scan PC** (quét nền không đơ giao diện) để lọc app đang có trong 42 app hỗ trợ, xem trước an toàn bằng **Preview cleanup** rồi mới áp dụng. Tự bảo vệ Store, Terminal, Calculator, WebView2... |
| **Backup & Config** | Sao lưu cấu hình vào `config\` | Sao lưu PowerShell 7 + tuỳ chọn **Neovim**, **Windows Terminal**, **VS Code** (`settings.json`, `extensions.txt`), **Git** (`.gitconfig`). Có nút **Preview diff** xem thay đổi trước khi copy. |
| **Doctor & Maintenance** | Kiểm tra & bảo trì môi trường | Phát hiện PATH/biến môi trường chết, kiểm tra phiên bản công cụ/IDE/Edge & **ứng dụng khởi động cùng Windows** (`Startup apps`); tuỳ chọn cập nhật **Scoop** (`scoop update *`), dọn cache Scoop, cập nhật **Winget** (`winget upgrade --all`) và **cài lại / sửa chữa Microsoft Edge** (`-ReinstallEdge`). |
| **Uninstall Apps** | Quét & gỡ sạch app đã cài | Bấm **Scan PC** (quét nền không đơ giao diện) để quét app **Win32**, **Scoop** và **Microsoft Store**, lọc tìm nhanh, xem trước bằng **Preview uninstall** rồi gỡ sạch kèm dọn thư mục dữ liệu thừa (`purge`). |
| **Performance & Privacy** | Tắt animation, tối ưu Explorer & quyền riêng tư | Tách riêng 2 nhóm độc lập: **(1) Animations & độ trong suốt** và **(2) Quyền riêng tư & Explorer** (Recent files/Jump Lists, trình theo dõi & quảng cáo, Classic Windows 10 context menu, Dev Explorer). Bật/tắt riêng từng nhóm và khôi phục mặc định bất cứ lúc nào. |
| **Debloat Browser** | Dọn tính năng thừa & tuỳ chọn DNS trên Microsoft Edge & Google Chrome | Tắt Copilot/Sidebar/AI, Shopping/Rewards/Wallet, tin MSN & tab quảng cáo, Privacy Sandbox, telemetry, Startup Boost/chạy nền & Lens overlay, kèm tuỳ chọn **Secure DNS (DNS-over-HTTPS)** (Cloudflare, Google, Quad9, AdGuard, **NextDNS Public**, OpenDNS, Automatic, Off hoặc Custom DoH URL) qua **HKCU browser policy chính thức** (không cần Admin, không đụng bookmark/mật khẩu, hoàn tác 100% bằng Restore). |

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

# 4. Kiểm tra môi trường, Startup apps, bảo trì Scoop/Winget & cài lại Microsoft Edge
.\scripts\doctor.ps1
.\scripts\doctor.ps1 -UpdateScoop -CleanupScoop -UpdateWinget
.\scripts\doctor.ps1 -ReinstallEdge

# 5. Quét & gỡ sạch ứng dụng đã cài
.\scripts\uninstall-app.ps1 -List
.\scripts\uninstall-app.ps1 -Apps "scoop:7zip" -CleanLeftovers -DryRun

# 6. Tắt / khôi phục riêng Animations hoặc từng mục Explorer / Quyền riêng tư
.\scripts\tweaks.ps1 -Action Apply -DisableAnimations -DryRun
.\scripts\tweaks.ps1 -Action Apply -DisableRecentFiles -DisableTelemetryAds -ClassicContextMenu -DevExplorer -RestartExplorer
.\scripts\tweaks.ps1 -Action Restore -DisableAnimations -DisableRecentFiles -DisableTelemetryAds -ClassicContextMenu -DevExplorer -RestartExplorer

# 7. Dọn tính năng thừa & cấu hình Secure DNS (DoH) trên Microsoft Edge & Google Chrome
.\scripts\debloat-browser.ps1 -Action Apply -AllEdge -AllChrome -DryRun
.\scripts\debloat-browser.ps1 -Action Apply -AllEdge -AllChrome -EdgeDns -ChromeDns -DnsProvider Cloudflare
.\scripts\debloat-browser.ps1 -Action Apply -EdgeDns -ChromeDns -DnsProvider Custom -DnsCustomUrl "https://dns.nextdns.io/your-id"
.\scripts\debloat-browser.ps1 -Action Restore -AllEdge -AllChrome -EdgeDns -ChromeDns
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
├─ windots-gui.ps1           # Giao diện WinForms chính (7 tab)
├─ config/
│  ├─ README.md              # Bản đồ khôi phục cấu hình khi đổi máy mới
│  ├─ apps.json              # Danh sách app, bucket & profile dùng chung
│  ├─ PowerShell/            # -> Documents\PowerShell\
│  ├─ Neovim/                # -> %LOCALAPPDATA%\nvim\
│  ├─ WindowsTerminal/       # -> Windows Terminal LocalState\
│  ├─ VSCode/                # -> %APPDATA%\Code\User\
│  └─ Git/                   # -> %USERPROFILE%\ (.gitconfig)
├─ scripts/
│  ├─ install.ps1            # Cài Scoop/Winget, app & khôi phục cấu hình
│  ├─ backup.ps1             # Sao lưu cấu hình PowerShell/Neovim/Terminal/VS Code/Git
│  ├─ debloat-app.ps1        # Dọn app rác Windows 11 (+ debloat.cmd)
│  ├─ debloat-browser.ps1    # Dọn tính năng thừa Microsoft Edge & Google Chrome (HKCU policies)
│  ├─ doctor.ps1             # Kiểm tra sức khoẻ môi trường, Startup apps & bảo trì Scoop/Winget/Edge
│  ├─ uninstall-app.ps1      # Quét & gỡ sạch ứng dụng (+ app-inventory.ps1)
│  ├─ tweaks.ps1             # Tắt / khôi phục animation, Classic menu, Dev Explorer & quyền riêng tư
│  └─ common.ps1             # Helper dùng chung (+ gui-logic.ps1, gui-panels.ps1, gui-runner.ps1)
└─ README.md / CHANGELOG.md / CONTRIBUTING.md
```

---

## Lưu ý nhanh

- Sau khi cài xong ứng dụng hoặc khôi phục profile, **mở một cửa sổ terminal mới** để nhận PATH và cấu hình mới.
- Các ứng dụng hệ thống quan trọng (Store, Terminal, Notepad, Photos, Edge WebView2, VC++ runtime...) luôn nằm trong danh sách bảo vệ và không bao giờ bị gỡ nhầm.
- Kiểm tra nhanh GUI không cần mở cửa sổ: `pwsh -NoProfile -File .\windots-gui.ps1 -SelfTest`.
- Quy ước đóng góp và lịch sử thay đổi xem tại [CONTRIBUTING.md](CONTRIBUTING.md) và [CHANGELOG.md](CHANGELOG.md).
