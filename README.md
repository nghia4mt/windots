# windots

Script dựng lại môi trường Windows sau khi cài lại máy: cài Scoop và các app dùng hằng ngày, khôi phục cấu hình PowerShell 7, dọn app rác có sẵn của Windows 11. Chạy lại nhiều lần không hỏng gì.

## Cấu trúc

```
windots/
├─ install.ps1      # máy mới: cài Scoop + app + khôi phục cấu hình
├─ backup.ps1       # máy đang dùng: chụp cấu hình PowerShell vào .\config
├─ debloat-app.ps1  # dọn app rác cài sẵn của Windows 11
├─ debloat.cmd      # double-click: tự tìm pwsh, xin quyền admin rồi chạy debloat
├─ config/
│  └─ PowerShell/            # copy vào %USERPROFILE%\Documents\PowerShell
│     ├─ Microsoft.PowerShell_profile.ps1
│     └─ powershell.config.json
├─ CHANGELOG.md
└─ README.md
```

## 1. Sao lưu cấu hình

```powershell
.\backup.ps1
```

Script copy các file trong `Documents\PowerShell` (PowerShell 7) vào `config\`, bỏ qua `*.bak*`, `*.log`, `*.tmp`. Windows PowerShell 5.1 không còn được dùng.

- `-Mirror`: xoá luôn file trong `config\` mà trên máy đã không còn, để repo khớp với máy. `-Mirror` chỉ chạy khi đích nằm trong repo, tránh xoá nhầm file ở nơi khác.
- `-Destination D:\path`: lưu sang thư mục khác; đường dẫn tương đối được tính từ thư mục repo.

Sau đó commit/push (hoặc copy sang USB/OneDrive) để dùng lại khi cài máy mới.

## 2. Dựng máy mới

Mở PowerShell 7 bình thường, **không** chạy "Run as administrator": Scoop cài theo user và sẽ từ chối khi cửa sổ elevated.

```powershell
pwsh -File .\install.ps1
```

Script chạy theo thứ tự:

1. Dọn user PATH và các biến môi trường dev (`JAVA_HOME`, `GHIDRA_INSTALL_DIR`, `NVM_HOME`...) nếu trỏ tới đường dẫn không còn tồn tại, đồng thời bỏ các mục trùng. Đây là nguyên nhân thường gặp của lỗi "The system cannot find the path specified.".
2. Cài Scoop từ `https://get.scoop.sh` và đặt ExecutionPolicy `RemoteSigned` cho user.
3. Thêm các bucket cần cho danh sách app (mặc định là `extras`, `nerd-fonts` và `versions`; dùng `-Apps` với bucket khác thì script tự thêm bucket đó).
4. Cài các app trong `$DefaultApps`:
   - `sublime-text`, `nodejs-lts` (kèm npm), `vscode` (lệnh `code`), `googlechrome`, `python`
   - `telegram`, `discord`: bản Scoop portable, giữ `tdata` và `data`/`log` khi cập nhật
   - git, 7zip, aria2, dark, lessmsi, innounp, scoop-search, scoop-completion, JetBrainsMono Nerd Font
   - opencode v2: `opencode2` (CLI, lệnh `opencode`) và `opencode2-desktop` (GUI) từ bucket `versions`, bản mới nhất trong bucket
5. Khôi phục profile trong `config\` vào `Documents\PowerShell`; file đang có được sao lưu thành `*.bak.<thời-gian>` trước khi ghi đè.

opencode v2 cài hoàn toàn bằng Scoop, không tải installer riêng: `versions/opencode2` cho CLI và `versions/opencode2-desktop` cho app desktop, cả hai đều lấy bản mới nhất trong bucket `versions` (script không ghim số phiên bản). Manifest của bucket `versions` ghi rõ cấu hình v2 không tương thích với v1, nên phải gỡ **cả hai** gói v1 (`opencode` và `opencode-desktop`) trước khi cài v2. `install.ps1` tự làm việc này: gỡ hai gói v1 nếu còn, rồi xoá các shim cũ `dsh`, `dsh.cmd`, `opencode`, `opencode.cmd` trong `%USERPROFILE%\.local\bin`. Cách chuyển cấu hình: https://opencode.ai/v2/docs/migrate-v1/.

Thư mục `config\` đã có bản chụp profile của máy này, nên copy nguyên thư mục `windots` sang máy mới là dùng được ngay.

### Tuỳ chọn

| Tham số | Ý nghĩa |
|---|---|
| `-SkipScoop` | Không cài/kiểm tra Scoop |
| `-SkipApps` | Không cài app Scoop, gồm cả opencode CLI và desktop |
| `-SkipConfig` | Không khôi phục cấu hình PowerShell |
| `-SymlinkConfig` | Link profile tới file trong repo thay vì copy (sửa repo là máy đổi theo; cần Developer Mode hoặc quyền admin, lỗi thì tự fallback sang copy) |
| `-Apps main/git,extras/firefox` | Cài danh sách app khác thay cho danh sách mặc định; bucket cần thiết được tự động thêm |

Chỉ muốn khôi phục cấu hình:

```powershell
.\install.ps1 -SkipScoop -SkipApps
```

Chỉ muốn cài thêm vài app lẻ:

```powershell
.\install.ps1 -SkipScoop -SkipConfig -Apps "main/wget,extras/firefox"
```

## 3. Dọn app rác Windows 11 (debloat)

Cách dễ nhất là double-click `debloat.cmd`: file này tự tìm PowerShell 7, xin quyền admin qua UAC và giữ cửa sổ mở để xem kết quả hoặc lỗi.

Cũng có thể mở PowerShell 7 quyền admin rồi chạy trực tiếp; khi chạy elevated, script gỡ app bằng `-AllUsers` nên áp dụng cho mọi tài khoản trên máy và xoá cả bản provisioned, nhờ vậy app không quay lại khi tạo user mới:

```powershell
# xem trước, không thay đổi gì
.\debloat-app.ps1 -DryRun

