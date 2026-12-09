---
name: reversible-delete
description: 可復原的刪除。刪除、清理、覆寫檔案、git 狀態、資料庫資料或設定之前使用；指令被「已擋下沒有復原點的刪除」擋下時使用。
---

# 可復原的刪除

每個刪除先建**復原點**，完成後回報它。建不了復原點的先問使用者。

hook 會擋下 Bash／PowerShell 裡沒有復原點的刪除。建好復原點後，在原指令末尾加 `# backup: <復原點>`；其實不刪東西的指令（例如搜尋 `DROP TABLE`）加 `# backup: n/a <原因>`。

## 檔案

```
pwsh -NoProfile -File "${CLAUDE_SKILL_DIR}/trash.ps1" <路徑...> -Reason "<原因>"
pwsh -NoProfile -File "${CLAUDE_SKILL_DIR}/trash.ps1" -List
pwsh -NoProfile -File "${CLAUDE_SKILL_DIR}/trash.ps1" -Restore <id|last> [-To <路徑>]
```

- 移到同磁碟的 `.agent-trash`，只是改名，瞬間完成。
- 路徑要明確，不展開萬用字元；工作目錄外的路徑要加 `-Outside`。
- 用 shell 覆寫既有檔案前先 trash 舊檔；Edit／Write 工具由 checkpoint 涵蓋。
- 例外，直接刪：`node_modules`、`__pycache__` 等快取，以及旁邊有 `Cargo.toml` 的 `target`。
- 保留本半月與上一個半月，更早的在 Claude Code 啟動時永久刪除。

## Git

commit 的移動有 reflog。會丟資料的動作：

| 動作 | 復原點 |
|---|---|
| 丟棄未提交修改：`reset --hard`、`checkout --`、`restore`、`switch -f` | `git update-ref refs/agent-backup/<時間> $(git stash create)` |
| `clean` | `git clean -n -d` 列出，改用 trash |
| `branch -D`、`stash drop`、`worktree remove` | `git update-ref refs/agent-backup/<時間>-<名稱> <ref>`；worktree 先做上一列 |
| `push --force`、刪遠端分支 | fetch 後備份 `origin/<branch>`，用 `--force-with-lease` |

還原：`git for-each-ref refs/agent-backup`，再 `git stash apply <ref>` 或 `git branch <名稱> <ref>`。

## 其他

- 資料庫、系統設定：先匯出成檔案再 trash，回收區 id 就是復原點。
- 遠端服務沒有回收區：匯出能匯出的，然後問使用者。
