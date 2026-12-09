# AI Task Monitor — 規劃

macOS 選單列工具：監看 Claude Code CLI、Claude.app、Grok Bot.app 的 AI 任務狀態（進行中／完成／等你介入），完成時跳系統通知。個人自用、不上架。

## 查證結論（2026-12-09 實測）

| 來源 | 訊號 | 機制 |
|---|---|---|
| Claude Code CLI、Claude.app 的 Code 分頁 | 開始／完成／等權限／出錯 | 官方 hooks：`UserPromptSubmit`、`Stop`、`PermissionRequest`、`StopFailure`、`Notification`、`SessionStart`、`SessionEnd` |
| 同上（校正） | `busy`／`idle`、pid | `~/.claude/sessions/<pid>.json`（內部實作，需容錯）；官方對應指令 `claude agents --json` |
| Claude.app 聊天分頁 | 生成中有 `Stop response` 按鈕，完成換回 `Send message` | Accessibility，需對 app 設 `AXManualAccessibility` |
| Grok Bot.app | 對話按鈕描述帶「工作中」字尾，完成後消失 | Accessibility；只有一個樣本，視窗縮小時是否可讀未測 |

- 進度％：三個來源都沒有真的百分比。以「狀態＋已執行時間」顯示；Claude 聊天的 `… running` 步驟按鈕可當「目前步驟」提示。
- Esc 中斷不觸發 `Stop`，靠 sessions 檔校正。
- 通知：ad-hoc 簽章的 .app 可取得 `UNUserNotificationCenter` 授權並送出（以 `spike/notify/` 實測）。
- Accessibility 授權在 ad-hoc 簽章重編譯後會失效；P2 前要換固定自簽憑證。
- Accessibility 只讀得到目前顯示的對話，背景分頁的聊天讀不到。

## 架構

- 原生 Swift（SwiftPM），不開 sandbox，Makefile 包裝建置。
- `aitm-hook`：Claude Code hook 呼叫的小 CLI，把事件附加到 `~/Library/Application Support/AITaskMonitor/events.jsonl`。只記事件名、session、cwd、時間，不記對話內容。任何錯誤都 exit 0，不擋 Claude Code。
- `AITaskMonitor.app`：選單列 app。監看 events.jsonl，定時讀 sessions 檔校正，維護每個 session 的狀態機，發通知。
- `AITMCore`：狀態機與事件解析，純邏輯，有單元測試。

## 分期

- P0 可行性實測 — 完成
- P1 CLI 版：hook、選單列清單、通知 — 完成。未實測：「等權限」通知；sessions 檔 `waiting` 值語意未確認
- P2 桌面 app：Accessibility 輪詢 Claude 聊天（每個對話一列，依側邊欄 `Running` 標記）與 Grok Bot；固定自簽憑證 — 完成。未實測：Code 分頁與側邊欄是否重複列出
- P3 點擊跳轉到對應視窗、通知權限狀態與測試通知 — 完成
- P4 產品化（zip 免費分享）：app 內安裝／移除 hooks、登入時啟動（SMAppService）、signals.json、`make dist` — 程式完成。未實測：登入時啟動開關、他機 Gatekeeper 放行流程
- 待辦：多步驟任務的「目前步驟」提示（Claude 聊天 `Currently streaming` 區域）