# dọn mặc định
.\debloat-app.ps1

# dọn sâu: Xbox, Phone Link, Copilot, Widgets, tìm kiếm Bing
.\debloat-app.ps1 -All

# kèm gỡ OneDrive và tạo restore point trước khi làm
.\debloat-app.ps1 -All -RemoveOneDrive -CreateRestorePoint

# gỡ Microsoft Edge (giữ WebView2) và chặn Edge tự cài lại
.\debloat-app.ps1 -RemoveEdge

# gỡ Edge và xoá luôn bookmark, password, history
.\debloat-app.ps1 -RemoveEdge -RemoveEdgeProfile
```

Truyền tham số qua `debloat.cmd` cũng được:

```powershell
.\debloat.cmd -DryRun
.\debloat.cmd -All -RemoveEdge
```

Đừng right-click `debloat-app.ps1` rồi chọn "Run with PowerShell": Windows sẽ chạy bằng Windows PowerShell 5.1 nên cửa sổ mở rồi đóng ngay, trông như không có gì xảy ra. Script có cảnh báo và giữ cửa sổ 20 giây, nhưng cách đúng là dùng `debloat.cmd` hoặc `pwsh`.

Mặc định script xoá: Bing News/Weather/Finance/Sports/Travel, Get Help, Tips, Office Hub, Solitaire, 3D Viewer, Mixed Reality, Media Player cũ, Movies & TV, Feedback Hub, Maps, People, Skype, Teams (consumer), Clipchamp, Power Automate, To Do, Copilot, Outlook mới, Mail & Calendar, Cortana, Dev Home, Journal, Print3D, OneConnect, và vài app cài sẵn như Spotify/Disney/TikTok.

| Tham số | Ý nghĩa |
|---|---|
| `-DryRun` | Chỉ liệt kê, không xoá và không sửa registry |
| `-IncludeXbox` | Xoá nhóm Xbox/Gaming |
| `-IncludePhoneLink` | Xoá Phone Link |
| `-RemoveOneDrive` | Gỡ OneDrive, không xoá dữ liệu trong thư mục OneDrive |
| `-RemoveEdge` | Gỡ Microsoft Edge, xoá shortcut và đặt policy để Edge Update không cài lại. Giữ nguyên Edge WebView2 (vẫn nhận cập nhật); dữ liệu duyệt web trong `%LOCALAPPDATA%\Microsoft\Edge` được giữ trừ khi dùng thêm `-RemoveEdgeProfile`. Cần admin. |
| `-RemoveEdgeProfile` | Xoá dữ liệu duyệt web Edge (bookmark, password, history, cookie, cache) trong `%LOCALAPPDATA%\Microsoft\Edge`, `%APPDATA%\Microsoft\Edge`, `EdgeUpdate`/`LocalState` và dữ liệu Edge MSIX cũ. Dùng được một mình (không cần `-RemoveEdge`), khi đó Edge vẫn được giữ. Không thể hoàn tác. |
| `-DisableCopilot` / `-DisableWidgets` / `-DisableBingSearch` | Tắt Copilot / nút Widgets / tìm kiếm web trong Start |
| `-CreateRestorePoint` | Tạo điểm khôi phục trước khi chạy |
| `-All` | Bật Xbox, Phone Link, Copilot, Widgets, Bing (không gồm OneDrive và Edge) |

Với `-RemoveEdge`, script thử uninstaller chính thức trước (`setup.exe --uninstall --system-level`). Trên Windows 11 24H2 trở lên, Microsoft chặn lệnh này (exit code 93 hoặc 532) nên script tự xoá `Microsoft\Edge` và `Microsoft\EdgeCore`, registry và shortcut liên quan; không đụng `Microsoft\EdgeWebView` hay `Microsoft\EdgeUpdate`, đồng thời đặt policy trong `HKLM\SOFTWARE\Policies\Microsoft\EdgeUpdate` để Edge không quay lại. Policy này hiệu lực rõ nhất trên máy domain-joined; bản Windows feature update vẫn có thể cài lại Edge. WebView2 vẫn được giữ và vẫn cập nhật bình thường. Gói Edge MSIX chỉ bị gỡ khi dùng kèm `-RemoveEdgeProfile`; nếu không, dữ liệu duyệt web được giữ nguyên. Muốn cài lại Edge: xoá các giá trị `Install*`/`Update*` trong hai nhánh `HKLM\SOFTWARE\Policies\Microsoft\EdgeUpdate` và `HKLM\SOFTWARE\Microsoft\EdgeUpdate` (kể cả `WOW6432Node`), rồi chạy `winget install Microsoft.Edge`.

Các app hệ thống và cần thiết (Store, Terminal, Calculator, Notepad, Paint, Photos, Camera, Snipping Tool, Clock, Sticky Notes, runtime VC++/XAML) nằm trong danh sách `$Protected` nên không bao giờ bị xoá, kể cả khi bạn sửa danh sách app.

Script chỉ chạy bằng PowerShell 7. Nếu bị chạy bằng Windows PowerShell 5.1, script báo rõ và giữ cửa sổ lại thay vì đóng ngay.

## 4. Thêm hoặc bớt app

Mở `install.ps1`, sửa mảng `$DefaultApps` (định dạng `<bucket>/<app>`), thêm bucket mới vào `$Buckets` nếu cần. Tìm tên app bằng:

```powershell
scoop search <tên-app>
```

## 5. Quy trình Git

Quy ước làm việc:

- `main`: nhánh phát hành, các bản phát hành merge từ `release/*` hoặc `hotfix/*`, mỗi bản có tag `vX.Y.Z`.
- `develop`: nhánh tích hợp, nhận `feature/*` và merge ngược từ `release/*`.
- `feature/<tên>`: tách từ `develop`, merge lại bằng `--no-ff`.
- `release/<x.y.z>`: tách từ `develop`, merge vào `main` kèm tag, merge ngược vào `develop` rồi xoá nhánh.
- `hotfix/<x.y.z>`: tách từ `main`, merge vào `main` kèm tag, rồi merge vào `develop`.

```bash
git switch develop
git switch -c feature/them-app
# ... code ...
git add -A && git commit -m "feat: them app moi"
git switch develop
git merge --no-ff feature/them-app
git push origin develop
```

Bản phát hành hiện tại: tag [`v1.2.0`](https://github.com/nghia4mt/windots/releases/tag/v1.2.0).

## 6. Tests

```powershell
pwsh -NoProfile -File .\tests\Run-Tests.ps1
```

Yêu cầu Pester 5+ (`Install-Module Pester -Scope CurrentUser -MinimumVersion 5.0`). Bộ test hiện có 28 test trong bốn file:

- `Install.Tests.ps1`: kiểm tra tĩnh `install.ps1` (không chạy script) — yêu cầu PowerShell 7, các tham số đã ghi trong README, không tự nâng quyền, danh sách app dạng `<bucket>/<app>`, `versions/opencode2` và `versions/opencode2-desktop` có trong danh sách, không tải installer ngoài Scoop, không ghi shim vào profile, và không còn dấu vết DeepSeek Harness.
- `Backup.Tests.ps1`: chạy `backup.ps1 -Destination` vào thư mục tạm của Pester (không xoá file, bỏ qua `*.bak*`/`*.log`/`*.tmp`) và kiểm tra `-Mirror` từ chối đích ngoài repo.
- `Debloat.Tests.ps1`: các bất biến an toàn của `debloat-app.ps1` — mọi lệnh phá huỷ nằm sau kiểm tra `$DryRun`, danh sách `$Protected`, `-All` không gồm Edge/OneDrive — và chạy `debloat-app.ps1 -DryRun`.
- `Syntax.Tests.ps1`: parse cả ba script production (`install.ps1`, `backup.ps1`, `debloat-app.ps1`) và đòi zero lỗi cú pháp.

Không test nào thay đổi máy.

## Ghi chú

- Sau khi chạy xong, mở terminal mới để nhận PATH mới (`code`, `python`, `node`, `opencode`, `subl`, `chrome`...).
- Máy mới cần Internet. `install.ps1` không cần quyền admin, còn `debloat-app.ps1` nên chạy bằng admin.
- Yêu cầu PowerShell 7 (đã test với 7.6.9): `install.ps1` và `backup.ps1` có `#Requires -Version 7.0`; `debloat-app.ps1` tự kiểm tra phiên bản.
- Repo chỉ mang cấu hình PowerShell. Cấu hình riêng của VS Code, Sublime, npm... chưa nằm ở đây; muốn mang theo thì thêm đường dẫn vào `backup.ps1` và `install.ps1`.
- Chạy `.\backup.ps1` mỗi khi sửa profile để repo luôn là bản mới nhất.
