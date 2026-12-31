# 專案狀態

更新：2026-12-31。只寫「現在是什麼狀態、下一步是什麼」；歷史看 git log、PR 與
[`archive/`](archive/)。外部狀態是最近一次紀錄，不是即時盤點，動手前要重新唯讀確認。

## 正式環境（最近紀錄）

- 2026-12-31 部署 main `65376ec`（暫停出席提醒 #387、有推播才觸發 #388、手動新增比賽與未邀請比賽 #389），
  接著 Owner 套用 0018、0019；這一段是現行版本，下面各段是歷史：
  - 同日 `web-portal`、`mobile-api` 再部署三次、env 不變，現行為 main `b5abf3e` 的 `web-portal-00013-j9r`、
    `mobile-api-00013-vsp`（活動放入比賽 #393、Portal 取消未邀請的比賽 #395、取消活動時一併取消友誼賽 #397、刪除草稿
    活動 #399）。回復：切回 `web-portal-00012-ktm`、`mobile-api-00012-zdc`，不用動 DB。
  - `web-portal-00010-m2m`、`mobile-api-00011-bjn`、`notify-cronjob-service-00019-zl2`、
    `game-broadcast-service-00038-82v`、`update-game-schedule-00031-fuh`；`mobile-push-drain` image `sha256:0127330e…`。
  - 前一版依序為 `00009-6pk`、`00010-4n4`、`00018-xwk`、`00037-9j2`、`00030-col`、`sha256:3ec03803…`。其中 web-portal、
    mobile-api 與 drain 不認得 0018 以後，切回前要先把 DB 降回 0017。**有手動比賽後 `update-game-schedule` 不能切回
    `00030-col`**（會取消手動比賽）。
  - 五個服務都設了 `MOBILE_PUSH_DRAIN_JOB`；Owner 實測送出後約 20 秒寄出。Scheduler
    `mobile-push-drain-every-5-minutes` 已改為每小時，只當備援（名稱沒改）。立刻啟動若失敗，最多晚一小時送達。
    回復：排程改回 `*/5 * * * *`。
  - web-portal、notify cron、game-broadcast、update-game-schedule 的 `.env.yaml` 已補上 `MOBILE_PUSH_DRAIN_JOB`；
    mobile-api 的設定只在服務上。
  - 2026-12-31 16:00 同步、16:30 取消通知、17:30 邀請都正常執行，手動友誼賽沒有被同步取消。當天沒有需要發的通知，
    新版實際發出邀請與取消通知還沒驗證。
- 聯盟賽程快照備援（暫時方案，#355）：2026-12-23 起聯盟網站對 Cloud Run 回「One moment, please...」防機器人頁
  （Owner 已聯絡聯盟放行）。
  - 2026-12-23 部署 main `4f5baaf` → `game-crawl-00015-lew`（100%）。用 gcloud `--update-env-vars` 只加
    `LEAGUE_SNAPSHOT_BUCKET=ntubtob-league-snapshot-556891917512`，`envs/game_crawl/.env.yaml` 沒有這行：
    再用 `make deploy-game-crawl` 會關掉備援，Owner 有空時補上。回復：traffic 切回 `game-crawl-00012-lej`。
  - Bucket `ntubtob-league-snapshot-556891917512`（asia-east1、uniform、禁止公開）；`game-crawl` 服務帳號
    （預設 compute SA）只在這個 bucket 有 `roles/storage.objectViewer`。第一次快照 2026-12-23 11:26（台北）上傳。
  - 直接讀失敗時改讀快照；超過 30 小時視為沒有、照舊回 500。log 寫 `league_source=…`。Owner 電腦每天 09:30、
    15:30 跑 `tools/league_schedule_snapshot.py`（一般請求、遇等待頁就失敗）；排程指令見
    [`functions/game_crawl/README.md`](../../functions/game_crawl/README.md)。
  - 2026-12-24 Owner 電腦已建 Windows 排程「NTUBTOB league schedule snapshot」（從固定在 main 的獨立 worktree
    執行，log 在 `%LOCALAPPDATA%\league-schedule-snapshot.log`；電腦要開機並登入）。同日 16:00 直接讀聯盟成功過一次。
  - 移除（聯盟放行後）：拿掉 env 重新部署、刪排程，經 Owner 核准刪 bucket 與 IAM，再刪工具與備援程式。
