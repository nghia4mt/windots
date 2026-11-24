# Thư mục `config/` — Cấu hình di động cho máy Windows mới

Toàn bộ cấu hình cá nhân và danh sách app cài đặt đều nằm gọn trong thư mục `config/` này. Khi đổi máy mới, bạn chỉ cần clone repo (hoặc copy thư mục `config/` vào máy mới), mở `windots-gui.ps1` → tab **Install** → tick **Restore PowerShell & editor config** (hoặc chạy `.\scripts\install.ps1 -SkipScoop -SkipApps`).

## Bản đồ thư mục tự động khôi phục

| Thư mục trong `config/` | Đích khôi phục trên Windows | Các file nên đặt vào |
|---|---|---|
| `PowerShell/` | `%USERPROFILE%\Documents\PowerShell\` | `Microsoft.PowerShell_profile.ps1`, `powershell.config.json` |
| `Neovim/` | `%LOCALAPPDATA%\nvim\` | `init.lua`, thư mục `lua/`, `lazy-lock.json`, ... |
| `WindowsTerminal/` | `%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\` | `settings.json` |
| `VSCode/` | `%APPDATA%\Code\User\` | `settings.json`, `keybindings.json` (`extensions.txt` được lưu tham chiếu, không copy đè) |
| `Git/` | `%USERPROFILE%\` | `.gitconfig` |
| `apps.json` | *(Catalog & profile dùng chung)* | Danh sách app Scoop/Winget và các profile (`Default`, `Minimal`, `Full Dev + AI`) |

## Mẹo dùng nhanh

- **Thư mục trống (chỉ có `.gitkeep`) sẽ tự động được bỏ qua** khi restore nên không tạo thư mục rác trên máy mới.
- **Lưu lại cấu hình đang dùng từ máy hiện tại:** mở tab **Backup & Config** (hoặc chạy `.\scripts\backup.ps1 -All`) để tự động snapshot PowerShell, Neovim, Windows Terminal, VS Code và Git vào đúng các thư mục trên.
- **Chế độ Symlink (`-SymlinkConfig`):** nếu bật Developer Mode trên Windows, bạn có thể tick **Use symlink instead of copying files** để mọi chỉnh sửa cấu hình trực tiếp đồng bộ vào repo.
- Các file cũ trên máy đích luôn được sao lưu thành `*.bak.<timestamp>` trước khi ghi đè.
