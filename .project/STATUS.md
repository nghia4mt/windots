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

## Việc còn lại

- **P1 (blocker ship)**: `tests/` và `.project/` chưa track trong git. Cần duyệt commit.
- **P2**: `install.ps1` không có `-DryRun` → chưa chạy thử end-to-end trên máy sạch.
- **P2**: `first_video/docs/PLUGINS_RESEARCH.md:78` và `first_video/.dsh/skills/` vẫn nhắc DSH (ngoài scope).
- **P3**: `'versions'` vừa khai trong `$Buckets` vừa được `Get-RequiredBuckets` suy ra từ `$DefaultApps` (hai nguồn sự thật).
