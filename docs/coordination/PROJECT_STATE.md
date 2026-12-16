# 專案狀態

更新：2026-12-16。只寫「現在是什麼狀態、下一步是什麼」；歷史看 git log、PR 與
[`archive/`](archive/)。外部狀態是最近一次紀錄，不是即時盤點，動手前要重新唯讀確認。

## 正式環境（最近紀錄）

- Web Portal `web-portal-00055-4nk` 100%（2026-12-16 部署 main `4bf47bc`，回復版本 `00054-rtp`）；identity maintenance 開啟。
  新版必須設定 `WEB_PORTAL_ADMIN_AUTHORITY_MODE: "legacy_allowlist"`（與 DB `portal_authority_state` 一致），
  缺少時所有人都無法登入；部署工具不檢查這個 key，部署前要確認 env 檔有這一行。Owner 已登入驗收。
- 2026-12-14 部署 main `2da5fb0`（賽程同步、新爬蟲與定稿文字）：
  - `update-game-schedule-00029-dow`（加掛 `CHANNEL_ACCESS_TOKEN`）、`game-crawl-00012-lej`（讀聯盟 JSON）；
  - `notify-cronjob-service-00018-xwk`、`game-broadcast-service-00035-vc9`（private）；
  - `line-webhook-handler-00014-zas`（公開、驗 signature）。
  - 回復版本依序為 `00028-bij`、`00011-qar`、`00017-qms`、`00034-6rf`、`00013-yab`。
- Phase C（`PORTAL_DATA_PHASE_C_ENABLED`）在 Web Portal、notify cron、LINE webhook 都是開啟；三者必須一致。
- Scheduler `BroadcastGameCancellation` 改為每天 16:30（含週六）；2026-12-16 新增 `BroadcastRainAdvisory`
  （每天 07:00 → game broadcast `POST /rain-advisory/trigger`）。
- 正式 DB 在 Alembic revision `0014_mobile_push_fcm`（2026-12-16 由 Owner 以
  [`portal-data-0009-to-0014.sql`](../operations/sql/portal-data-0009-to-0014.sql) 套用，前後檢查皆符合、既有資料筆數不變）。
  `portal_authority_state` 為 `legacy_allowlist`：管理權仍由 `WEB_PORTAL_ADMIN_MEMBER_IDS` allowlist 決定。
- 197 位 Member／Person、56 組已配對 LINE 身分（Phase C 時的資料）。

## Staging（Owner 自建隔離沙盒）

- 專案 `ntubtob-mobile-staging`，服務 `mobile-api-staging` revision `mobile-api-staging-push-1422e413` 100%；
  DB 在 `0014_mobile_push_fcm`（2026-12-12 唯讀查證）。
- 推播：Cloud Run job `mobile-push-drain-staging` 由 Scheduler 每分鐘送出 FCM。2026-12-12 已在 Owner iPhone 收到
  staging 測試推播（App 註冊 → drain → FCM → APNs）。
- Officer 發布在 staging 無法使用：fixture Person ID 是負數，發布只接受正數收件人。測試推播與測試帳號
  Officer 權限改用 `tools/mobile_staging_officer.py`（唯讀查詢、`--grant`／`--restore`、`--test-push`）。
- Apple 相關 runtime 設定尚未配置；共用 Google provider 仍是 External／Testing。

## 已在 main、尚未上線

- `0010`～`0014` 的 schema 已在正式 DB，但用到它們的 Portal 新版與 mobile API 尚未部署到正式環境。
- 推播（FCM／APNs）：裝置註冊、token 加密保存、drain job；正式環境的 token 金鑰 Secret、drain job 與 Scheduler、
  Firebase／APNs 設定都尚未建立。
- 帳號刪除（DEC-116）：App 內申請、Portal「帳號刪除申請」頁由管理員執行、App 告知 30 天內完成。
- Apple 首次登入與 Portal 人工核可（DEC-112），預設關閉。
- Event 通知與 guest-player 生命週期、持久管理員權限（尚未 cutover）。
- Web Portal 比賽頁的「手動取消／恢復比賽」（未來場次、幹部限定），不需 migration；只寫既有的
  `cancellation_time`，取消者記在 Discord 管理訊息。