- Web Portal 2026-12-18 搬到 `asia-southeast1`（與 Supabase DB 同區，#333）：
  - 2026-12-21 部署 main `7009aac` → `web-portal-00002-fnt`（加上公開 `/privacy`、`/support`
    〔#342〕與活動通知推播〔#351〕；回復：traffic 切回 `web-portal-00001-fcr`，main `366be5d`）。
  - 2026-12-24 部署 main `0568936` → `web-portal-00003-dr7`（待審核身分可核可審核碼申請 #359；
    回復：traffic 切回 `web-portal-00002-fnt`）。
  - 2026-12-24 部署 main `db1274c` → `web-portal-00004-nhg`（活動通知文字 #361、待審核留言通知管理員 #362、
    身分操作失敗記錄錯誤類型 #365；回復：traffic 切回 `web-portal-00003-dr7`）。
  - 2026-12-24 部署 main `2a53863` → `web-portal-00005-v47`（接受 0016、帳號開通通知 E4 #367；
    回復：traffic 切回 `web-portal-00004-nhg`）。
  - 2026-12-30 加上 Apple 設定（audience 與兩個 Apple Secret，刪除帳號時撤銷授權用）→ `web-portal-00006-vxs`
    （程式不變），同日部署 main `1afbccc` → `web-portal-00007-8sh`（待審核頁顯示對話與「回覆申請者」#377；
    回復：traffic 切回 `web-portal-00006-vxs`）。部署工具從 #377 起會保留並檢查 Apple 設定。
  - 2026-12-31 部署 main `e190525` → `web-portal-00008-96b`（接受 0017 #384、核可非會員時暱稱必填 #378；env 不變）。
    更早的 `web-portal-00007-8sh` 不認得 0017，切回前要先把 DB 降回 0016。
  - 2026-12-31 部署 main `eb5652c` → `web-portal-00009-6pk`（待審核改成對話樣式 #379、首頁日期改用台灣時間與版面
    修正 #385；env 不變）。Owner 已確認登入後頁面正常。
  - 網址 `https://web-portal-556891917512.asia-southeast1.run.app`；
    env、Secret 版本、規格與服務帳號都和台灣原服務相同，identity maintenance 開啟。LINE Login callback 已加新網址
    （舊的保留）。Owner 登入驗收：登入回呼 2.7 → 0.7 秒、儀表板 1.4 → 0.1–0.3 秒。
  - `asia-east1` 的 `web-portal` 改為永久轉址站：`web-portal-00058-s56`（同 image，加
    `WEB_PORTAL_CANONICAL_ORIGIN`）把每個路徑以 308 轉到新加坡、保留 query；traffic 固定在這個 revision。
    回復：traffic 切回 `web-portal-00057-h6d`（main `c928470`，未轉址）。
  - 部署工具 `tools/deploy_web_portal.py` 只部署新加坡；轉址站不經工具，要改時用 gcloud 帶 `--region asia-east1`。
  - 待 Owner：LINE 圖文選單連結改成新網址（舊連結轉址後仍可用）。
  新版必須設定 `WEB_PORTAL_ADMIN_AUTHORITY_MODE: "legacy_allowlist"`（與 DB `portal_authority_state` 一致），
  缺少時所有人都無法登入；部署工具不檢查這個 key，部署前要確認 env 檔有這一行。
- 2026-12-14 部署 main `2da5fb0`（賽程同步、新爬蟲與定稿文字）：
  - `update-game-schedule-00029-dow`（加掛 `CHANNEL_ACCESS_TOKEN`；2026-12-24 換成 main `db1274c` 的 `00030-col`，
    App 賽程異動通知 #360，env／Secret 不變，回復切回 `00029-dow`）、`game-crawl-00012-lej`（讀聯盟 JSON）；
  - `notify-cronjob-service-00018-xwk`、`game-broadcast-service-00035-vc9`（private；2026-12-24 換成 main `0568936`
    的 `00036-ggl`，LINE 邀請卡主場改寫「先守（三壘側）」#357，只換 image，回復切回 `00035-vc9`；同日再換成
    main `db1274c` 的 `00037-9j2`，加上 App 比賽通知 #360，回復切回 `00036-ggl`）；
  - `line-webhook-handler-00014-zas`（公開、驗 signature；2026-12-19 起已不接 LINE，見下一點）。
  - 回復版本依序為 `00028-bij`、`00011-qar`、`00017-qms`、`00034-6rf`、`00013-yab`。
