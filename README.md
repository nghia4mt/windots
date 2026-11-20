# windots

Script dựng lại môi trường Windows sau khi cài lại máy: cài Scoop và các app dùng hằng ngày (bao gồm Neovim, Antigravity IDE, VS Code, Sublime Text, Node.js, Python...), khôi phục cấu hình PowerShell 7, dọn app rác có sẵn của Windows 11. Chạy lại nhiều lần không hỏng gì.

## Cấu trúc

```
windots/
├─ windots-gui.ps1           # cửa sổ WinForms (Install, Debloat, Backup, Doctor)
├─ start-gui.cmd             # double-click để mở nhanh GUI bằng PowerShell 7
├─ scripts/
│  ├─ install.ps1            # máy mới: cài Scoop/Winget + app + khôi phục cấu hình
│  ├─ backup.ps1             # sao lưu cấu hình PowerShell, Neovim, Terminal, VS Code, Git
│  ├─ doctor.ps1             # kiểm tra sức khoẻ môi trường & bảo trì Scoop
│  ├─ debloat-app.ps1        # dọn app rác cài sẵn của Windows 11
│  ├─ debloat.cmd            # double-click: tự tìm pwsh, xin quyền admin rồi chạy debloat
│  ├─ gui-logic.ps1          # logic thuần (preset, profile, command builder) cho GUI
│  ├─ gui-runner.ps1         # quản lý tiến trình con & đọc log bất đồng bộ cho GUI
│  ├─ common.ps1             # helper dùng chung, các script production đều dot-source
│  └─ debloat-catalog.ps1    # danh mục 42 app debloat và kiểm tra lựa chọn
├─ tests/
│  ├─ Run-Tests.ps1          # entry point của suite Pester
│  ├─ Common.ps1             # helper dùng chung cho các file test
│  └─ *.Tests.ps1            # test cho script production và GUI
├─ config/
│  ├─ apps.json              # danh mục app, bucket & profile dùng chung cho CLI & GUI
│  └─ PowerShell/            # copy vào %USERPROFILE%\Documents\PowerShell
│     ├─ Microsoft.PowerShell_profile.ps1
│     ├─ powershell.config.json
│     └─ Modules/Pester/     # Pester đóng gói sẵn, không cần Install-Module
├─ CONTRIBUTING.md           # quy ước phát triển, kiểm thử và Git
├─ CHANGELOG.md
└─ README.md
```

`scripts\common.ps1` là thư viện helper dùng chung (`Write-Step`/`Write-Info`/`Write-Ok`/`Write-Warn`/`Write-Fail`, `Test-IsAdministrator`, `Test-PathExists`, `Test-FileEqual`, `Get-DocumentsFolder`, `Copy-Tree`). `scripts\install.ps1`, `scripts\backup.ps1`, `scripts\doctor.ps1` và `scripts\debloat-app.ps1` đều dot-source file này, nên mỗi script không còn bản copy riêng của các hàm đó.

## 1. Sao lưu cấu hình

```powershell
.\scripts\backup.ps1
```

