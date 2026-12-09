# 開發者說明

## 結構
- `Sources/AITMCore/` 純邏輯（狀態機、事件解析、hooks 合併、AX 訊號），有單元測試。
- `Sources/AITaskMonitor/` 選單列 app（SwiftUI）。`Settings.swift` 管 hooks 狀態與登入時啟動。
- `Sources/aitm-hook/` Claude Code hook 呼叫的小 CLI。永遠 exit 0。
- 規劃與查證紀錄見 `PLAN.md`。

## 建置
- `make test` 單元測試
- `make app` 產出 `build/AITaskMonitor.app`（含 `aitm-hook`，以 `SIGN_ID` 簽章；找不到憑證時退回 ad-hoc 並警告）
- `make run` 建置並開啟
- `make install` 安裝到 `$(HOME)/Applications/AITaskMonitor.app`（先複製成暫名再原子交換，hook 路徑不會中斷；執行中的 app 要自己重開）
- `make uninstall` 只移除上述安裝的 app
- `make dist` 簽章並產出 `build/dist/AITaskMonitor-<VERSION>.zip`，印出 SHA-256
- `make clean`

## Makefile 變數
| 變數 | 預設 | 說明 |
|---|---|---|
| `VERSION` | `0.1.0` | 寫入 `CFBundleShortVersionString`，也決定 zip 檔名 |
| `BUILD_NUMBER` | `1` | 寫入 `CFBundleVersion` |
| `BUNDLE_ID` | `local.aitaskmonitor.app` | 唯一定義處；輔助使用與通知授權綁定它，更改後須重新授權 |
| `SIGN_ID` | `AITaskMonitor Local Signing` | 簽章身分（登入鑰匙圈的自簽憑證，讓輔助使用授權在重編譯後不失效）。換成 Developer ID 只需改這個值 |

日後做公證：Makefile 的 `dist` 上方註解標明了步驟（hardened runtime、`notarytool`、`stapler`），目前未實作。

## 環境變數（測試用）
- `AITM_HOME`：資料目錄（預設 `~/Library/Application Support/AITaskMonitor`）
- `AITM_CLAUDE_HOME`：取代 `~/.claude`，同時影響 sessions 讀取與 `settings.json` 的安裝／移除目標。測試一律指向暫存目錄。

## 安裝 hooks 的規則
`HooksConfig`（`Sources/AITMCore/HooksConfig.swift`）：以 command 最後一段路徑為 `aitm-hook` 辨識自己的項目；只增刪這些項目；非法 JSON 或型別不對就回錯誤、不寫入。`HooksInstaller` 寫入前備份成 `settings.json.bak-aitm-<yyyyMMdd-HHmmss>`，再以暫存檔 + rename 原子替換（符號連結會先解析到真實檔）。副作用：輸出的 JSON 會依鍵名排序並重新縮排。

## 資料
- 事件：`events.jsonl`（啟動時與每 10 分鐘在超過 ~1MB 時裁切）
- 每 3 秒唯讀 `~/.claude/sessions/*.json` 校正狀態

## 桌面 app 監看（Accessibility）
每 2 秒在背景佇列掃描 Claude 桌面 app（聊天分頁）與 Grok Bot 的 AX 樹，只在對方 app 執行時進行。只讀 AXButton（Claude 另加側邊欄 AXLink）的 title/description，不讀文字內容；唯一的寫入是對對方 app 設 `AXManualAccessibility = true`。
- 完成 = 進行中訊號連續 2 次掃描消失且畫面仍可辨識。畫面消失則維持「狀態不明」，10 分鐘後靜默移除。
- 通知：回合 >= 10 秒，且完成當下對方 app 不是最前景。
- 所有訊號字串與上限在 `Sources/AITMCore/AXSignals.swift`；使用者可用 `signals.json` 覆蓋（見 README）。

## 點擊跳轉
`Sources/AITMCore/Jump.swift`：來源 -> 動作、pid 祖先鏈走訪（行程查詢可注入，有深度上限與迴圈保護）、tty 格式驗證（僅 `/dev/ttys<數字>`）與 Terminal.app／iTerm2 的 AppleScript 產生。`Sources/AITaskMonitor/Jumper.swift` 以 sysctl 查行程、在背景佇列執行 `NSAppleScript`。對其他 app 只做 activate 與選取終端機分頁。iTerm2 腳本依官方文件撰寫，尚未在實機驗證。