- LINE webhook 2026-12-19 搬到 `asia-southeast1`（#336）：`line-webhook-handler-00001-sar`（main `175b3e0`），
  網址 `https://asia-southeast1-ntubtob-schedule-405614.cloudfunctions.net/line-webhook-handler`；env、Secret 版本、
  規格與服務帳號同台灣。Owner 已把 LINE Messaging API 的 Webhook URL 換成新網址並 Verify，私訊「網址」正常回覆
  （修好 #315 造成的錯誤）。回應時間約 0.4 秒（台灣 p50 3.5 秒）。回復：Webhook URL 改回 `asia-east1` 網址；
  台灣 function 觀察幾天後經 Owner 核准刪除。
- Phase C（`PORTAL_DATA_PHASE_C_ENABLED`）在 Web Portal、notify cron、LINE webhook 都是開啟；三者必須一致。
- Scheduler `BroadcastGameCancellation` 改為每天 16:30（含週六）；2026-12-16 新增 `BroadcastRainAdvisory`
  （每天 07:00 → game broadcast `POST /rain-advisory/trigger`）。
- 正式 DB 在 Alembic revision `0019_manual_games`（2026-12-31 由 Owner 套用
  [`0018`](../operations/sql/portal-data-0017-to-0018.sql)、[`0019`](../operations/sql/portal-data-0018-to-0019.sql)，
  只新增空表 `attendance_pauses`、`manual_games`，Owner 回報後檢查正常；0017 同日以
  [`portal-data-0016-to-0017.sql`](../operations/sql/portal-data-0016-to-0017.sql) 新增空表
  `mobile_notification_preferences`〔RLS 開、無 policy〕；0016 是 2026-12-28 以
  [`portal-data-0015-to-0016.sql`](../operations/sql/portal-data-0015-to-0016.sql) 新增
  `mobile_activation_push_tokens`；0015 是 2026-12-17、0014 是 2026-12-16 以
  [`portal-data-0009-to-0014.sql`](../operations/sql/portal-data-0009-to-0014.sql)。每次前後檢查皆符合、既有資料筆數不變）。
  `portal_authority_state` 為 `legacy_allowlist`：管理權仍由 `WEB_PORTAL_ADMIN_MEMBER_IDS` allowlist 決定。
  Owner 本人的 `people.portal_access_level` 已改為 `admin`（App 幹部功能需要 officer 或 admin）。
