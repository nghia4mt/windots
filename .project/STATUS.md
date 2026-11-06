# STATUS — bỏ DeepSeek Harness, thay bằng opencode

- **Cập nhật**: 2026-11-06
- **Chế độ**: Sprint
- **Phase hiện tại**: P8 — ship report (đã verify, chưa commit)
- **Repo**: `D:\workSpace\windots`, branch `feature/audit-fixes` (working tree dirty từ trước)

## Quyết định đã chốt

| # | Quyết định | Lý do |
|---|---|---|
| D1 | Làm ở `windots`, không phải `dotfiles` | `dotfiles` là dotfiles Fedora, 0 hit liên quan; coupling duy nhất ở `windots/install.ps1` |
| D2 | `opencode-cli` = binary `opencode` (scoop `versions/opencode2`) | `opencode --help` = "OpenCode command line interface"; không cài package riêng |
| D3 | "opencode" GUI = `versions/opencode2-desktop` | Đối xứng với DSH desktop + CLI |
| D4 | Xoá thẳng `~\Documents\deepseek-harness`, không archive | Người dùng chọn tường minh "Xoá thẳng" |
| D5 | Thêm cleanup legacy (gỡ v1 + shim `dsh*`) | Reviewer P1: `main/opencode` và `versions/opencode2` tranh shim `opencode.exe` |
| D6 | `scoop reset opencode2` sau khi gỡ v1 | Leader phát hiện: uninstall v1 xoá shim dùng chung, `Install-AppList` sẽ skip v2 |

## Bằng chứng kiểm chứng (leader tự chạy)

| Lệnh | Kết quả |
|---|---|
| `pwsh -NoProfile -File .\tests\Run-Tests.ps1` | `Tests Passed: 28, Failed: 0, Skipped: 0` — exit 0 (baseline 19 → +9) |
| AC script (21 assert, `windots-verify.ps1`) | `FAILURES: 0`, exit 0 |
| `[Parser]::ParseFile install.ps1` | 0 error |
| `Select-String install.ps1 -Pattern 'DeepSeek\|deepseek.com\|Test-FileSha512'` | 0 hit |
| AST: hàm `*Dsh*` / biến `$Dsh*` | 0 (21 hàm còn lại) |
| `Test-Path ~\Documents\deepseek-harness` | `False` (đã xoá 59 files / 2 520 770 bytes) |
| `git diff --stat` | `.gitignore +3, CHANGELOG.md 11, README.md 25, install.ps1 280 (-235 net)` |

## Lần chạy thật end-to-end (2026-11-06)

`pwsh -NoProfile -File .\install.ps1` trên chính máy này — **không lỗi, exit 0**.

| Bước | Kết quả |
|---|---|
| Repair PATH/env | `no stale entries` |
| Remove-LegacyAgentInstall | `resetting opencode2 (2.2.5)` → `rebuilt the opencode v2 shims`; giữ `~\.local\bin` vì còn `firecrawl.cmd` (không phải của script) |
| Buckets | `extras`, `nerd-fonts`, `versions`, `main` — already present |
| App list (18 app) | tất cả `already installed`, gồm `opencode2` + `opencode2-desktop` |
| Restore config | 0 file restored (đã up to date) |
| Summary | `scoop, git, node, npm, python, code, chrome, subl, opencode` — hết `[ok]`, không còn `dsh` |

Hậu kiểm: `opencode --version` → `v2.2.5` (shim sống sau `reset` → hotfix D6 đã được chứng minh),
`~\Documents\deepseek-harness` → `False`, 28/28 Pester pass.

## Việc còn lại

- ~~P1: `tests/` và `.project/` chưa track~~ → đã commit `f36404b`.
- ~~P2: chưa chạy end-to-end~~ → đã chạy, xem bảng trên.
- ~~P2: `first_video` còn nhắc DSH~~ → đã xoá `.dsh/` (10 file, có twin hash-identical),
  sửa `PLUGINS_RESEARCH.md:78`, `AGENTS.md:27`, `capcut-beat-edit/SKILL.md:117-119`.
- **P3**: `'versions'` vừa khai trong `$Buckets` vừa được `Get-RequiredBuckets` suy ra từ `$DefaultApps` (hai nguồn sự thật).
- **P3**: `.opencode/` trong `windots` vẫn untracked (project agents, ngoài scope).
- **P3**: `first_video/docs/CAPCUT_RESOURCES.md:83` còn nhắc `.dsh\skills\` — là ghi chép lịch sử, cố ý giữ.
- **P3**: `analysis\capcut_resources.json` còn đường dẫn `.dsh` trong snapshot dữ liệu cũ.
