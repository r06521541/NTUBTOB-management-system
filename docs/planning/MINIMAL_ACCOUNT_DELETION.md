# 最小可上架帳號刪除：設計草案

狀態：草案，待 Owner 確認。依據：DEC-116（最小可上架刪除）、DEC-115（staging 測試身分）。
取代：[ACCOUNT_DELETION_DESIGN.md](../coordination/archive/docs-2026-12/planning/ACCOUNT_DELETION_DESIGN.md) 中超出 Apple 最低要求的部分。

## 1. 目標

- 達到 Apple App Review 5.1.1(v) 最低要求：App 內可申請、刪除帳號與個人資料、撤銷 Sign in with Apple、告知處理時間。
- 捨棄未上線的 migration `0014`–`0024` 與其程式，讓 schema 與程式碼回到容易維護的大小。
- 不需要新的雲端資源（GCS bucket、額外 Secret）或新增費用。

## 2. 現況

| 項目 | 現況 |
| --- | --- |
| 正式 DB | `0009_event_management_writes` |
| staging DB | 最近紀錄 `0008` |
| `0013_account_deletion_requests` | TASK-199（`a8b10c3`）：App 內刪除**申請**，無執行 |
| `0014`–`0024` | 只來自 `main` 最後兩個 commit：`8d1f7d4`（PR270）、`7d0b066`（PR271） |
| 刪除執行程式 | `shared_module/portal_data/erasure_*`，46 檔／約 11.6k 行；**沒有任何 runtime 呼叫**，且硬性要求 GCS 還原保管 |
| 相關測試 | 約 108 檔／36k 行（Python + Dart） |
| Flutter 刪除流程 | `account_erasure_*.dart` 9 檔，接到 `main.dart` 的 App root |

因為沒有任何環境套用過 `0014`–`0024`，直接從程式碼刪除這些 migration 不需要 DB downgrade。

## 3. 捨棄 0014–0024：做法

不能直接 `git revert` 兩個 commit：它們同時包含必須保留的功能。改為從 `main` 選擇性移除。

**保留（非刪除功能）**
- Apple 首次登入與 Portal 人工核可（DEC-112）：`test_apple_onboarding`、`identity_review` 相關變更。
- Google 授權 bridge（Android `GoogleAuthorizationBridge.kt`、iOS `GoogleAuthorizationBridge.swift`、`google_authorization.dart`）。
- Owner 核准的新版 UI（`6eedf18`：`basic_app.dart`、`officer_prereview.dart`、`game_day_tools.dart` 等）。
- `apple_token_revocation.py`（最小方案要用來撤銷 Apple 授權）。
- CI workflow 與 tool 的非刪除修正。

**移除**
- `migrations/versions/0014`–`0024`（含 `0015_account_generations`，經查只被 erasure 使用）。
- `shared_module/erasure_*`、`shared_module/portal_data/erasure_*` 全部模組與其測試。
- `apps/mobile_api/erasure_runtime.py`、intake 路由與 `MOBILE_API_ERASURE_*` 設定。
- Flutter `account_erasure_*.dart` 與測試；`main.dart` 改回直接啟動 App（保留新版 UI）。

**需要外科手術（刪掉 erasure 的掛鉤）**
- `portal_data/identity_lifecycle.py`、`mobile_repository.py`、`repository.py`、`models.py`、`runtime.py`
- `apps/mobile_api/app.py`、`bootstrap.py`、`revision_readiness.py`
- `apps/web_portal/app.py`、`identity_maintenance.py`
- `tools/portal_data_migration_readiness.py`、`portal_data_phase_c_migration.py`：預期 head 維持 `0013`（第 4 節不需新 migration）

這些檔案以 `2b8e93e`（PR269，刪除功能加入前）為參照，逐一比對、只拿掉 erasure 相關部分。

## 4. 最小刪除流程

```
使用者在 App 按「刪除帳號」 ──► 既有 0013 申請（TASK-199）
                                  │  App 顯示「已受理，30 天內完成」
                                  ▼
管理員在 Portal「待處理刪除申請」 ──► 確認後按「執行刪除」
                                  │
                                  ▼
先撤銷 Apple token ──► 單一 DB transaction：刪除帳號資料、寫稽核、移除申請
```