- 197 位 Member／Person、56 組已配對 LINE 身分（Phase C 時的資料）。
- Mobile API（DEC-117）：
  - Cloud Run `mobile-api`（公開、`allUsers` invoker），revision `mobile-api-00004-hk5`，image main `3f1947a`
    （回復 `00003-jhz`）；比 00003 多了和 Portal 相同的 `WEB_PORTAL_ADMIN_AUTHORITY_MODE`、`WEB_PORTAL_ADMIN_MEMBER_IDS`，
    App 的活動／來賓與成員管理才認得管理員。
    網址 `https://mobile-api-556891917512.asia-east1.run.app`；服務帳號 `mobile-api-runtime`。
  - 2026-12-18 在 `asia-southeast1`（與 Supabase DB 同區）建立同設定的 `mobile-api`，revision `mobile-api-00001-b2w`，
    網址 `https://mobile-api-556891917512.asia-southeast1.run.app`：同 image、同 env（含管理員 allowlist）、
    同 Secret 版本、同服務帳號，公開。
    一次 DB 查詢的伺服器端時間從 0.24 秒降到 0.015 秒。build 9 起改接新加坡。Owner 驗收 build 9 後核准，
    2026-12-19 已刪除 asia-east1 的 mobile-api；build 8 從此連不上。
  - 2026-12-23 部署 main `7009aac` → `mobile-api-00002-zzr`（App 新增活動 #347、審核碼登入 #349、活動推播 #351；
    只換 image 並加 `MOBILE_API_REVIEW_LOGIN_CODE`）。回復：traffic 切回 `mobile-api-00001-b2w`（main `3f1947a`）。
    審核碼存在 Secret `mobile-api-review-login-code` v1（只有 `mobile-api-runtime` 可讀）；送審結束後停用版本或移除掛載。
  - 2026-12-24 部署 main `0568936` → `mobile-api-00003-4dj`（成員資格管理列出審核碼申請 #359；只換 image）。
    回復：traffic 切回 `mobile-api-00002-zzr`。
  - 2026-12-24 部署 main `db1274c` → `mobile-api-00004-xk7`（#361、#362、管理員在 App 讀回待審核對話 #366；
    只換 image；回復：traffic 切回 `mobile-api-00003-4dj`）。App 端要 build 11 才有對話畫面。
  - 2026-12-24 部署 main `2a53863` → `mobile-api-00005-fmp`（接受 0016、E4 #367；只換 image；
    回復：traffic 切回 `mobile-api-00004-xk7`）。`mobile-push-drain` job 同時換成同一 image
    `sha256:524745eb…`（回復：換回 `sha256:5a75994d…`）；0016 套用後執行正常。
  - 2026-12-28 部署 main `3f30398` → `mobile-api-00006-dz6`（待審核者讀回對話 #370、幹部回覆推播與等待頁文字
    #371／#372），並加上 `PORTAL_DATA_PHASE_C_ENABLED`、`WEB_PORTAL_IDENTITY_MAINTENANCE_ENABLED`（App 內回覆與審核）；
    回復：traffic 切回 `mobile-api-00005-fmp`。`mobile-push-drain` 換成同一 image `sha256:7277e403…`
    （回復：換回 `sha256:524745eb…`）。
  - 2026-12-30 啟用 Apple 登入：
    - `mobile-api-00007-nbd` 加上 `MOBILE_API_APPLE_AUDIENCE`、`MOBILE_API_APPLE_NOTIFICATION_AUDIENCE` 與兩個 Secret；
      `mobile-api-00008-7fw`（main `be385d8`）開放首次登入進入待核准（#376）。
    - `mobile-api-00009-4s2`（main `1afbccc`，刪除完成查詢 #375、Apple 申請者名稱帶編號 #377；
      `mobile-push-drain` 沒有換）。
    - Secret `mobile-api-apple-client-secret` v1 效期約 170 天，**2027-06 中以前要更新**並重新部署；
      `mobile-api-apple-provider-credential-key` v1 不可更換或刪除，否則無法撤銷既有的 Apple 授權。
  - 2026-12-31 部署 main `e190525` → `mobile-api-00010-4n4`（接受 0017、記錄「比賽邀請以 App 為主」#384；只換
    image）。`mobile-push-drain` 換成同一 image `sha256:3ec03803…`；0017 套用後兩者執行正常。前一版
    （`mobile-api-00009-4s2`、drain `sha256:7277e403…`）不認得 0017，切回前要先把 DB 降回 0016。
  - DB 沿用 Web Portal 的 `DSN_*` 與 `supabase-database-password`；金鑰 Secret `mobile-api-access-signing-key`、
    `mobile-api-refresh-replay-key`、`mobile-api-push-token-key`（各 v1）；服務帳號只能讀這四個 Secret、審核碼 Secret 與兩個 Apple Secret。
  - `MOBILE_API_AUDIENCE` 是 Web Portal 的 LINE Login channel（App 設定已由 Owner 補上）；
    `MOBILE_API_GOOGLE_AUDIENCES` 與 staging 同一個 client，Google 登入只有 OAuth 測試名單可用。
  - 推播：Firebase 在本專案（iOS／Android App 與 APNs 金鑰已由 Owner 設定）；Cloud Run job `mobile-push-drain`
    由各服務在有推播時啟動，Scheduler 每小時備援；2026-12-17 Owner iPhone 已收到正式推播
    （App 在前景時不顯示橫幅，#331 修正，隨下一個 build）。
  - 回復：刪除 service、job、Scheduler 與 `mobile-api-runtime` 的 FCM 權限；不影響其他服務。

## Staging（Owner 自建隔離沙盒）

- 專案 `ntubtob-mobile-staging`，服務 `mobile-api-staging` revision `mobile-api-staging-push-1422e413` 100%；
  DB 在 `0014_mobile_push_fcm`（2026-12-12 唯讀查證）。
- 推播：Cloud Run job `mobile-push-drain-staging` 由 Scheduler 每分鐘送出 FCM。2026-12-12 已在 Owner iPhone 收到
  staging 測試推播（App 註冊 → drain → FCM → APNs）。
- Officer 發布在 staging 無法使用：fixture Person ID 是負數，發布只接受正數收件人。測試推播與測試帳號
  Officer 權限改用 `tools/mobile_staging_officer.py`（唯讀查詢、`--grant`／`--restore`、`--test-push`）。
