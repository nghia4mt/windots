# Windots

Bộ công cụ giao diện trực quan giúp thiết lập, dọn dẹp và tối ưu máy **Windows 10/11** nhanh gọn, an toàn và có thể chạy lại nhiều lần.

## Bắt đầu nhanh

1. **Cài PowerShell 7** *(bỏ qua nếu máy đã có)* — mở Terminal và chạy:
   ```powershell
   winget install Microsoft.PowerShell
   ```
2. **Mở Windots:** double-click file **`start-gui.cmd`** ở thư mục gốc.

> **Quyền Administrator:** Bạn chỉ cần mở bình thường. Khi dùng tính năng cần quyền Admin *(gỡ OneDrive, sửa Edge, tạo điểm khôi phục, gỡ app toàn máy)*, Windots sẽ tự hiện popup hỏi nâng quyền và mở lại đúng tab đang làm việc.

---

## Tính năng trên giao diện

| Tab | Dùng để làm gì? |
|---|---|
| **Install** | Cài app nhanh qua Scoop / Winget (chọn lẻ hoặc theo profile) và khôi phục cấu hình cá nhân. |
| **Debloat Windows** | Quét và gỡ app rác có sẵn của Windows 11, tự động bảo vệ các app hệ thống quan trọng. |
| **Backup & Config** | Sao lưu cấu hình PowerShell, Neovim, Windows Terminal, VS Code và Git vào thư mục `config/`. |
| **Doctor & Maintenance** | Kiểm tra lỗi môi trường, xem app khởi động cùng Windows, cập nhật Scoop/Winget và sửa lỗi Microsoft Edge. |
| **Uninstall Apps** | Quét ứng dụng đã cài (Win32, Scoop, Store) và gỡ sạch kèm dọn thư mục dữ liệu thừa. |
| **Performance & Privacy** | Tắt hiệu ứng animation, tắt theo dõi/quảng cáo Windows, bật menu chuột phải cổ điển và tối ưu File Explorer. |
| **Debloat Browser** | Tắt AI/quảng cáo/chạy nền và cấu hình **Secure DNS (DoH)** *(Cloudflare, Google, Quad9, AdGuard, NextDNS, Custom URL)* cho Edge & Chrome. |

---

## Chuyển cấu hình sang máy mới

Toàn bộ cấu hình cá nhân nằm gọn trong thư mục **[`config/`](config/README.md)**:

- Đặt sẵn file cấu hình vào đúng thư mục con (`PowerShell/`, `Neovim/`, `WindowsTerminal/`, `VSCode/`, `Git/`) hoặc dùng tab **Backup & Config** để tự động sao lưu từ máy cũ.
- Chỉnh danh sách ứng dụng & profile mặc định trong **[`config/apps.json`](config/apps.json)**.
- Khi sang máy mới, chỉ cần mở Windots → tab **Install** → tick **Restore PowerShell & editor config**.

---

## An toàn khi sử dụng

- **Xem trước & xác nhận:** Mọi thao tác đều hiển thị lệnh sẽ chạy, có chế độ xem trước (*Preview / Dry-run*) và hỏi xác nhận trước khi thực thi.
- **Không lo xoá nhầm:** Các app hệ thống quan trọng (Store, Terminal, WebView2, Notepad...) luôn được bảo vệ; file cấu hình cũ được sao lưu `*.bak` trước khi ghi đè.
- **Hoàn tác dễ dàng:** Các thiết lập ở **Performance & Privacy** và **Debloat Browser** đều có nút **Restore** để khôi phục mặc định bất cứ lúc nào.

---

<details>
<summary><strong>Dành cho người dùng nâng cao (Chạy bằng dòng lệnh CLI)</strong></summary>

```powershell
# Cài đặt (Scoop + app mặc định + khôi phục cấu hình)
pwsh -ExecutionPolicy Bypass -File .\scripts\install.ps1

# Chỉ khôi phục cấu hình từ thư mục config\
.\scripts\install.ps1 -SkipScoop -SkipApps

# Sao lưu cấu hình (thêm -DryRun để xem trước)
.\scripts\backup.ps1 -All -DryRun

# Dọn app rác Windows 11 (xem trước trước khi chạy)
.\scripts\debloat-app.ps1 -DryRun

# Kiểm tra môi trường & cập nhật Scoop / Winget
.\scripts\doctor.ps1 -UpdateScoop -CleanupScoop -UpdateWinget

# Tối ưu hiệu năng & quyền riêng tư
.\scripts\tweaks.ps1 -Action Apply -DisableAnimations -ClassicContextMenu -DevExplorer -DryRun

# Dọn Edge / Chrome & bật Secure DNS (Cloudflare / NextDNS / Custom)
.\scripts\debloat-browser.ps1 -Action Apply -AllEdge -AllChrome -EdgeDns -ChromeDns -DnsProvider Cloudflare -DryRun
```

</details>

---

Xem lịch sử phiên bản tại [CHANGELOG.md](CHANGELOG.md) và hướng dẫn phát triển tại [CONTRIBUTING.md](CONTRIBUTING.md).
