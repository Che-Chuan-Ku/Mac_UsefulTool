# 隱私說明

## 記錄了什麼
Claude Code hook 每次觸發時，只把下列欄位附加到本機檔案 `~/Library/Application Support/AITaskMonitor/events.jsonl`：
- 事件名稱（例如 `Stop`、`UserPromptSubmit`）
- session id
- 工作目錄（cwd）
- 時間戳
- 通知類型（`Notification` 事件才有）與子代理 id（若有）

檔案超過約 1MB 時會自動裁切舊紀錄。

## 沒有記錄什麼
- 不記錄你的提示詞、Claude 的回覆或任何對話內容（hook 只讀取上述白名單欄位，其餘丟棄）。
- 監看桌面 app 時只在記憶體中讀取按鈕與側邊欄對話連結的標題／描述來判斷狀態，不會寫入檔案或日誌；Claude 與 Grok 的對話名稱也只存在記憶體。對話內文與輸入框內容不會被讀取。
- 不讀取輸入框內容、不點擊、不打字。

## 資料存在哪
- `~/Library/Application Support/AITaskMonitor/`（事件紀錄，以及你自己選擇建立的 `signals.json`）
- 修改 Claude Code 設定時，在 `~/.claude/` 內產生 `settings.json.bak-aitm-<時間>` 備份。
- `notifier.log`（同一資料夾）：通知診斷紀錄，只記權限狀態與錯誤代碼，不含任務名稱或任何對話內容；超過約 200KB 會自動截掉舊的。
- 刪除上述檔案即清除所有資料。

## 網路
這個程式完全不連網：原始碼中沒有任何網路呼叫（沒有 URLSession、socket 等）。通知與登入時啟動都使用 macOS 的本機機制。