- Apple 相關 runtime 設定尚未配置；共用 Google provider 仍是 External／Testing。

## 已在 main、尚未上線

- 下一個 migration（`0020` 以後）上線前，同樣要先部署接受新 revision 的 web-portal、mobile-api 與 drain job，
  否則 Portal 的權限檢查會讓所有人無法登入。
- Event 通知與 guest-player 生命週期、持久管理員權限（尚未 cutover）。
- Web Portal 比賽頁的「手動取消／恢復比賽」（未來場次、幹部限定），不需 migration；只寫既有的
  `cancellation_time`，取消者記在 Discord 管理訊息。
- App 通知擴充（Owner 已核准文字，服務已於 2026-12-24 全部部署，待完整驗收）：比賽邀請、賽前提醒、取消、延賽、異動、改期同步發 App 通知
  與推播（#360）；活動通知改成具體文字（#361）；
  待審核者留言時通知管理員：App 通知＋推播＋Discord（#362）。
  照 [`APP_NOTIFICATION_ACCEPTANCE`](../releases/APP_NOTIFICATION_ACCEPTANCE.md) 驗收。
- App 自動通知：notify cron `POST /run-attendance-nudges`（開賽前 3 天內提醒未回覆者、前 5、3、1 天能到少於
  10 人時各警示幹部一次）、game broadcast `POST /rain-advisory/trigger`（比賽日早上降雨機率 ≥50% 發 App＋LINE）。
  程式已隨 2026-12-14 部署上線、文字已定稿。雨天提醒的 Scheduler 已建；未回覆提醒只發 App 通知，正式 App
  上線前沒人看得到，所以 Scheduler 等 App 上線再建。

## App

- Flutter App：LINE／Google／Apple 登入、賽程與出席、Event／Activity、通知、帳號狀態、支援頁；離線唯讀。
- DEC-117：隊友用 TestFlight／Android Closed Testing 安裝並接正式後端；先只開 LINE 登入。
- iOS：`tw.org.ntubtob.portal` build 1.0.0(7) 已透過 TestFlight 給 Owner 本人內測（staging）；含推播，
  使用者允許通知前不初始化 Firebase；宣告只用豁免加密（`ITSAppUsesNonExemptEncryption` = NO）。
  已知問題：推播 build 的「開啟系統設定」按鈕沒有作用。
  Apple／LINE 真機登入、其他裝置與公開發布尚未驗收。
- iOS 正式版：2026-12-17 以 main `1ea6494` 跑簽署 workflow 上傳 1.0.0(8)（run 50094750685），接正式 mobile-api；
  GitHub Environment `ios-native-signing` 已改為正式 API、Web Portal LINE channel 與正式 Firebase plist。
  App UI 改版的最後一個 PR #319 不在這個 build 裡。Owner 已用 build 8 驗收 LINE 登入、出席、幹部功能與推播。
- 1.0.0(9)：main `366be5d`（改接新加坡 mobile-api、前景通知橫幅），2026-12-18 簽署 workflow run 50211676588 已上傳，Owner 確認 TestFlight 處理完成。
  run 被標為失敗，原因是上傳後的檢查發現 logs 裡多了一個不在已知 Apple 清單上的檔案（`EXTERNAL_METADATA_CHANGED`）；上傳本身 exit 0，沒有重送。
  #330（回覆轉圈）、#331（前景推播）有在這個 build 裡；#334（預約通知）、#337（Android 滑動返回）要等下一個 build。
  #334（預約通知兩步確認）在之後的 main，要下一個 build 才帶到。
- 1.0.0(10)：main `e0024ca`，2026-12-23 簽署 workflow run 51222820843 上傳；Owner 驗收新增活動、送出通知與推播。
- 1.0.0(11)：main `2a53863`（管理員讀回待審核對話 #366、帳號開通通知 E4 #367），2026-12-28 簽署 workflow
  run 52238663270 上傳（workflow 成功、上傳 exit 0；TestFlight 處理狀態待 Owner 確認）。
- 1.0.0(12)：main `3f30398`（#371 幹部回覆推播、#372 等待頁文字），2026-12-28 簽署 workflow run 52254353772 上傳
  （上傳 exit 0）。第一次 run 52249258543 因 GitHub macOS runner 容量不足未啟動就取消，沒有簽署或上傳。