Script copy các file trong `Documents\PowerShell` (PowerShell 7) vào `config\`, bỏ qua `*.bak*`, `*.log`, `*.tmp` và `.git`. Windows PowerShell 5.1 không còn được dùng.

- `-IncludeNeovim`: sao lưu thêm thư mục cấu hình Neovim (`%LOCALAPPDATA%\nvim` → `config\Neovim`).
- `-IncludeWindowsTerminal`: sao lưu thêm `settings.json` của Windows Terminal (`config\WindowsTerminal\settings.json`).
- `-IncludeVSCode`: sao lưu thêm `settings.json`, `keybindings.json` và xuất danh sách extension (`extensions.txt`) vào `config\VSCode`.
- `-IncludeGit`: sao lưu thêm `%USERPROFILE%\.gitconfig` vào `config\Git\.gitconfig`.
- `-All`: bật tất cả bốn mục mở rộng (`Neovim`, `Windows Terminal`, `VS Code`, `Git`).
- `-DryRun`: chỉ xem trước các file sẽ thêm/cập nhật/xoá mà không sửa đĩa.
- `-Mirror`: xoá luôn file trong `config\` mà trên máy đã không còn, để repo khớp với máy. `-Mirror` chỉ chạy khi đích nằm trong repo, tránh xoá nhầm file ở nơi khác.
- `-Destination D:\path`: lưu sang thư mục khác; đường dẫn tương đối được tính từ thư mục repo.

Sau đó commit/push (hoặc copy sang USB/OneDrive) để dùng lại khi cài máy mới.

## 2. Dựng máy mới

Mở PowerShell 7 bình thường, **không** chạy "Run as administrator": Scoop cài theo user và bước cài Scoop sẽ từ chối khi cửa sổ elevated (các bước còn lại chạy elevated vẫn được).

```powershell
pwsh -ExecutionPolicy Bypass -File .\scripts\install.ps1
```

Lần đầu trên máy mới, execution policy của Windows mặc định là `Restricted` nên chính `install.ps1` cũng không chạy được — `-ExecutionPolicy Bypass` chỉ áp dụng cho lần chạy này. Script tự đặt policy `RemoteSigned` cho user ngay sau đó, nên các lần chạy sau chỉ cần `pwsh -File .\scripts\install.ps1`.

Script chạy theo thứ tự:

1. Đặt execution policy `RemoteSigned` cho user. Windows mặc định là `Restricted`, khiến PowerShell từ chối nạp profile nên mỗi lần mở terminal đều báo lỗi "not digitally signed".
2. Dọn user PATH và các biến môi trường dev (`JAVA_HOME`, `GHIDRA_INSTALL_DIR`, `NVM_HOME`...) nếu trỏ tới đường dẫn không còn tồn tại, đồng thời bỏ các mục trùng. Đây là nguyên nhân thường gặp của lỗi "The system cannot find the path specified.".
3. Cài Scoop từ `https://get.scoop.sh`.
4. Thêm các bucket cần cho danh sách app (mặc định là `extras` và `nerd-fonts`; dùng `-Apps` với bucket khác thì script tự thêm bucket đó).
5. Cài các app trong `$DefaultApps` (15 gói mặc định):
   - `sublime-text`, `nodejs` (kèm npm), `vscode` (lệnh `code`), `python`, `neovim` (`main/neovim`), `antigravity-ide` (`extras/antigravity-ide`)
   - git, 7zip, aria2, dark, lessmsi, innounp, scoop-search, scoop-completion, JetBrainsMono Nerd Font
