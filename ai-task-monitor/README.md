# AI Task Monitor

macOS 選單列小工具，把你正在跑的 AI 任務集中顯示在一個面板：進行中、已完成、等你按權限、出錯，並附已執行時間；任務完成或需要你介入時跳系統通知。免費、不連網、不收集資料（見 `PRIVACY.md`）。

需要 macOS 14 以上。

## 支援的來源與限制
| 來源 | 怎麼監看 | 限制 |
|---|---|---|
| Claude Code（終端機 CLI） | 官方 hooks | 需在面板安裝 hooks |
| Claude 桌面 app 的 Code 分頁 | 官方 hooks | 同上 |
| Claude 桌面 app 的聊天分頁 | 輔助使用（Accessibility） | 側邊欄可見時，每個正在生成的對話各一列（背景對話也看得到）；側邊欄收合時退回單一「Claude 聊天」列，只看得到目前顯示的對話 |
| Grok Bot | 輔助使用（Accessibility） | Grok 視窗要開著（縮小或關閉時讀不到） |

沒有真正的進度百分比，只顯示狀態與已執行時間。

## 安裝
1. 解壓縮 `AITaskMonitor-<版本>.zip`，得到 `AITaskMonitor.app`。
2. 把它拖進「應用程式」資料夾（或 `~/Applications`）。放好之後請不要再搬動；搬動後面板會提示「路徑不符」，按「修復」即可。
3. 第一次開啟會被 macOS 擋下（這個 app 沒有經過 Apple 公證）。到「系統設定 → 隱私權與安全性」，捲到最下方，按「強制打開」（英文系統為「Open Anyway」），再確認一次。
4. 在系統詢問時允許通知。
5. 點選單列圖示打開面板。若頂部出現橘色提示，按「安裝」，即可把 hooks 加進 Claude Code 的設定（`~/.claude/settings.json`）。你原有的 hooks 與其他設定都不會被動到；每次修改前會先備份成 `settings.json.bak-aitm-<時間>`。已在執行的 Claude Code 工作階段需要重開才會載入新 hooks。
6. 想監看 Claude 聊天或 Grok Bot：展開面板的「設定」，按輔助使用的「開啟設定」，在系統設定中允許 AI Task Monitor。
7. 想開機自動啟動：在「設定」打開「登入時啟動」。

## 點擊跳轉與通知
- 點面板上的任務列（或點系統通知）會切到對應視窗：Grok Bot 與 Claude（聊天、桌面 app 的 Code）切到該 app；終端機 CLI 會切到執行它的終端機，Terminal.app 與 iTerm2 還會選取正確的分頁，其他終端機只切到該 app。
- 第一次切換分頁時 macOS 會詢問「自動化」授權；拒絕的話仍會切到終端機，只是不能選分頁。之後可到「系統設定 → 隱私權與安全性 → 自動化」開啟。
- 設定區塊會顯示通知權限；未開啟時面板頂部會提示，並可從「設定」按「發送測試通知」確認。

## 移除
1. 在面板「設定」按 hooks 的「移除」，並關閉「登入時啟動」。
2. 按面板的「結束」，把 `AITaskMonitor.app` 丟進垃圾桶。
3. 想清乾淨：刪除 `~/Library/Application Support/AITaskMonitor`，並在「系統設定 → 隱私權與安全性 → 輔助使用」移除它。

## 已知限制
- 桌面 app 的監看依賴對方 app 的非官方介面（按鈕文字等）。對方改版，或你的 app 介面語言不同，可能失效。可用下面的 `signals.json` 自行修正，不必等新版。
- Claude 聊天靠側邊欄對話連結的 ` Running` 字尾逐一追蹤；側邊欄收合或看不到任何連結時，退回只看目前顯示對話的單一列。對話標題本身若剛好以 `Running` 結尾，單次掃描無法分辨，可能被誤判為生成中。Grok Bot 需要視窗開著。
- 與 hooks 的去重是預防性防護：若側邊欄對話標題（去除前後空白）與某個 Claude 桌面 Code 分頁 hooks 條目名稱完全相同，就不建立聊天條目、也不為它發通知。側邊欄對 Code session 實際如何顯示尚待實測。
- 用 Esc 中斷 Claude Code 不會觸發 hook，狀態會在數秒內由 session 檔校正。
- 這個 app 用自簽憑證簽章、未公證，換了版本後輔助使用授權可能需要重新授權一次。

## 手動安裝 hooks（進階）
一般使用者用面板按鈕即可。想自己改設定檔的人可參考 `hooks/settings-snippet.json`，把 `/PATH/TO/` 換成 app 的實際位置，再合併進 `~/.claude/settings.json`。

## 自訂桌面 app 訊號：signals.json
檔案位置：`~/Library/Application Support/AITaskMonitor/signals.json`。不存在就用內建值；內容格式錯誤也會被忽略並用內建值。改完後重開 app 生效。

```json
{
  "mode": "append",
  "claudeWorkingLabels": ["停止回應"],
  "claudeIdleLabels": ["傳送訊息"],
  "grokWorkingSuffixes": [", 工作中"],
  "claudeLinkWorkingSuffixes": [" Running"]
}
```
- `claudeWorkingLabels`：Claude 聊天生成中出現的按鈕名稱（內建 `Stop response`）。
- `claudeIdleLabels`：證明聊天畫面在螢幕上的按鈕名稱（內建 `Send message`、`Use voice mode`）。
- `grokWorkingSuffixes`：Grok 對話按鈕描述在工作中時的字尾（內建 `, 工作中`）。所有候選字尾都會比對。
- `claudeLinkWorkingSuffixes`：Claude 側邊欄對話連結在生成中時標題／描述的字尾（內建 ` Running`，前面有一個空白）。所有候選字尾都會比對。
- `mode`：`append`（預設，加在內建值之後）或 `replace`（取代該欄位的內建值）。沒寫的欄位維持內建值；空清單不會停用任何訊號。

## 授權

本專案以 [Apache License 2.0](../LICENSE) 釋出。