- 1.0.0(13)：main `ac8ea7d`（只支援 iPhone、隱藏 Google、刪除完成畫面 #375；審核表「先不決定」#380；待核准畫面
  自動更新 #381），2026-12-30 簽署 workflow run 52732781499 上傳（上傳 exit 0；
  run 因上傳後檢查到清單外的 log 檔被標為失敗，和 1.0.0(9) 同樣，沒有重送；TestFlight 處理狀態待 Owner 確認）。之前兩次 run（52644617669、52662461742）
  因 macOS runner 容量不足未啟動就取消，沒有簽署或上傳。
  2026-12-30／31 Owner 驗收：刪除帳號與待核准畫面自動更新，log 正常。
- 1.0.0(14)：main `eb5652c`（選 Apple 登入時詢問有沒有加入 LINE 官方帳號 #383；比賽邀請以 App 為主的詢問、開關與
  幹部統計 #384），2026-12-31 簽署 workflow run 52884101910 上傳（workflow 成功；TestFlight 處理狀態待 Owner 確認）。
  第一次 run 52881738988 因 GitHub macOS runner 容量不足未啟動就取消，沒有簽署或上傳。
- 1.0.0(15)：main `5247520`（新增比賽 #390、行事曆灰色比賽 #391、暫停出席提醒 #387），2026-12-31 簽署 workflow
  run 52891998646 上傳；Owner 已安裝並新增友誼賽成功。
- 1.0.0(16)：main `ddf3c5d`（活動放入比賽 #394），2026-12-31 run 52900906415 上傳；Owner 驗收後提出的修改都在 build 17。
- 1.0.0(17)：main `b5abf3e`（只能加入活動時間內的比賽 #396、行事曆自動更新 #398、一併取消友誼賽 #400、刪除草稿 #401），
  2026-12-31 run 52934945629 上傳（workflow 成功；待 Owner 驗收）。
- Android：Closed Testing 的 Gradle、release contract 與 App 設定載入仍限定 staging，也還沒接推播；待另開 PR。
- 匿名 crash reporting 預設關閉、只存本機；尚無上傳端。

## 下一步／待決定

1. 帳號刪除（DEC-116）：Portal 與 mobile-api 都已上線並設好 Apple 撤銷。2026-12-30／31 Owner 用 build 13 與「Apple 測試」
   帳號走過 App 申請 → Portal 執行，log 正常；App 是否顯示「帳號已刪除完成」待 Owner 確認。
2. 隱私說明草稿 [`MOBILE_PRIVACY_DRAFT`](../releases/MOBILE_PRIVACY_DRAFT.md) 同步「30 天內完成」與保留範圍；
   正式隱私政策、保存期限與商店隱私問卷尚未決定。
3. 正式 App 上線（DEC-117）：驗收 1.0.0(17) → 開放隊友並建 20:00 未回覆提醒 Scheduler（Owner 核准）。
3a. App Store 上架（Unlisted 發布）：缺口、分工與順序見 [`APP_STORE_LAUNCH_PLAN`](../releases/APP_STORE_LAUNCH_PLAN.md)。
   Apple 登入已於 2026-12-30 在正式環境驗收；Google 登入改為隱藏、只支援 iPhone（build 13）。
   剩聯絡資料與商店資料。
4. 費用：staging drain 已改每 5 分鐘（2026-12-16）；可再考慮清舊映像檔（正式專案約 10 GB）與刪暫停的 `Test` Scheduler。
5. 持久管理員權限 cutover、Event 功能上線，依需要另排。
6. iOS 上傳前改用 Xcode 27（Apple 2027-04 起要求）。
7. 手動新增比賽（2026-12-31 上線，App 表單在 build 15，Owner 已實測新增友誼賽。要求是不和聯盟爬蟲的比賽打架）：
   - 來源放獨立新表 `manual_games`（migration `0019`；友誼賽／聯盟臨時賽、建立者、去重 key、`adopted_at`），`games` 不加
     欄位。聯盟比賽 `id`、取消者與原因這次不做。
   - 友誼賽完全不參與同步配對。臨時賽在官網出現前不取消；官網同一天同隊伍出現時併入原紀錄、保留回覆，時間不同走
     異動通知；先配一般聯盟比賽，數量不符就不動並通知幹部；登在別天就照常新增並通知幹部確認。
   - 當天縮減的通知與每週賽程要包含手動比賽；讀不到 `manual_games` 時中止同步並告警。
   - `POST /api/v1/officer/games` 與選項 API，權限同活動管理。改時間不做，要取消後重建。
   - App 入口在「我的 → 管理 → 新增比賽」。友誼賽建好後可接著建活動（聚餐等）。
   - 活動可以放入比賽（Owner 2026-12-31 核定；已上線，App 在 build 16）：`POST /officer/events/{id}/games`，
     沿用既有 `activities.game_id`，不需 migration。一個活動可放多場；標題與時間跟著比賽；回覆就是比賽的回覆；移出或
     取消活動不取消比賽；未邀請的比賽可先放，邀請發出後才能回覆。
   - 取消活動時可勾選一併取消裡面還沒開打的友誼賽（App build 17；聯盟比賽不行）。16:30 之後才取消、且隔天 16:30 前開打的
     比賽趕不上取消通知。草稿可永久刪除，但在 Portal 個別調整過邀請名單的不行（稽核紀錄不可刪）。
