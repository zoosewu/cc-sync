# cc-sync

zoosewu 的 Claude Code plugins。

| Plugin | 內容 |
|---|---|
| `reversible-delete` | 刪除前先建復原點：檔案進回收區、git 備份 ref；hook 擋下沒有復原點的刪除，啟動時清掉超過保留期的回收區項目 |
| `ui-design` | UI 準則：從零設計整個畫面、先做共用元件再使用、保持單純 |

需要 PowerShell 7（`pwsh`）。

```
/plugin marketplace add zoosewu/cc-sync
/plugin install reversible-delete@cc-sync
/plugin install ui-design@cc-sync
```

測試：`pwsh plugins/reversible-delete/hooks/guard-delete.test.ps1`

0.1.x 的設定同步工具與 cc-statusline 已移除，需要時從 git 歷史取回（commit `5ad8287`）。
