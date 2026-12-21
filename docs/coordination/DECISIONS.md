# 現行決策

只列仍然有效的決策，每條保留原編號。原文（含 DEC-001～116 的完整敘述與已失效的流程決策）見
[`archive/governance/`](archive/governance/)；歷史原文不授權現在的操作。新決策從 **DEC-118** 開始編號。

## 授權與營運

- **DEC-076 Git**：Owner 要求的工作範圍內，agent 可自行 branch、commit、push、PR、修 CI，CI 全綠且無範圍擴張時
  squash merge。不含部署與下列需核准事項。
- **DEC-078 Production 與外部操作**：部署、正式 DB DDL／DML、不可逆資料操作、Secret／IAM／Scheduler／雲端資源、
  真實通知，需 Owner 對 exact target、範圍與 rollback 逐次核准；唯讀查證 → 核准 → 執行一次 → 驗證；結果不明不重送。
- **DEC-100 隔離 staging 沙盒**：Owner 自建的 staging 專案（如 `ntubtob-mobile-staging`）內，agent 可在確認 exact
  target、成本、公開邊界與 rollback 後自主 build、部署、traffic、runtime env、虛構資料等操作；Secret payload、
  登入／MFA／consent、簽署／商店、production、真實資料、新費用、公開權限、不可逆刪除仍需 Owner。
  共用 Google Auth Platform 維持 External／Testing，不為 staging 增加正式 callback。
- **DEC-085 通知渠道**：LINE Notify 與 `line_notify_tokens` 已棄用；LINE Official Account／Messaging API、LINE Login、
  webhook 與 Discord 仍可用，依實際 caller 選擇。
- **DEC-087 Checksum**：文字 artifact 先 CRLF→LF 再算 SHA-256，沿用既有 generator／verifier。

## 身分、人員與權限

- **DEC-079 / 080 人員模型**：Member 是校友名冊的正式成員，對應一個 Person；Person 可有多個登入身分
  （provider＋subject 全域唯一），不依姓名／頭貼／email 自動配對。Person 狀態、身分狀態、資格（qualification）
  三者分開管理；恢復已撤銷資格必須明確操作。
- **DEC-081 資格與出席**：`team_player` 只給正式 Member；`guest_player` 必須有期限（最長五年，Asia/Taipei 日期，
  以比賽開始時間判定），撤銷不刪歷史。
- **DEC-082 / 090 管理權**：Production admin 以 `WEB_PORTAL_ADMIN_MEMBER_IDS` allowlist 為準；改成持久角色需明確
  cutover 並保護最後一位管理員。Admin 可在 UI 指派 `basic ↔ officer`，Officer 只有明列的能力。
- **DEC-083 Phase C**：Phase C schema／audit 不以 destructive downgrade 回復，錯誤用 forward compensation。
- **DEC-084 Portal**：mobile-first、隊徽深藍；LINE Login 保持 state／session binding，不為 redirect 便利放寬。
- **DEC-112 Apple 首次登入**：Apple 可首次登入成為待核准身分；未核准不得取得隊務資料。管理員把它配對既有隊員
  或核准為新 Person，不重複建 Person、不預設幹部權限。

## 賽事與活動

- **DEC-089 Game command center**：正式 Game／名單／出席資訊唯讀；守位試排只存在瀏覽器 session，永不持久化。
- **DEC-101 / 102 / 106 Event**：Officer／Admin 可建立、編輯、發布、取消 Event；發布時建立不可變的邀請快照，
  之後資格變化不改寫。Event／一般 Activity 三態出席，linked Game 沿用 Game 五態。發布不自動通知；
  通知需另行預覽確認，收件者取自快照；確認後同時建立 App 內通知與推播（Owner 2026-12-19 決定）。Guest-player 是有期限的 Person 資格
  （scheduled／active／expired／revoked），所有變更留 audit。

## Mobile App

- **DEC-092 / 093 / 094 / 096 / 097 App 架構**：手機 App 透過版本化 Mobile API 使用 server-owned session
  （短期 access token＋輪替 refresh token），登入主體是 Person；權限與出席規則由 server 決定。離線只讀，
  mutation 必須在線。原生 LINE Login 由後端驗證 ID token 與 nonce。demo、staging、production 嚴格分離。
- **DEC-095 App 通知**：推播、Discord、收件者展開與 audit 由後端負責，App 不持有渠道 secret。
- **DEC-103 / 104 Android**：package `tw.org.ntubtob.portal`，Play App Signing，upload key 只從 repository 外注入；
  Closed Testing 改接正式環境（DEC-117）。公開發布需重新核對並由 Owner 核准。
- **DEC-105 / 108～111 iOS**：Apple 發布主體為個人帳號。iOS 以 Xcode archive／export 交付；簽署材料與 ASC
  上傳金鑰保存在 GitHub Environment `ios-native-signing`，只在 ephemeral macOS runner 使用，不進 log／artifact。
  TestFlight 改接正式環境給隊友使用（DEC-117）；公開發布需 Owner 核准。
- **DEC-117 首發渠道**（Owner 2026-12-16）：隊友用 iOS TestFlight 與 Android Closed Testing 安裝，兩者接正式後端
  （取代原本「只連 staging」）；staging 改由本機／開發 build 測試。推播用正式專案 `ntubtob-schedule-405614` 加上
  Firebase。首發只開 LINE 登入；Google 登入等 OAuth 改為正式發布後再開，Apple 登入維持關閉到公開上架前。
- **DEC-107 Crash reporting**：預設關閉、使用者 opt-in、只存本機的匿名固定格式；尚未選定 provider。

## 帳號刪除

- **DEC-116 最小帳號刪除**（補充 DEC-112；DEC-114 的共用內容人工處理第一版暫停）：App 內申請 → 管理員在 Portal
  執行 → App 告知 30 天內完成。刪除登入身分、session、裝置與 App 收件匣、Apple 授權；隊員 Person 與出席紀錄
  由球隊保留。設計見 [MINIMAL_ACCOUNT_DELETION](../planning/MINIMAL_ACCOUNT_DELETION.md)。
- **DEC-113 共用 LINE 公告**：刪除服務帳號不改變 LINE 官方帳號廣播／群組公告；要停止需使用者自行封鎖或退群，
  刪除說明須講清楚。個人化通知必須停止。
- **DEC-115 Staging 刪除測試身分**：Google 用 Owner 的次要帳號；Apple、LINE 可用 Owner 本人帳號但只限 staging
  channel 與虛構資料。若 staging 與正式共用 provider client／channel，此放寬失效。

## 維護方式

新增決策只記跨任務持續有效的產品、架構、授權或安全規則，一到兩行即可；被取代的移到 archive。