- App 自動通知：notify cron `POST /run-attendance-nudges`（開賽前 3 天內提醒未回覆者、前 5、3、1 天能到少於
  10 人時各警示幹部一次）、game broadcast `POST /rain-advisory/trigger`（比賽日早上降雨機率 ≥50% 發 App＋LINE）。
  程式已隨 2026-12-14 部署上線、文字已定稿。雨天提醒的 Scheduler 已建；未回覆提醒只發 App 通知，正式 App
  上線前沒人看得到，所以 Scheduler 等 App 上線再建。

## App

- Flutter App：LINE／Google／Apple 登入、賽程與出席、Event／Activity、通知、帳號狀態、支援頁；離線唯讀。
- iOS：`tw.org.ntubtob.portal` build 1.0.0(7) 已透過 TestFlight 給 Owner 本人內測（staging）；含推播，
  使用者允許通知前不初始化 Firebase；宣告只用豁免加密（`ITSAppUsesNonExemptEncryption` = NO）。
  已知問題：推播 build 的「開啟系統設定」按鈕沒有作用。
  Apple／LINE 真機登入、其他裝置與公開發布尚未驗收。
- Android：Closed Testing 方向已定（DEC-103／104），連 staging。
- 匿名 crash reporting 預設關閉、只存本機；尚無上傳端。

## 下一步／待決定

1. 帳號刪除上線：部署 Portal 與 mobile_api、Portal 設定 Apple 撤銷所需的三個
   runtime 值（Secret），各自需要 Owner 核准；先在 staging 用 DEC-115 測試身分驗收。
2. 隱私說明草稿 [`MOBILE_PRIVACY_DRAFT`](../releases/MOBILE_PRIVACY_DRAFT.md) 同步「30 天內完成」與保留範圍；
   正式隱私政策、保存期限與商店隱私問卷尚未決定。
3. 推播上線：建立 token 金鑰 Secret、drain job 與 Scheduler、正式 Firebase／APNs，
   各自需要 Owner 核准；Officer 發布 → 預覽 → 確認這段只能在正式環境首次驗收。
4. 正式 App 上線時，為未回覆提醒建 20:00 的 Scheduler（notify cron `POST /run-attendance-nudges`，Owner 核准）。
5. 持久管理員權限 cutover、Event 功能上線，依需要另排。
6. iOS 上傳前改用 Xcode 27（Apple 2027-04 起要求）。
7. 比賽來源欄位與手動新增比賽（待做，需 migration，編號排在 App 推播權限回報的 `0015` 之後）：
   - `games` 加上來源（聯盟／聯盟臨時賽／友誼賽等手動）、聯盟比賽 `id`、取消者與原因。聯盟資料有固定 `id`，
     有了這欄就能精確配對，同日規則只當 fallback。
   - 同步不因官網沒有而取消手動比賽；只跳過手動取消的場次。
   - 手動建立的「聯盟臨時賽」之後出現在官網時併入原紀錄（保留出席回覆、補上聯盟 `id`）：同一天同隊伍只有一個候選就併入，
     時段不同視為改時間並發異動通知；同隊伍同一天有多個候選時依時間順序配對，數量不符就不自動處理、通知幹部。
     友誼賽等非聯盟比賽永不自動併入。
8. 帳號開通通知（E4，Owner 2026-12-13 核定；待 #306 那串合併後做，需 migration）：不經 LINE。
   - 進入等待核可就請使用者允許通知，推播 token 存在新的小表，綁待核可的登入身分（不建 Person、不給工作階段，
     只能收「帳號開通」這一則）。核可時寫入開通通知、由推播 drain 送出後刪除；不核可、封鎖或逾期也刪除。
   - 不論是否允許通知，App 回到前景時自動檢查核可狀態，核可後直接進入，不必再登入一次。
9. 刪除完成通知（E6）：申請刪除時說明「30 天內完成、完成後自動登出」，並要求填 email，完成後寄信、寄出即刪。
   待 Owner 選寄信服務（Gmail API 或 SendGrid 等，需新 Secret）；需 migration 與隱私說明更新。
10. 暫停出席通知（Owner 2026-12-14 核定；待 #306 那串合併後做，需 migration）：給出國、長期不能打的人。
   - 「待追蹤」＝近 12 場（已邀請、未取消）有回過一次、這場還沒回覆的人；未回覆提醒、人數警示、出席報表共用。
   - 幹部（人員頁）和本人（App 設定）都能開關；暫停的人不收未回覆提醒、不算待追蹤。
   - 他最後一次回覆已不在近 12 場內時自動解除，之後回來回覆就恢復正常追蹤。
   - App 出席報表的預設門檻目前仍是 60%，在那串的畫面裡一起改成 0%。
