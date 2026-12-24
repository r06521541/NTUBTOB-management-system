# iOS App Store 上架計畫

狀態：2026-12-19 草稿。整理從 TestFlight（DEC-117）走到 App Store 還缺什麼、誰做、順序。
平台規則以提交當下 App Store Connect 與 [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) 為準。

## 發布方式

建議用 [Unlisted App Distribution](https://developer.apple.com/support/unlisted-app-distribution/)：
只有拿到連結的人能下載、搜尋不到，適合只給隊員用的 App；一樣要過 App Review。
Owner 先在 Apple 網站送申請（需要 App Store Connect 已有這個 App）。

TestFlight 可以繼續並行：每個 build 90 天到期，正式上架前隊友照常用。

## 缺口與順序

| # | 項目 | 誰 | 狀態 |
| --- | --- | --- | --- |
| 1 | 公開隱私權政策與支援頁 | Claude／Owner 定稿 | PR #342；部署需核准 |
| 2 | App 內可點的隱私權政策與支援連結（Guideline 5.1.1） | Claude（App） | 待做；App 目前沒有外部連結 |
| 3 | 「用 Apple 登入」正式環境（Guideline 4.8） | Owner＋Claude | 見下節；工具 PR #343 |
| 4 | 給審核員的帳號（Guideline 2.1） | Claude＋Owner | 方案 B（Owner 2026-12-19 選定），見下節 |
| 5 | Repository 允許 `app-store` 打包 | Claude | 3 驗收後才做 |
| 6 | App Store Connect：App 隱私權問卷、截圖、說明、分級、地區、審核備註 | Owner | 1–4 完成後 |
| 7 | 送審、上架、通知隊員改裝 | Owner | 最後 |

## 「用 Apple 登入」正式環境

App 提供 LINE（以及之後的 Google）登入，依 Guideline 4.8 要同時提供 Apple 登入。
程式已完成（mobile_api `/api/v1/auth/apple/*`、App 原生按鈕、DEC-112 首次登入待核准、DEC-116 刪除時撤銷），
缺的是正式環境設定；目前任何環境都還沒有 Apple 登入的真機驗收。

1. **Owner，Apple Developer**
   - Identifiers → `tw.org.ntubtob.portal` 確認已勾 Sign in with Apple（TestFlight build 已帶這個 entitlement）。
   - 同一處的 Sign in with Apple 設定填 Server-to-Server Notification Endpoint：
     `https://mobile-api-556891917512.asia-southeast1.run.app/api/v1/auth/apple/notifications`。
   - Keys → 建一把勾 Sign in with Apple 的金鑰，下載 `.p8`、記下 Key ID（不要和 App Store Connect API 金鑰共用）。
2. **Owner 核准後建立兩個 Secret**（名稱見 `tools/apple_sign_in_secret.py`）：
   `mobile-api-apple-client-secret`、`mobile-api-apple-provider-credential-key`。
3. **Owner 在有 `.p8` 的電腦執行**（先不加 `--execute` 看到期日，再加上去執行）：

   ```powershell
   python -m tools.apple_sign_in_secret client-secret --key-file <AuthKey.p8> --key-id <KEY_ID> --team-id <TEAM_ID>
   python -m tools.apple_sign_in_secret credential-key
   ```

   client secret 最長六個月，要在到期前重跑一次並重新部署；credential key 只建一次，工具會拒絕覆蓋。
4. **部署（各需核准）**
   - mobile-api：加上 `MOBILE_API_APPLE_AUDIENCE=tw.org.ntubtob.portal`、
     `MOBILE_API_APPLE_NOTIFICATION_AUDIENCE=tw.org.ntubtob.portal` 與上面兩個 Secret。
     四個值缺一個就只有 Apple 登入回 503，其他登入不受影響。
   - Web Portal：加上 audience 與兩個 Secret，帳號刪除才能撤銷 Apple 授權；沒設定時有 Apple 身分的刪除申請會被擋下。
5. **驗收**：TestFlight 真機用 Apple 登入 → 出現待核准 → Portal 管理員配對 → 重新登入可用 →
   申請刪除 → Portal 執行（含撤銷）→ App 登出。

## 審核員帳號

審核員必須能登入並看到主要功能。用自己的 Apple ID 登入只會停在「待核准」，幾乎一定被退件。

| 方案 | 做法 | 優點 | 缺點 |
| --- | --- | --- | --- |
| A. 專用 Google 帳號 | Owner 開一個審核用 Google 帳號，加進 OAuth 測試名單，連到一位 Basic 權限的「App 審核」隊員；審核備註附帳密 | 不用寫程式 | 正式 App 要開 Google 登入按鈕（DEC-117 目前只開 LINE）；Google 可能對新裝置要求手機驗證，審核員會卡住 |
| B. 審核碼登入 | 後端加一個預設關閉的登入方式：輸入審核碼（存在 Secret）就以「App 審核」隊員身分登入；只在送審期間打開 | 最穩定、不依賴第三方 | 要寫後端與 App 畫面；App 上要有審核員找得到的入口 |
| C. 只附示範影片 | 審核備註說明只限隊員並附影片 | 不用改 | 不符合 2.1 的「demo account 或完整 demo mode」，被退件機率高 |

不論哪個方案，審核帳號都是 Basic 權限，看得到賽程與出席名單（隊員姓名）；
若不想讓審核員看到真實名單，方案 B 可以改成只顯示示範資料，工作量再大一些。

**採用方案 B 的上線步驟**（後端已實作；App 入口另開 PR）：

1. Owner 在 Portal 新增隊員「App 審核」，權限維持 Basic、不給任何資格以外的權限。
2. Owner 核准後建立 Secret `mobile-api-review-login-code`，值為 32–256 個可見 ASCII 字元的隨機碼
   （例如 `python -c "import secrets; print(secrets.token_urlsafe(32))"` 直接 pipe 進
   `gcloud secrets versions add ... --data-file=-`，不要貼在聊天或檔案裡）。
3. 部署 mobile-api 掛上 `MOBILE_API_REVIEW_LOGIN_CODE`（核准）。沒掛時這個 API 不存在（404）。
4. Owner 用 App 的審核碼登入一次 → 出現待核准 → 在 Portal「待審核身分」（或 App「成員資格管理」）找到「App 審核碼」申請，
   按「核可為非會員」，顯示名稱填「App 審核」、不勾任何資格（會建立一位 Basic 人員；第 1 步可省略）→ 再用審核碼登入一次就能進入。
5. 送審時把審核碼寫在 App Store Connect 的 Review Notes（只在 Console，不進 repository）。
6. 審核通過後移除 Secret 掛載重新部署，或在 Portal 撤銷這個身分；兩者都會讓審核碼失效。

## 商店資料

- 隱私權政策 URL：`https://web-portal-556891917512.asia-southeast1.run.app/privacy`
- 支援 URL：`https://web-portal-556891917512.asia-southeast1.run.app/support`
- 帳號刪除說明：`https://web-portal-556891917512.asia-southeast1.run.app/support#delete-account`
- App 隱私權問卷依 [MOBILE_PRIVACY_DRAFT](MOBILE_PRIVACY_DRAFT.md) 的資料盤點逐項填，送審 build 要重新核對。
- 截圖用送審 build 實機拍，不用舊版或假資料畫面。

## Repository 打包（第 5 項，Apple 登入驗收後）

`clients/flutter_app/ios/validate_store_release_config.sh` 只在下列條件都成立時允許 `production:app-store`：
`StoreReleaseContract.xcconfig` 改成 `ready`、Dart define `APPLE_SIGN_IN_RUNTIME_IMPLEMENTED=true`、
`APPLE_PROVIDER_CONFIGURED_EXTERNALLY=YES`、entitlements 含 Sign in with Apple。
`tools/ios_native_signing.py` 目前固定 `IOS_DISTRIBUTION_CHANNEL=testflight`，要加 app-store 選項。
上傳到 App Store Connect 的是同一種 build，TestFlight 與送審可用同一個 build 號。

另外：2027-04 起上傳要用 Xcode 27。
