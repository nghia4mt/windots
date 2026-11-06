# PRD — Bỏ DeepSeek Harness, thay bằng opencode / opencode-cli

- **Repo**: `D:\workSpace\windots` (branch `feature/audit-fixes`, working tree đang dirty — không commit)
- **Chế độ**: Sprint
- **Ngày**: 2026-11-06
- **Trạng thái**: approved-by-default (người dùng uỷ quyền tự quyết)

## 1. Mục tiêu

`install.ps1` của windots hiện cài **DeepSeek Harness** (Electron desktop per-user + shim `dsh`
qua update feed `download.deepseek.com`). Mục tiêu: **xoá toàn bộ đường cài DSH** khỏi repo và
thay bằng **opencode** (desktop) + **opencode-cli** (CLI) qua Scoop, để một máy Windows mới
bootstrap ra môi trường agent bằng opencode thay vì DSH.

## 2. Hiện trạng đã xác minh

| Sự thật | Bằng chứng |
|---|---|
| DSH desktop/CLI **đã không còn** trên máy này | `dsh` không có trên PATH; `%LOCALAPPDATA%\Programs\DeepSeek Harness` không tồn tại |
| Chỉ còn rác staging | `~\Documents\deepseek-harness` — 59 files, 2.52 MB |
| Nội dung staging | `vibe-kit\skills\` (8 `SKILL.md` generic TS/React), `vibe-kit\{AGENTS,WORKFLOW}.md`, `_tools\` (script RE asar), `_ref\` (theme palette vendored), `monokai-theme\`, `dsh-plugins.md` |
| Không có secret | không có API key / session / MCP config trong staging |
| opencode đã cài | `opencode v2.2.5`, scoop `versions/opencode2` + `versions/opencode2-desktop` |
| `opencode` chính là CLI | `opencode --help` → "OpenCode command line interface"; manifest trỏ `@opencode/cli-windows-x64` |
| Repo `dotfiles` (cwd) không liên quan | 0 hit `deepseek|harness|opencode` |

### Vì sao làm ở `windots`
`dotfiles` là dotfiles Fedora (zsh/nvim/tmux), không chứa code cài DSH. Coupling duy nhất nằm ở
`windots/install.ps1`. Người dùng yêu cầu "sửa code tự động từ project này" → chọn repo chứa code thật.

## 3. Phạm vi

### In scope
1. `install.ps1`: xoá biến `$Dsh*`, xoá 8 hàm DSH (`Get-DshInstalledVersion`, `Get-DshFeedValue`,
   `ConvertFrom-DshFeed`, `Get-DshRelease`, `Convert-HexToBase64`, `Test-FileSha512`,
   `Install-DeepSeekHarness`, `Set-DshCli`), xoá 2 lời gọi ở `main`, xoá check `dsh` ở summary.
2. `install.ps1`: thêm bucket `versions`; thêm app `versions/opencode2` (CLI) và
   `versions/opencode2-desktop` (GUI) vào `$DefaultApps`; thêm check `opencode` ở summary.
3. `README.md` + `CHANGELOG.md`: bỏ mọi mô tả DSH, ghi lại bước opencode.
4. `tests/Install.Tests.ps1`: thêm regression test chặn DSH quay lại và chốt app list có opencode.
5. Dọn máy: archive 8 `SKILL.md` + 2 template vào `.project/_archive/`, rồi **xoá thẳng**
   `~\Documents\deepseek-harness` (người dùng chọn "Xoá thẳng", không backup 7z).

### Out of scope
- Cài package / chạy `install.ps1` (thay đổi PATH + Scoop) — cần duyệt riêng.
- Cập nhật `first_video/.dsh/skills` và `first_video/docs/PLUGINS_RESEARCH.md` (tham chiếu DSH còn sót).
- Migrate skills vào `~\.config\opencode\skills\` (đổi hành vi agent đang dùng — cần duyệt riêng).
- Commit / push / mở PR.
- Thêm `-DryRun` cho `install.ps1`.

## 4. Acceptance criteria

- [x] **AC1** Đường **cài** DSH biến mất: không `DeepSeek`, không `deepseek.com`, không
      `Test-FileSha512|Convert-HexToBase64`, không hàm `*Dsh*`, không biến `$Dsh*`.
      *Đã sửa so với bản đầu:* chữ `dsh` **được phép** xuất hiện trong code dọn dẹp legacy
      (`Remove-LegacyAgentInstall` xoá `dsh.cmd`/`dsh`), vì đó là removal, không phải install.
- [ ] **AC2** `install.ps1` parse sạch bằng `[Parser]::ParseFile` (0 error).
- [ ] **AC3** `$Buckets` chứa `'versions'`; `$DefaultApps` chứa `versions/opencode2` và
      `versions/opencode2-desktop`, mọi entry vẫn đúng form `<bucket>/<app>`.
- [ ] **AC4** Summary có check `opencode` trỏ `scoop\shims\opencode.exe`, không còn `dsh`.
- [ ] **AC5** `README.md` + `CHANGELOG.md` không còn "DeepSeek Harness"/`dsh` (trừ dòng lịch sử CHANGELOG cũ).
- [ ] **AC6** Test mới fail nếu `dsh`/`DeepSeek` xuất hiện lại trong `install.ps1`.
- [ ] **AC7** `pwsh -File .\tests\Run-Tests.ps1` → toàn bộ pass (baseline hiện tại: 19 test).
- [x] **AC8** `Test-Path ~\Documents\deepseek-harness` → `False`. Không archive — người dùng
      chọn "Xoá thẳng"; 59 files / 2.52 MB đã xoá, chỉ còn shim dọn dẹp trong installer.
- [x] **AC9** `Remove-LegacyAgentInstall` gỡ v1 (`opencode`, `opencode-desktop`) và các shim
      `dsh*`, rồi `scoop reset opencode2` để dựng lại shim dùng chung bị v1 mang đi.

## 5. Giả định (đã được uỷ quyền tự quyết)

- A1 "opencode-cli" = binary `opencode` sẵn có; **không** cài thêm package npm riêng.
- A2 "opencode" (GUI) = `versions/opencode2-desktop`; giữ cả hai cho đối xứng với DSH desktop + CLI.
- A3 Xoá `Convert-HexToBase64` / `Test-FileSha512` vì chỉ DSH dùng (đã grep, không có call site khác).
- A4 Giữ `Add-UserPath` (hàm dùng chung, còn dùng ở nơi khác).

## 6. Rủi ro

| Rủi ro | Giảm thiểu |
|---|---|
| Xoá nhầm helper còn dùng | Đã grep call site trước khi lập task; test AST sẽ bắt lỗi |
| Working tree dirty (`M README.md`, untracked `.opencode/`, `tests/`) | Không commit; chỉ sửa file trong scope; báo rõ diff |
| `opencode2` xung đột `opencode` v1 (manifest notes) | Chỉ ghi trong README; không tự uninstall |
| Xoá staging không backup | 8 skills + template được archive vào repo trước khi xoá |
| `install.ps1` không có dry-run | Không chạy script; verify bằng Pester + parse |

## 7. Câu hỏi mở

Không còn — người dùng chọn "tự quyết" và "Xoá thẳng".