6. Khôi phục profile trong `config\` vào `Documents\PowerShell`; file đang có được sao lưu thành `*.bak.<thời-gian>` trước khi ghi đè, và nhãn "Mark of the Web" được gỡ để profile nạp được. Profile đặt tiêu đề cửa sổ thành `PowerShell <phiên bản> - <thư mục hiện tại>`, nên tab Windows Terminal cho biết ngay đây là PowerShell 7 chứ không phải 5.1 hay `cmd`.
7. Trỏ Windows Terminal về profile PowerShell 7 và đặt Windows Terminal làm terminal mặc định của Windows (khoá `HKCU\Console\%%Startup`). Bước này chỉ đổi cấu hình của user, chạy lại nhiều lần vẫn vậy, và tự bỏ qua khi máy chưa cài Windows Terminal.
8. Cho file `.ps1` chạy bằng PowerShell 7 ở cả hai đường: menu chuột phải → "Run with PowerShell" (`HKCU\Software\Classes\SystemFileAssociations\.ps1\Shell\Windows.PowerShell.Run`) và double-click. Windows gắn verb chuột phải với Windows PowerShell 5.1, còn double-click đi qua ProgId `Microsoft.PowerShellScript.1`, nên bước này ghi đè cả hai: ProgId per-user `HKCU\Software\Classes\Microsoft.PowerShellScript.1\shell\open\command` = `"<pwsh.exe>" -NoLogo -File "%1"` và `HKCU\Software\Classes\.ps1` trỏ về ProgId đó. Mọi liên kết đều nằm trong `HKCU`, chỉ sửa khoá của user (không cần admin, không đụng `HKLM`), chạy lại nhiều lần vẫn vậy, và tự bỏ qua khi máy không có `pwsh`. Nếu Explorer vẫn mở file `.ps1` bằng Notepad (hoặc menu chuột phải chưa đổi), đăng xuất rồi đăng nhập lại hoặc khởi động lại Explorer để Windows nạp lại liên kết.

Thư mục `config\` đã có bản chụp profile của máy này, nên copy nguyên thư mục `windots` sang máy mới là dùng được ngay.

### Tuỳ chọn

| Tham số | Ý nghĩa |
|---|---|
| `-SkipScoop` | Không cài/kiểm tra Scoop |
| `-SkipApps` | Không cài app Scoop |
| `-SkipConfig` | Không khôi phục cấu hình PowerShell |
| `-SymlinkConfig` | Link profile tới file trong repo thay vì copy (sửa repo là máy đổi theo; cần Developer Mode hoặc quyền admin, lỗi thì tự fallback sang copy) |
| `-Apps main/neovim,extras/antigravity-ide,winget:Git.Git` | Cài danh sách app khác thay cho danh sách mặc định; hỗ trợ cả gói Scoop (`<bucket>/<app>`), `opencode-cli`/`opencode-desktop` và Winget (`winget:<id>`) |

Chỉ muốn khôi phục cấu hình:

```powershell
.\scripts\install.ps1 -SkipScoop -SkipApps
```

Chỉ muốn cài riêng Neovim và Antigravity IDE:

```powershell
.\scripts\install.ps1 -SkipScoop -SkipConfig -Apps "main/neovim,extras/antigravity-ide"
```

### Giao diện (GUI)

Mở nhanh bằng cách double-click `start-gui.cmd`, hoặc chạy trực tiếp `windots-gui.ps1` ở thư mục gốc của project:

```powershell
pwsh -NoProfile -File .\windots-gui.ps1
```

GUI là **wrapper mỏng**: nó dựng tham số rồi gọi `scripts\install.ps1`, `scripts\debloat-app.ps1`, `scripts\backup.ps1` và `scripts\doctor.ps1`, nên các lệnh CLI vẫn chạy y như cũ.

| Preset | Tham số truyền cho `scripts\install.ps1` |
|---|---|
| `Full` | không tham số — Scoop, app, khôi phục cấu hình |
| `Config only` | `-SkipScoop -SkipApps` |
| `Apps only` | `-SkipConfig -SymlinkConfig` |
| `Nothing` | cả bốn cờ `-SkipScoop -SkipApps -SkipConfig -SymlinkConfig` |
| `Custom` | tick **độc lập** từng cờ trong bốn cờ `-SkipScoop` / `-SkipApps` / `-SkipConfig` / `-SymlinkConfig`, thêm `-Apps` |

Trong tab **Install**, tick từng app muốn cài giống checklist ở tab Debloat. Ban đầu cả 15 app mặc định (bao gồm **Neovim** và **Antigravity IDE**) được chọn; **OpenCode CLI** và **OpenCode Desktop** là tùy chọn thêm, mặc định bỏ chọn. CLI cài qua gói npm chính thức `@opencode/cli` (tự cài Node.js qua Scoop nếu máy chưa có); Desktop tải và mở bộ cài Windows chính thức để người dùng hoàn tất. **Select all** chọn hết, **Clear selection** bỏ chọn hết. Ô **Additional apps** thêm các gói `bucket/app` ngoài danh sách, cách nhau bằng dấu phẩy; gói trùng chỉ truyền một lần. Không chọn app và để trống ô này sẽ **bỏ qua cài app**, không tự quay về danh sách mặc định.

Các cờ **Skip Scoop**, **Skip Apps**, **Skip Config** và **Symlink config** vẫn chỉnh độc lập; đổi preset không làm mất checklist đã chọn. Ngoài ra, mục **Install Scoop if not installed** hiển thị trạng thái Scoop hiện tại (`Scoop: Installed` / `Scoop: Not installed`), đồng bộ hai chiều với **Skip Scoop**, và có nút **Install Scoop** để cài nhanh riêng Scoop (`-SkipApps -SkipConfig`) khi máy chưa cài. Khi bật **Skip Apps**, checklist tạm bị khóa và không truyền app vào lệnh. GUI truyền danh sách đã chọn qua `-Apps`; bảng preset phía trên mô tả các cờ nền, còn CLI và `-PlanOnly` vẫn giữ hành vi cũ.

Trước khi chạy, GUI hiện **đúng lệnh** sẽ thực thi và hỏi xác nhận. Phần tóm tắt phía trên cho biết sẽ cài Scoop, số app tự chọn, và copy hay link cấu hình. Nút **Copy command** sao chép lệnh để dùng trong terminal; **Start install** bắt đầu và **Stop** yêu cầu dừng. Các lựa chọn bị khóa trong lúc chạy.

**Lưu ý:** preset `Nothing` chỉ bỏ qua Scoop, app và cấu hình; script vẫn thực hiện các bước thiết lập môi trường Windows. Muốn chỉ xem lệnh mà không thay đổi máy, dùng `-PlanOnly`.

Output chạy vào khung log; file log đầy đủ nằm ở `%TEMP%\windots-gui\`, và rơi về `%LOCALAPPDATA%\windots-gui\` khi `%TEMP%` không ghi được. Nút "Open log folder" mở thư mục đang dùng.

Cửa sổ elevated **không** bị chặn: `scripts\install.ps1` chỉ từ chối khi elevated ở bước cài Scoop, và chỉ khi máy chưa có Scoop. Vì vậy `Config only`, `Apps only` và `Nothing` chạy tốt trong cửa sổ admin; chỉ bước cài Scoop mới cần cửa sổ thường. Khi phát hiện elevated, GUI hiện banner cảnh báo và nút "Open normal terminal: help"; nếu kế hoạch có bước cài Scoop thì GUI hỏi lại trước khi chạy.

GUI có bốn tab **Install**, **Debloat Windows**, **Backup & Config** và **Doctor & Maintenance**:

- **Tab Install:** có ô tìm kiếm lọc nhanh theo tên/bucket/nhóm, tự gắn nhãn `[Installed]` cho các gói đã cài, bộ chọn **App profile** (`Default`, `Minimal`, `Full Dev + AI`) kèm nút **Export...** / **Import...** file JSON, tuỳ chọn **Install Scoop if not installed** kèm nút cài nhanh **Install Scoop**, và hỗ trợ thêm gói `winget:<id>` trong **Additional apps**.
- **Tab Debloat Windows:** có ô tìm kiếm trong 42 app, nút **Scan PC** quét các app thực tế đang cài trên máy để gắn nhãn `[Installed]` và bộ lọc **Installed** chỉ hiện app đang có.
- **Tab Backup & Config:** chạy `scripts\backup.ps1` trực tiếp trên GUI với tuỳ chọn sao lưu thêm **Neovim**, **Windows Terminal**, **VS Code** (`settings.json`, `keybindings.json`, `extensions.txt`), **Git** (`.gitconfig`), nút **Preview diff** (`-DryRun`), chọn thư mục đích (`Browse...`) và bật `-Mirror`.
- **Tab Doctor & Maintenance:** chạy `scripts\doctor.ps1` để kiểm tra sức khoẻ môi trường (PowerShell 7, execution policy, PATH/biến môi trường chết, trạng thái công cụ & IDE) và tuỳ chọn cập nhật (`-UpdateScoop`) / dọn dẹp cache Scoop (`-CleanupScoop`).

Để dọn ứng dụng Windows:

1. Mở tab **Debloat Windows**, tick từng ứng dụng trong danh sách 42 app (ví dụ Clipchamp, Outlook, Teams, Spotify, WhatsApp, Adobe Express, LinkedIn và Xbox). Ban đầu không app nào được chọn. **Select all apps** chọn cả danh sách; **Clear app selection** bỏ chọn tất cả. Danh sách là catalog được hỗ trợ, không khẳng định app đang cài trên máy; Preview sẽ kiểm tra thực tế.
2. Chọn riêng các nhóm/chính sách bổ sung ở bên phải nếu cần. Bỏ chọn hết app vẫn cho phép chỉ thay đổi Widgets, Bing hoặc nhóm khác đã tick.
3. Bấm **Preview cleanup** để chạy Dry Run, xem các thay đổi dự kiến trong khung log. Bước này không gỡ app hay sửa thiết lập.
4. Kiểm tra kết quả rồi bấm **Apply cleanup...**. Hộp xác nhận hiển thị số app đã chọn, lệnh thực thi và phạm vi ảnh hưởng.

Các tùy chọn gồm Xbox, Phone Link, OneDrive, chính sách Copilot, Widgets, tìm kiếm Bing và tạo restore point. **All** chỉ bật nhóm/chính sách bổ sung, không thay đổi checklist app và **không** bao gồm OneDrive hoặc restore point. Muốn gỡ Copilot app hãy tick **Copilot app** trong danh sách; tùy chọn Copilot bên phải chỉ bổ sung thay đổi chính sách.

GUI chạy bằng quyền của cửa sổ hiện tại: cửa sổ thường dọn app của user hiện tại; cửa sổ admin yêu cầu dọn mọi user và bản provisioned cho user tương lai (script có thể fallback, hãy đọc log). Các chính sách registry áp dụng cho user đang chạy. Muốn gỡ OneDrive hoặc tạo restore point, mở PowerShell bằng **Run as administrator**, chạy lại GUI và xem Preview ở cửa sổ đó trước khi Apply. GUI không tự nâng quyền giữa một lần chạy.

Nút **Stop** dừng tiến trình nhưng không hoàn tác thay đổi đã làm. Restore point là best-effort; lỗi tạo restore point không ngăn script tiếp tục. Exit code 0 cho biết tiến trình hoàn tất, không đảm bảo mọi thao tác yêu cầu đều đã được áp dụng: hãy đọc cảnh báo trong log.

`scripts\backup.ps1` vẫn chạy bằng CLI như mục 1.

Kiểm tra không cần mở cửa sổ:

```powershell
pwsh -NoProfile -File .\windots-gui.ps1 -PlanOnly -Preset ConfigOnly
pwsh -NoProfile -File .\windots-gui.ps1 -PlanOnly -Preset Custom -SkipScoop
pwsh -NoProfile -File .\windots-gui.ps1 -SelfTest
pwsh -NoProfile -File .\windots-gui.ps1 -SelfTest -Simulate
```

## 3. Dọn app rác Windows 11 (debloat)

Cách dễ nhất là double-click `scripts\debloat.cmd`: file này tự tìm PowerShell 7, xin quyền admin qua UAC và giữ cửa sổ mở để xem kết quả hoặc lỗi.

Cũng có thể mở PowerShell 7 quyền admin rồi chạy trực tiếp; khi chạy elevated, script gỡ app bằng `-AllUsers` nên áp dụng cho mọi tài khoản trên máy và xoá cả bản provisioned, nhờ vậy app không quay lại khi tạo user mới:

```powershell
# dọn mặc định
.\scripts\debloat-app.ps1

