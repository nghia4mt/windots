# Changelog

Mọi thay đổi đáng chú ý của repo này được ghi ở đây.
Định dạng theo [Keep a Changelog](https://keepachangelog.com/vi/1.1.0/) và [Semantic Versioning](https://semver.org/lang/vi/).

## [Unreleased]

## [1.5.0] - 2026-11-24

### Added

- `scripts\debloat-browser.ps1`, `scripts\gui-logic.ps1`, `scripts\gui-panels.ps1` & `windots-gui.ps1`: bổ sung tuỳ chọn **Secure DNS (DNS-over-HTTPS)** cho Microsoft Edge và Google Chrome qua HKCU browser policies (`DnsOverHttpsMode`, `DnsOverHttpsTemplates`) với các preset sẵn có (**Cloudflare**, **Cloudflare Security/Family**, **Google**, **Quad9**, **AdGuard**, **AdGuard Family**, **NextDNS Public**, **OpenDNS**, **Automatic**, **Off**) và **Custom DoH URL** có kiểm tra định dạng `https://` hợp lệ, hoàn tác 100% qua Restore.
- `windots-gui.ps1`: tự động hiện popup xác nhận nâng quyền **Administrator (UAC)** (`Request-GuiElevation`, `Start-GuiElevatedRelaunch`) và mở lại đúng tab đang làm việc (`-InitialTab`) khi chạy các thao tác yêu cầu quyền Admin (gỡ OneDrive, tạo System Restore point, cài lại/sửa chữa Edge, gỡ app Win32 toàn máy); bổ sung nút **Restart as Admin** trên thanh tiêu đề khi đang mở ở chế độ thường.
- `config\README.md` cùng các thư mục cấu hình chuẩn hoá sẵn (`config\Neovim\`, `config\WindowsTerminal\`, `config\VSCode\`, `config\Git\`): tối ưu bố cục thư mục `config\` để người dùng đặt sẵn cấu hình cá nhân và sao chép/khôi phục nhanh khi đổi máy mới.

### Changed

- `windots-gui.ps1` & `scripts\gui-panels.ps1`: mở giao diện mặc định **bỏ chọn (uncheck) toàn bộ** các mục ở cả tab **Install** (danh sách app, Scoop, Restore config, Symlink; dropdown Profile bắt đầu ở `Select profile...`) và tab **Debloat Browser** để tránh chạy nhầm thao tác ngoài ý muốn.
- `scripts\common.ps1`, `scripts\install.ps1` & `scripts\backup.ps1`: tự động bỏ qua file `.gitkeep` và không tạo thư mục đích trống khi các thư mục con trong `config\` chưa có file cấu hình thật; `-Mirror` giữ nguyên `.gitkeep`.

## [1.4.0] - 2026-11-24

### Added

- `scripts\debloat-browser.ps1` & tab **Debloat Browser** trên GUI (`New-GuiBrowserDebloatPlan`): dọn các tính năng không cần thiết trên **Microsoft Edge** (Copilot/Sidebar/AI, Shopping/Rewards/Wallet/Collections, MSN News/sponsored sites/promos, telemetry/tracking, Startup Boost/chạy nền/PDF upsell) và **Google Chrome** (Gemini/GenAI/Help Me Write/Tab AI, Privacy Sandbox ads & Shopping list, telemetry/surveys/promo tabs, chạy nền/Lens overlay/prefetch) bằng HKCU browser policy chính thức (không cần Admin, không ảnh hưởng bookmark/mật khẩu/extension, hỗ trợ `-DryRun`, `-Action Status` và hoàn tác 100% qua `-Action Restore`).
- `scripts\gui-panels.ps1`: tách các tab phụ ra khỏi `windots-gui.ps1` và bổ sung `Start-GuiBackgroundScan` để nút **Scan PC** trên tab Debloat và Uninstall Apps chạy bất đồng bộ trên Runspace nền mà không làm đơ giao diện.
- `scripts\tweaks.ps1` & tab **Performance & Privacy**: tách riêng **Animations & visual effects** (`-DisableAnimations`, `-DisableTransparency`) và **Privacy & Explorer items** (`-DisableRecentFiles`, `-DisableTelemetryAds`, `-ClassicContextMenu`, `-DevExplorer`) thành 2 chức năng độc lập qua `-Action Apply` / `-Action Restore` (giữ tương thích ngược với `-Action DisableAnimations` / `-Action RestoreAnimations`); bổ sung **Classic Windows 10 context menu** và **Dev File Explorer** kèm `-DryRun` và `-Action Status`.
- `scripts\doctor.ps1`, `config\apps.json` & tab **Doctor & Maintenance**: bổ sung kiểm tra danh sách ứng dụng tự khởi động (`HKCU`/`HKLM` `Run` keys, chỉ đọc), tuỳ chọn cập nhật toàn bộ gói Winget (`-UpdateWinget` -> `winget upgrade --all`) và tính năng **cài lại / sửa chữa Microsoft Edge** (`-ReinstallEdge`: tự động phát hiện và gỡ các policy chặn `EdgeUpdate`, IFEO hijack và khoá `DENY ACL` trên cả thư mục `Program Files (x86)\Microsoft\Edge*` lẫn `%LOCALAPPDATA%\Microsoft\Edge*`, cài lại qua `winget install Microsoft.Edge --force` hoặc fallback bộ cài chính thức có xác thực chữ ký Microsoft; đồng thời thêm `winget:Microsoft.Edge` vào danh mục tuỳ chọn của tab Install).

## [1.3.0] - 2026-11-23

### Added

- `scripts\tweaks.ps1` & tab **Performance & Privacy** trên GUI (`New-GuiTweakPlan`): tắt hoặc khôi phục toàn bộ hiệu ứng animation của Windows 11 (`MinAnimate`, `UserPreferencesMask`, `MenuShowDelay`, `TaskbarAnimations`, DWM Aero Peek và `SystemParametersInfo` live broadcast), tắt sạch **Recent files / Quick Access / Start & Jump Lists** (`-DisableRecentFiles`, kèm xoá lịch sử shortcut/Jump Lists cũ), chặn **trình theo dõi, telemetry & quảng cáo Windows** (`-DisableTelemetryAds`: Advertising ID, ContentDeliveryManager Start/Settings/Lock Screen ads, Explorer sync banners, feedback/tailored diagnostics, chính sách `HKLM` và dịch vụ `DiagTrack`/`dmwappushservice` khi chạy Admin), tuỳ chọn tắt độ trong suốt (`-DisableTransparency`), khởi động lại Explorer (`-RestartExplorer`) và xem trước an toàn (`-DryRun`).
- `scripts\app-inventory.ps1`, `scripts\uninstall-app.ps1` & tab **Uninstall Apps** trên GUI (`New-GuiUninstallPlan`): quét và tìm ứng dụng đã cài trên máy (Win32 Registry, Scoop, Microsoft Store), lọc theo từ khoá & nguồn, tick chọn nhiều app, xem trước bằng `-DryRun` và gỡ sạch kèm dọn thư mục dữ liệu thừa (`-CleanLeftovers` / `--purge`) với lớp bảo vệ đường dẫn an toàn (`Test-SafeLeftoverPath`) và bảo vệ ứng dụng hệ thống (`Test-ProtectedInstalledApp`).
- `scripts\doctor.ps1` & tab **Doctor & Maintenance** trên GUI (`New-GuiDoctorPlan`): kiểm tra sức khoẻ môi trường Windows (PowerShell 7, execution policy, PATH/biến môi trường chết, công cụ & IDE) cùng tuỳ chọn bảo trì Scoop (`-UpdateScoop`, `-CleanupScoop`).
- `config\apps.json` & GUI tab **Install**: thêm các profile cài đặt sẵn (`Default`, `Minimal`, `Full Dev + AI`) cùng nút **Export...** / **Import...** JSON (`Get-GuiAppProfile`, `Export-GuiAppProfile`, `Import-GuiAppProfile`).
- `scripts\backup.ps1`, `scripts\install.ps1` & tab **Backup & Config**: mở rộng sao lưu/khôi phục cho **VS Code** (`-IncludeVSCode`, kèm xuất `extensions.txt`) và **Git** (`-IncludeGit`), đồng thời bổ sung `-DryRun` và nút **Preview diff** trên GUI.
- `scripts\install.ps1`: hỗ trợ cài đặt đa nguồn với tiền tố `winget:<id>` (`Install-WingetApp`) song song với Scoop `<bucket>/<app>` và OpenCode.
- `start-gui.cmd`: launcher double-click (ASCII/CRLF) ở thư mục gốc giúp tìm PowerShell 7 và khởi chạy `windots-gui.ps1`.
- `scripts\gui-runner.ps1`: tách toàn bộ logic quản lý tiến trình con và thu log bất đồng bộ ra khỏi `windots-gui.ps1`.
- `config\apps.json`: tách danh mục app & bucket thành nguồn dữ liệu duy nhất dùng chung cho cả `scripts\install.ps1` và `scripts\gui-logic.ps1`.
- `windots-gui.ps1` & `scripts\backup.ps1`: bổ sung tab **Backup & Config** trên GUI (`New-GuiBackupPlan`), hỗ trợ sao lưu và khôi phục thêm cấu hình **Neovim** (`-IncludeNeovim`) và **Windows Terminal** (`-IncludeWindowsTerminal`), chọn thư mục đích và chế độ `-Mirror`.
- `windots-gui.ps1`: bổ sung ô tìm kiếm lọc nhanh trên cả tab **Install** và **Debloat Windows**, tự động hiển thị trạng thái `[Installed]` cho gói Scoop/OpenCode, cùng nút **Scan PC** + bộ lọc **Installed** trên tab Debloat.
- `windots-gui.ps1`: bổ sung tuỳ chọn **Install Scoop if not installed** kèm trạng thái phát hiện Scoop (`Scoop: Installed` / `Scoop: Not installed`) và nút **Install Scoop** cài nhanh riêng Scoop (`-SkipApps -SkipConfig`) ngay trong tab Install.
- `windots-gui.ps1`: thiết kế lại giao diện WinForms theo layout responsive (`TableLayoutPanel`/`FlowLayoutPanel`), kích thước gọn `1040x808`, header bar nền tối, thẻ tóm tắt/cảnh báo phân tách rõ ràng, nút bấm phẳng phân cấp màu và khung log terminal nền tối dễ đọc.
- Xoá toàn bộ các file và helper liên quan đến TUI (`windots.ps1`, `windots.cmd`, `tests\Menu.Tests.ps1`, cùng `Get-MenuOption`/`Resolve-MenuChoice`/`Test-MenuScoopWarning` trong `scripts\gui-logic.ps1`).
- `scripts\install.ps1` & `scripts\gui-logic.ps1`: thêm **Neovim** (`main/neovim`) và **Antigravity IDE** (`extras/antigravity-ide`) vào danh sách cài đặt mặc định, checklist GUI và bước kiểm tra `Write-Summary` (`nvim`, `antigravity-ide`).
- Tổ chức lại cấu trúc project: đưa `windots-gui.ps1` ra thư mục gốc project, gom toàn bộ các script nhỏ lẻ (`install.ps1`, `backup.ps1`, `debloat-app.ps1`, `windots.ps1`, `windots.cmd`, `debloat.cmd`, `common.ps1`, `debloat-catalog.ps1`, `gui-logic.ps1`) vào một thư mục duy nhất `scripts\`, xoá thư mục cũ `gui\`, `lib\`, `.project\` và file rác `testResults.xml`.
- Tối ưu code: so sánh kích thước file trước khi băm SHA-256 trong `Test-FileEqual`, dùng `HashSet` không phân biệt hoa/thường trong `backup.ps1`, dùng `List<T>` thay vì nối mảng `+=` trong vòng lặp, loại bỏ các lời gọi lặp trong `windots.ps1`/`debloat-catalog.ps1`/`windots-gui.ps1`, dọn file stub sau `-Simulate` và chỉ xuất `testResults.xml` khi truyền `-EmitTestResult`.
- `install.ps1`: thêm bước `Set-TerminalDefaults` — trỏ `defaultProfile` của Windows Terminal sang profile PowerShell 7 (`{574e775e-4f2a-5b96-ac1e-a2962a402336}`) và đặt Windows Terminal làm terminal mặc định của Windows (`HKCU\Console\%%Startup`); chỉ sửa cấu hình của user, chạy lại nhiều lần vẫn vậy, tự bỏ qua khi máy chưa cài Windows Terminal. Phần summary cũng kiểm tra `pwsh`.
- `install.ps1`: thêm bước `Set-ScriptRunner` — ghi đè verb "Run with PowerShell" của file `.ps1` trong `HKCU\Software\Classes\SystemFileAssociations\.ps1\Shell\Windows.PowerShell.Run` để chuột phải → "Run with PowerShell" mở PowerShell 7 thay vì Windows PowerShell 5.1; đồng thời gán ProgId per-user `HKCU\Software\Classes\Microsoft.PowerShellScript.1` (command `"<pwsh.exe>" -NoLogo -File "%1"`) và trỏ `HKCU\Software\Classes\.ps1` về ProgId đó, nên double-click file `.ps1` cũng chạy PowerShell 7. Chỉ sửa khoá của user (không cần admin, không đụng `HKLM`), chạy lại nhiều lần vẫn vậy, tự bỏ qua khi máy không có `pwsh`.
- `gui\windots-gui.ps1`: GUI WinForms cho `install.ps1`, mở bằng `pwsh -NoProfile -File .\gui\windots-gui.ps1` — chọn preset `Full` / `Config only` / `Apps only` / `Nothing` hoặc `Custom` (tick từng cờ, thêm `-Apps`), xem trước đúng lệnh, xác nhận rồi mới chạy, log realtime kèm exit code. Log đầy đủ ở `%TEMP%\windots-gui\` (fallback `%LOCALAPPDATA%\windots-gui\` khi `%TEMP%` không ghi được). Đây là wrapper mỏng: script production không đổi nên **hành vi CLI giữ nguyên**, các lệnh `install.ps1` cũ vẫn dùng như trước.
- `gui\windots-gui.ps1`: cảnh báo và cho relaunch không admin khi cửa sổ elevated. Elevated **không** chặn Run: `install.ps1` chỉ từ chối khi elevated ở bước cài Scoop và chỉ khi máy chưa có Scoop (`install.ps1:263-271`), nên `Config only` / `Apps only` / `Nothing` vẫn chạy được trong cửa sổ admin; GUI chỉ hỏi lại khi kế hoạch có bước cài Scoop. Thêm switch `-PlanOnly` (nhận cả `-Preset Custom` cùng bốn cờ), `-SelfTest`, `-SelfTest -Simulate` để kiểm tra lệnh và pipeline log mà không mở cửa sổ, không ghi gì lên máy. Chưa có GUI cho `backup.ps1` và `debloat-app.ps1`.
- `README.md`: thêm mục GUI (lệnh mở, bảng preset, vị trí log, cảnh báo elevated) và ghi rõ GUI không thay CLI.
- `windots.cmd`: menu text mở bằng double-click, gồm `Full`, `ConfigOnly`, `AppsOnly`, `Custom` và `Q`; preview lệnh chạy `install.ps1` rồi yêu cầu xác nhận `[y/N]` (`N` quay lại menu). Lỗi khởi tạo hoặc child exit khác 0 giữ cửa sổ bằng `pause`; nếu elevated và kế hoạch có bước Scoop thì cảnh báo, hỏi lại và không tự mở UAC. CLI và GUI WinForms hiện có không đổi.

- `gui\gui-logic.ps1`: thêm ba helper thuần cho menu (`Get-MenuOption`, `Resolve-MenuChoice`, `Test-MenuScoopWarning`) và `Join-GuiArgumentLine` để dựng lại dòng tham số từ danh sách token (một token chỉ được coi là switch khi nằm trong whitelist switch **và** không phải giá trị của `-Apps`), nên preview trong menu và argv thật không còn lệch nhau với app có tên bắt đầu bằng `-`. `New-GuiCommandLine` dùng chung helper này; GUI WinForms vẫn giữ bản sao cục bộ của nó.
- Suite test: **177 test**, gồm `tests\Menu.Tests.ps1` mới (menu text, `-PlanOnly`/`-SelfTest`/`-Simulate`, EOF không treo) và phần `windots.cmd` trong `tests\Syntax.Tests.ps1` (ASCII/CRLF, ba bước dò `pwsh`, `pause` chỉ khi exit khác 0, không `-NoExit`/`RunAs`/đường dẫn tuyệt đối).

### Changed

- `windots-gui.ps1`: tinh giản tab **Install** thành chế độ Install duy nhất với bố cục 2 cột thoáng hơn — bỏ thanh Preset 5 lựa chọn, các cờ phủ định `Skip Scoop` / `Skip Apps` / `Skip config` và cụm nút `Export...` / `Import...`; gộp tuỳ chọn thành 1 thẻ khẳng định gọn gàng (**Install Scoop if not installed**, **Restore PowerShell & editor config**, **Use symlink**) và đặt bộ chọn nhanh profile ngay cạnh ô tìm kiếm.
- `install.ps1`: đổi `main/nodejs-lts` thành `main/nodejs` trong `$DefaultApps` (Node.js bản mới nhất, kèm npm); đường dẫn summary của `node`/`npm` cập nhật theo.
- `README.md`: viết lại gọn hơn, bỏ các mô tả không còn đúng (chi tiết git flow cũ, SHA-512, phạm vi xoá Edge) và ghi rõ phạm vi của `-AllUsers`, `-Mirror`.
- `config\PowerShell\Microsoft.PowerShell_profile.ps1`: block đầu profile đặt tiêu đề cửa sổ thành `PowerShell <phiên bản> - <thư mục hiện tại>` (qua `$Host.UI.RawUI.WindowTitle`, bọc `try/catch`), nên tab Windows Terminal hiện `PowerShell 7.7.0 - D:\workSpace\windots` thay vì đường dẫn `pwsh.exe` — thấy ngay file `.ps1` vừa double-click chạy bằng PowerShell 7 chứ không phải 5.1.
- Helper dùng chung được tách ra `lib\common.ps1` (98 dòng): `Write-Step`/`Write-Info`/`Write-Ok`/`Write-Warn`/`Write-Fail`, `Test-IsAdministrator`, `Test-PathExists`, `Test-FileEqual`, `Get-DocumentsFolder`, `Copy-Tree`. `install.ps1`, `backup.ps1` và `debloat-app.ps1` (cả ba script production) đều dot-source file này; bản copy riêng của từng helper trong mỗi script bị xoá nên sửa một chỗ là cả ba đổi theo.
- `install.ps1`: bỏ `#Requires -Version 7.0`, thay bằng **runtime guard** ngay đầu file (`$PSVersionTable.PSVersion.Major -lt 7` → in thông báo + `Start-Sleep -Seconds 20` + `exit 1`). Double-click bằng Windows PowerShell 5.1 giờ hiện lỗi đọc được thay vì cửa sổ loé lên rồi tắt (mệnh đề `#Requires` bị thi hành trước cả khi script kịp in hướng dẫn). `backup.ps1` vẫn giữ `#Requires -Version 7.0`; `debloat-app.ps1` giữ runtime guard sẵn có.
- `backup.ps1`: rút gọn còn 138 dòng — dùng `Copy-Tree`, `Test-FileEqual` và `HashSet` thay cho vòng lặp so sánh/hash tự viết; hành vi `-Mirror` và `-Destination` không đổi.
- `debloat-app.ps1`: `-RemoveOneDrive` **xác minh kết quả uninstall** (exit code của `OneDriveSetup.exe` + kiểm tra client còn sót) thay vì coi như đã gỡ xong; thêm `Write-Removed` để báo các mục đã gỡ.
- Bộ test được tổ chức lại: helper dùng chung vào `tests\Common.ps1`, `Install.Tests.ps1` chia theo `Describe` (`PowerShell 7 requirement`, `install.ps1 contract`, `Windows Terminal defaults`, `.ps1 runner verb`, `install.ps1 ships no agent harness`, `shared helper library`, `shipped PowerShell profile`); suite hiện có **177 test** trong sáu file (`Install`, `Backup`, `Debloat`, `Syntax`, `Gui`, `Menu`).

### Removed

- `install.ps1`: bỏ tự động cài **Discord** (`extras/discord`), **Google Chrome** (`extras/googlechrome`) và **Telegram Desktop** (`extras/telegram`) khỏi `$DefaultApps`; không còn nhánh bỏ qua bản Scoop của Chrome khi máy đã có Chrome hệ thống (`Test-SystemChrome` bị xoá) và không còn kiểm tra `chrome` ở phần summary.
- `install.ps1`: bỏ **DeepSeek Harness** (tải installer từ `download.deepseek.com`, kiểm tra SHA-512, cài silent per-user) cùng shim lệnh `dsh` trong `~\.local\bin` và bước thêm thư mục đó vào PATH — đảo ngược thay đổi ở 1.2.0.
- `install.ps1`: chỉ còn xoá các shim cũ của DSH là `dsh` và `dsh.cmd` trong `%USERPROFILE%\.local\bin`; bước gỡ gói Scoop v1 và dựng lại shim v2 đã bỏ.
- `install.ps1`: xoá hẳn `Remove-LegacyShims` — repo không còn code dọn shim `dsh`/`dsh.cmd`, nên script giờ không còn dấu vết DeepSeek Harness nào, kể cả phần dọn dẹp. Máy nào còn shim cũ thì xoá tay.
- `install.ps1`: bỏ hoàn toàn tính năng cài opencode — không còn `versions/opencode2` / `versions/opencode2-desktop` trong `$DefaultApps`, không còn bucket `versions`, không còn bước gỡ bản v1 và không còn kiểm tra `opencode` ở phần summary.
- `debloat-app.ps1`: bỏ `-RemoveEdge`, `-RemoveEdgeProfile` cùng toàn bộ hàm/hằng Edge; script không còn gỡ Edge hay xoá dữ liệu Edge (WebView2 vẫn nằm trong danh sách bảo vệ).

### Fixed

- `install.ps1`: mở Windows Terminal không còn báo lỗi "not digitally signed" — execution policy `RemoteSigned` giờ được đặt cho user ở mọi lần chạy (trước đây lệnh này nằm sau nhánh "Scoop đã có sẵn" nên máy đã cài Scoop vẫn giữ policy `Restricted`, khiến PowerShell không nạp được profile); profile và installer tải về cũng được gỡ nhãn "Mark of the Web" để `RemoteSigned` không chặn.
- `install.ps1`: `-SymlinkConfig` không còn xoá mất profile gốc khi tạo symlink thất bại; file đang có luôn được sao lưu `*.bak.<thời-gian>` trước khi thay, và lỗi ở một file không dừng cả bước khôi phục.
- `install.ps1`: đọc feed cập nhật chịu được URL tương đối hoặc có dấu cách; version lạ bị từ chối trước khi dùng làm tên file tạm; kiểm tra exit code của installer và dùng tên file tạm ngẫu nhiên.
- `install.ps1`: chạy installer Scoop như một script riêng thay cho `Invoke-Expression`; bucket được suy ra từ danh sách app nên `-Apps` với bucket khác hoạt động; app cài lỗi được đưa vào danh sách thử lại.
- `install.ps1`: kiểm tra SHA-512 chạy được trên mọi PowerShell 7 (không phụ thuộc `[Convert]::FromHexString`) và so sánh hash phân biệt chữ hoa/thường.
- `backup.ps1`: `-Mirror` chỉ chạy khi đích nằm trong repo, tôn trọng các mẫu `*.bak*`/`*.log`/`*.tmp`; lỗi ở một file không làm hỏng cả bản snapshot; `-Destination` tương đối tính từ thư mục repo.
- `debloat-app.ps1`: bản provisioned được tra theo đúng identity (trước đây hầu như không bị xoá), lỗi truy vấn Appx được báo thay vì coi là "not installed", và script trả exit code 1 khi còn việc chưa xử lý.
- `debloat-app.ps1`: `-RemoveEdgeProfile` dùng được độc lập; gói Edge MSIX chỉ bị gỡ khi xoá dữ liệu, tránh mất bookmark/history ngoài ý muốn; `-IncludeXbox`/`-All` không còn gỡ `XboxIdentityProvider`/`Xbox.TCUI`; lỗi ghi registry không dừng cả script.
- `debloat.cmd`: tham số có dấu cách được truyền đúng qua UAC và exit code phản ánh kết quả thật (kể cả khi UAC bị huỷ).
- `install.ps1`: giá trị delegation của Windows Terminal được đọc qua `GetValue()` thay vì `Get-ItemProperty` — trên máy mới key `HKCU\Console\%%Startup` rỗng, `Set-StrictMode -Version Latest` biến thuộc tính thiếu thành exception nên terminal mặc định không bao giờ được đặt; giờ đọc thiếu giá trị trả `$null` và đặt bình thường.
- `install.ps1`: thoát với exit code 1 khi có app/bucket cài thất bại (trước đây script không có lệnh `exit` nào nên CI không phát hiện được failure).
- `backup.ps1`: thoát với exit code 1 khi có file backup lỗi (trước đây chỉ in cảnh báo rồi thoát 0).
- `tests\Run-Tests.ps1`: pin Pester ≥ 6.0 qua `#Requires -Modules` để suite không chạy âm thầm trên bản Pester cũ của host.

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