7a. App 行事曆先顯示尚未邀請的比賽：`GET /games?include_uninvited=true` 已上線，App 端在 build 15。只在行事曆以灰色
   顯示、不能回覆。
8. 帳號開通通知（E4，Owner 2026-12-13 核定、2026-12-24 選「推播＋一鍵重新登入」）：已上線（服務 2026-12-24、
   0016 於 2026-12-28、App build 11）。2026-12-28 Owner 以審核碼帳號驗過開通推播。之後加上幹部回覆推播
   （待審核且開了通知的人，每批幹部回覆送一則；build 12）。2026-12-30 Owner 用從未登入的 Apple 帳號在真機走完：
   留言 → Portal 回覆 → 回覆推播 → 核可為非會員 → 開通推播 → 重新登入。
   - 待審核頁的「開通時通知我」把推播 token 存在 `mobile_activation_push_tokens`，綁待審核的登入身分（不建 Person、
     不給工作階段）。推播 drain 看到身分已核准就送一則「帳號開通了 🎉」再刪；被拒、封鎖或等超過 60 天的直接刪。
   - 點推播打開 App 會顯示「你已經通過了！」，再用同樣方式登入一次。不做免登入直接進入（需要新的長效憑證）。
9. 刪除完成通知（E6）：申請刪除時說明「30 天內完成、完成後自動登出」，並要求填 email，完成後寄信、寄出即刪。
   待 Owner 選寄信服務（Gmail API 或 SendGrid 等，需新 Secret）；需 migration 與隱私說明更新。
10. 暫停出席提醒（Owner 2026-12-14 核定）：後端與 Portal 2026-12-31 上線；App 開關在 build 15。
   給出國、長期不能打的人。
   - 「待追蹤」＝近 12 場（已邀請、未取消）有回過一次、這場還沒回覆、且沒有暫停的人；未回覆提醒、人數警示、出席報表共用。
     比賽邀請、取消、異動等通知不受影響。
   - 本人在 App「我的」開關；系統管理者在 App 成員頁或 Portal 人員頁替別人開關（幹部沒有人員頁權限）。
   - 最後一次回覆已不在近 12 場內時自動解除，之後一回覆就恢復追蹤。解除在 notify cron `/run-attendance-nudges`
     每次執行時做，所以要等未回覆提醒的 Scheduler 建好才會生效。
11. 台灣↔新加坡 DB 延遲：Portal、mobile-api、LINE webhook 已搬新加坡；private 的排程服務（notify cron、game
    broadcast、update-game-schedule、drain job）仍在 `asia-east1`，背景執行不急。舊的台灣 webhook function 待刪。
12. 審核對話結束滿一年後清除內容（`redact_closed_reviews`）已寫好，但沒有任何服務或排程呼叫，目前會一直保留；
    公開隱私權政策沒有承諾清除期限。要不要排程執行待 Owner 決定。
13. 比賽邀請以 App 為主（Owner 2026-12-31 同意分四步）：目標是同意的人不再收到 LINE 官方帳號的邀請。
   - 第 1 步（記錄選擇、App 詢問與開關、幹部統計）後端已上線，App 端在 build 14。LINE 目前仍廣播給所有人。
   - 未做：比對官方帳號好友與系統名單 → 改成依名單發送，先由幹部試行 → LINE 邀請加上「改用 App 收邀請」按鈕。
   - 不在系統名單裡的好友收不到依名單發送的訊息，所以比對完成前不能切換。