# dọn sâu: Xbox, Phone Link, Copilot, Widgets, tìm kiếm Bing
.\scripts\debloat-app.ps1 -All

# kèm gỡ OneDrive và tạo restore point trước khi làm
.\scripts\debloat-app.ps1 -All -RemoveOneDrive -CreateRestorePoint
```

Chọn riêng từng ứng dụng qua CLI:

```powershell
# Chỉ xem kế hoạch cho Clipchamp và Outlook
.\scripts\debloat-app.ps1 -SelectedApps 'Clipchamp.Clipchamp,Microsoft.OutlookForWindows'

# Chỉ thay đổi Widgets, không dọn danh sách app mặc định
.\scripts\debloat-app.ps1 -SkipDefaultApps -DisableWidgets
```

`-SelectedApps` dùng tên package trong catalog; tên lạ hoặc lựa chọn rỗng bị từ chối trước khi xử lý. Không kết hợp `-SelectedApps` với `-SkipDefaultApps`. Khi không truyền cả hai tham số, CLI dọn toàn bộ danh sách mặc định.

Danh sách mặc định gồm 42 package, trong đó `5319275A.WhatsAppDesktop`, `AdobeSystemsIncorporated.AdobeCreativeCloudExpress`, `7EE7776C.LinkedInforWindows`, `Microsoft.GamingApp`, `Microsoft.XboxApp`, `Microsoft.XboxGamingOverlay`, `Microsoft.XboxGameOverlay` và `Microsoft.XboxSpeechToTextOverlay` đã được gộp thêm. `Microsoft.XboxIdentityProvider` và `Microsoft.Xbox.TCUI` vẫn được bảo vệ. App chưa cài sẽ được bỏ qua. Adobe Express dùng identity **AdobeCreativeCloudExpress**; không phải Adobe Express Photos (Photoshop Express).

Truyền tham số qua `scripts\debloat.cmd` cũng được:

```powershell
.\scripts\debloat.cmd -All -RemoveOneDrive
```

Đừng right-click `debloat-app.ps1` rồi chọn "Run with PowerShell": Windows sẽ chạy bằng Windows PowerShell 5.1 nên cửa sổ mở rồi đóng ngay, trông như không có gì xảy ra. Script có cảnh báo và giữ cửa sổ 20 giây, nhưng cách đúng là dùng `scripts\debloat.cmd` hoặc `pwsh`.

Mặc định script xoá: Bing News/Weather/Finance/Sports/Travel, Get Help, Tips, Office Hub, Solitaire, 3D Viewer, Mixed Reality, Media Player cũ, Movies & TV, Feedback Hub, Maps, People, Skype, Teams (consumer), Clipchamp, Power Automate, To Do, Copilot, Outlook mới, Mail & Calendar, Cortana, Dev Home, Journal, Print3D, OneConnect, và vài app cài sẵn như Spotify/Disney/TikTok.

| Tham số | Ý nghĩa |
|---|---|
| `-IncludeXbox` | Xoá nhóm Xbox/Gaming |
| `-IncludePhoneLink` | Xoá Phone Link |
| `-RemoveOneDrive` | Gỡ OneDrive, không xoá dữ liệu trong thư mục OneDrive; kết quả uninstall được xác minh (exit code của `OneDriveSetup.exe` + kiểm tra client còn sót) |
| `-DisableCopilot` / `-DisableWidgets` / `-DisableBingSearch` | Tắt Copilot / nút Widgets / tìm kiếm web trong Start |
| `-CreateRestorePoint` | Tạo điểm khôi phục trước khi chạy |
| `-All` | Bật Xbox, Phone Link, Copilot, Widgets, Bing (không gồm OneDrive) |

Các app hệ thống và cần thiết (Store, Terminal, Calculator, Notepad, Paint, Photos, Camera, Snipping Tool, Clock, Sticky Notes, runtime VC++/XAML, Edge WebView2) nằm trong danh sách `$Protected` nên không bao giờ bị xoá, kể cả khi bạn sửa danh sách app. Script không có tính năng gỡ Microsoft Edge: muốn gỡ Edge thì dùng `winget uninstall Microsoft.Edge` hoặc Settings → Apps.

Script chỉ chạy bằng PowerShell 7. Nếu bị chạy bằng Windows PowerShell 5.1, script báo rõ và giữ cửa sổ lại thay vì đóng ngay.

## 4. Thêm hoặc bớt app

Mở `config\apps.json` (nguồn dữ liệu duy nhất dùng chung cho cả `scripts\install.ps1` và GUI `windots-gui.ps1`), chỉnh danh sách `apps` (định dạng `<bucket>/<app>`, đặt `"default": true/false`) và thêm bucket mới vào mảng `buckets` nếu cần. Tìm tên app bằng:

```powershell
scoop search <tên-app>
```

## 5. Quy trình Git

Xem [CONTRIBUTING.md](CONTRIBUTING.md) để biết cấu trúc repo, kiểm tra trước commit và quy ước phát triển. Metadata agent/kế hoạch cục bộ cùng kết quả test được bỏ qua bằng `.gitignore`.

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

Suite chạy bằng **Pester 6.2.0**, bản đóng gói tại `config\PowerShell\Modules\Pester`. Test runner nạp trực tiếp bản này, nên có thể chạy ngay sau khi clone bằng PowerShell 7 mà không cần chạy installer hoặc `Install-Module`. Truyền `-EmitTestResult` nếu muốn xuất file `testResults.xml`. Hiện có **229 test** trong 10 file, gồm cả `Gui.Install.Tests.ps1`, `OpenCode.Install.Tests.ps1`, `Gui.Ux.Tests.ps1`, `Gui.Debloat.Tests.ps1` và `Debloat.Selection.Tests.ps1`; helper dùng chung nằm ở `tests\Common.ps1`:

- `Install.Tests.ps1`: kiểm tra tĩnh `scripts\install.ps1` (không chạy script), kiểm tra runtime guard PowerShell 7, hợp đồng tham số, danh sách `$DefaultApps` (bao gồm `main/neovim` và `extras/antigravity-ide`), `Set-TerminalDefaults`, `Set-ScriptRunner`, `Write-Summary` (`pwsh`, `nvim`, `antigravity-ide`), thư viện `scripts\common.ps1` và profile PowerShell.
- `Backup.Tests.ps1`: chạy `scripts\backup.ps1 -Destination` vào thư mục tạm của Pester và kiểm tra `-Mirror` từ chối đích ngoài repo.
- `Debloat.Tests.ps1`: các bất biến an toàn của `scripts\debloat-app.ps1`, danh sách `$Protected`, `-All`, xác minh gỡ OneDrive và chạy `-DryRun`.
- `Syntax.Tests.ps1`: parse `windots-gui.ps1` ở gốc và toàn bộ `scripts\*.ps1`, kiểm tra cấu trúc thư mục và đảm bảo không còn file TUI.
- `Gui.Tests.ps1`: kiểm tra `scripts\gui-logic.ps1` và runtime harness cho `windots-gui.ps1`.
- `Gui.Install.Tests.ps1`: checklist, Neovim, Antigravity IDE, hai lựa chọn OpenCode độc lập, preview và khóa khi đang chạy.
- `OpenCode.Install.Tests.ps1`: test helper qua AST, mock npm/download/setup; kiểm tra lỗi, chữ ký và dọn file tạm, không cài thật.

Không test nào thay đổi máy.

## Ghi chú

- Sau khi chạy xong, mở terminal mới để nhận PATH mới (`code`, `python`, `node`, `subl`, `nvim`, `antigravity-ide`...).
- Máy mới cần Internet. `scripts\install.ps1` không cần quyền admin, còn `scripts\debloat-app.ps1` nên chạy bằng admin.
- Yêu cầu PowerShell 7 (đã test với 7.7.0): `scripts\backup.ps1` khai `#Requires -Version 7.0`; `scripts\install.ps1` và `scripts\debloat-app.ps1` dùng **runtime guard** (`$PSVersionTable.PSVersion.Major -lt 7` → in thông báo, giữ cửa sổ 20 giây, `exit 1`).
- Repo chỉ mang cấu hình PowerShell. Cấu hình riêng của VS Code, Sublime, Neovim, npm... chưa nằm ở đây; muốn mang theo thì thêm đường dẫn vào `scripts\backup.ps1` và `scripts\install.ps1`.
- Chạy `.\scripts\backup.ps1` mỗi khi sửa profile để repo luôn là bản mới nhất.