**一次執行會處理的資料**（實作：`shared_module/portal_data/account_deletion_execution.py`）
- 登入身分 `auth_identities`：保留列但改為 `disabled`、解除 Person、`provider_subject` 換成隨機 `deleted:` 值
  （既有 append-only `access_audit` 以 FK 指向身分，不能刪列；換掉 subject 後已無法識別本人，同一 LINE／Apple
  帳號日後可重新申請）。
- 刪除：`mobile_sessions`（連帶 refresh tokens、attempts、idempotency records）、`mobile_auth_exchanges`、
  `mobile_device_registrations`、`mobile_notification_recipients`（App 收件匣與已讀狀態）、
  `apple_provider_credentials`、`apple_provider_code_exchanges`、`apple_provider_notifications`、
  身分核可對話（`identity_review_threads`／`messages`）。
- `line_users`：保留列讓舊出席紀錄仍歸屬隊員，但 LINE user id 換成隨機值、暱稱改為「已刪除帳號」。
- 保留：Person、隊員名冊、出席紀錄（方案 A）；`mobile_notification_deliveries` 不含個人欄位。
- 稽核：每個身分寫一筆 `identity_disabled`（`after_state.account_deleted = true`），然後刪除申請列。

**不需要新 migration**：完成紀錄由上述稽核承擔，申請列刪除後 App 查詢會回到「無申請」，且舊登入已失效。
Alembic head 維持 `0013`，正式環境上線時只需依序套用 `0010`–`0013`。

**Apple 撤銷**：在 DB 交易**之前**撤銷；任何一個 token 撤銷未確認成功，就不做任何本地變更並顯示錯誤，
管理員可以直接重試（Apple 對已失效 token 也回 200）。交易內再次比對 Apple 憑證，若中途有新登入則中止。
Portal 需要與 mobile_api 相同的 `MOBILE_API_APPLE_AUDIENCE`、`MOBILE_API_APPLE_CLIENT_SECRET`、
`MOBILE_API_APPLE_PROVIDER_CREDENTIAL_KEY` runtime 設定；未設定時，有 Apple 身分的申請會被拒絕執行。

**防誤刪**：只有已存在的申請才能執行；執行需勾選確認；沿用 Portal 既有管理員檢查；不能由本人執行自己的申請（因此不會刪掉唯一執行者）；全程寫入既有的 `access_audit`。

## 5. Owner 決定（2026-12-09）

1. **隊員紀錄採方案 A**：只刪「帳號」，管理員建立的隊員 Person 與出席紀錄保留，隊籍由球隊決定。
   由帳號帶進來、可識別本人的資料（例如 LINE／Apple 顯示名稱、頭像、App 內自填的聯絡資料）一併清除。
   App 刪除說明須寫清楚「球隊名冊與出席紀錄由球隊保留」。
2. **DEC-114 的共用內容逐項人工處理，第一版暫停**。

## 6. 實作拆分與驗證

1. **commit 1**：移除 `0014`–`0024` 與 erasure 程式（純刪除和掛鉤清理），先讓既有測試全綠。
2. **commit 2**：Portal 執行頁、執行邏輯與 Apple 撤銷（不需新 migration）。
3. **commit 3**：Flutter 刪除頁文案（30 天）、隱私草稿同步。

驗證：shared lib 重建安裝；Portal、mobile_api、shared 測試；PostgreSQL 15/16 migration 測試；Flutter test/analyze；hosted CI。全部使用假資料和假 provider。

不包含：部署、正式 migration、Secret 變更、真實帳號刪除。這些在 staging 驗收時另外核准。

## 7. 風險

- 外科手術範圍大（identity_lifecycle 約 40 處、mobile_api `app.py` 約 60 處 erasure 參照），漏改會造成執行期錯誤 → 以既有測試加上 import 檢查把關。
- 移除後 Codex 舊的 TASK-203 文件會跟程式碼不一致 → 在 PROJECT_STATE／HANDOFF 標註 TASK-203 已由本設計取代。
