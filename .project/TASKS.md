# TASKS — bỏ DSH, thay bằng opencode

Đóng sprint. Verify cuối: `pwsh -File .\tests\Run-Tests.ps1` → **28 passed / 0 failed**.

| ID | Task | Deps | Owner | Owned files | Done when | Verify | Status |
|---|---|---|---|---|---|---|---|
| T0 | Recon: coupling DSH + trạng thái opencode | — | explore ×2 | — | Biết file/dòng + tên scoop app | — | ✅ done |
| T1 | Bỏ khối DSH, thêm opencode | T0 | general | `install.ps1` | 0 đường cài DSH; `versions` bucket + 2 app opencode; summary `opencode` | Syntax test | ✅ done |
| T2 | Sửa tài liệu theo opencode | T0 | general | `README.md`, `CHANGELOG.md` | Không còn mô tả DSH | grep | ✅ done |
| T3 | Regression test chặn DSH | T0 | general | `tests/Install.Tests.ps1` | 5 test mới | Pester | ✅ done |
| T4 | Xoá staging `~\Documents\deepseek-harness` | T1-T3 | leader | — | Folder không còn | `Test-Path` → False | ✅ done |
| T6 | Xoá 2 helper chết (DSH-only) | T1 | general | `install.ps1` | Repo không còn `Add-UserPath`/`Get-WindowsArch` | Pester | ✅ done |
| T7 | Migration v1→v2 + dọn shim legacy | T1,T6 | general | `install.ps1` | `Remove-LegacyAgentInstall` gỡ v1 + shim, idempotent | Syntax + Pester | ✅ done |
| T8 | Vá lỗ hổng của test | T3 | general | `tests/Install.Tests.ps1` | Regex bắt camelCase; phủ SHA-512/shim/summary | Pester 18→ | ✅ done |
| T9 | Sửa doc sai + `.gitignore` | T2,T7 | general | `README.md`, `CHANGELOG.md`, `.gitignore` | Không ghim version; đủ 4 suite; `testResults.xml` ignored | grep + `git check-ignore` | ✅ done |
| T10 | Hotfix: shim `opencode.exe` bị v1 mang đi | T7 | leader | `install.ps1` | `scoop reset opencode2` sau khi gỡ v1 | Pester 28 | ✅ done |
| T11 | Verify tổng | all | leader | — | 21/21 AC script + 28/28 test | xem STATUS.md | ✅ done |

## Waves đã chạy

- **Wave 1**: T1 ‖ T2 ‖ T3 (file rời nhau)
- **Wave 2**: T6 ‖ T4
- **Wave 3**: T7 ‖ T8 ‖ T9 (T8 chạy song song với T7 theo hợp đồng do leader định nghĩa:
  cleanup được phép chứa literal `dsh.cmd`, install path thì không)
- **Wave 4**: T10 (leader, hotfix 1 file) → T11

## Việc còn lại (cần người dùng)

1. **`tests/` và `.project/` vẫn untracked** (`?? tests/`, `?? .project/`) — P1 của reviewer.
   Không tự commit. Cần bạn duyệt để `git add tests/` + commit.
2. `install.ps1` chưa từng được chạy thật trên máy sạch (không có `-DryRun`).
