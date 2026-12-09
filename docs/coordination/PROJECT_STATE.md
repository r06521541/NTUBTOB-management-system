# 專案狀態

更新：2026-12-10。只寫「現在是什麼狀態、下一步是什麼」；歷史看 git log、PR 與
[`archive/`](archive/)。外部狀態是最近一次紀錄，不是即時盤點，動手前要重新唯讀確認。

## 正式環境（最近紀錄）

- Web Portal `web-portal-00054-rtp` 100%（image commit `0d6efac`）；identity maintenance 開啟。
- LINE webhook `line-webhook-handler-00013-yab`（公開、驗 signature）；notify cron `notify-cronjob-service-00017-qms`（private）。
- 正式 DB 在 Alembic revision `0009_event_management_writes`。管理權仍由 `WEB_PORTAL_ADMIN_MEMBER_IDS` allowlist 決定。
- 197 位 Member／Person、56 組已配對 LINE 身分（Phase C 時的資料）。

## Staging（Owner 自建隔離沙盒）

- 專案 `ntubtob-mobile-staging`，服務 `mobile-api-staging`；DB 最近紀錄為 `0008`（未 fresh 查證）。
- Apple 相關 runtime 設定尚未配置；共用 Google provider 仍是 External／Testing。

## 已在 main、尚未上線

- Migrations `0010`～`0013`：Apple provider lifecycle、Event 通知與 guest-player、持久管理員權限、帳號刪除申請。
  上線需依序套用並經 Owner 核准。
- 帳號刪除（DEC-116）：App 內申請、Portal「帳號刪除申請」頁由管理員執行、App 告知 30 天內完成。
- Apple 首次登入與 Portal 人工核可（DEC-112），預設關閉。
- Event 通知與 guest-player 生命週期、持久管理員權限（尚未 cutover）。

## App

- Flutter App：LINE／Google／Apple 登入、賽程與出席、Event／Activity、通知、帳號狀態、支援頁；離線唯讀。
- iOS：`tw.org.ntubtob.portal` build 1.0.0(2) 已透過 TestFlight 給 Owner 本人內測（staging）。
  Apple／LINE 真機登入、其他裝置與公開發布尚未驗收。
- Android：Closed Testing 方向已定（DEC-103／104），連 staging。
- 匿名 crash reporting 預設關閉、只存本機；尚無上傳端。

## 下一步／待決定

1. 帳號刪除上線：部署 Portal 與 mobile_api、正式 DB 套用 `0010`～`0013`、Portal 設定 Apple 撤銷所需的三個
   runtime 值（Secret），各自需要 Owner 核准；先在 staging 用 DEC-115 測試身分驗收。
2. 隱私說明草稿 [`MOBILE_PRIVACY_DRAFT`](../releases/MOBILE_PRIVACY_DRAFT.md) 同步「30 天內完成」與保留範圍；
   正式隱私政策、保存期限與商店隱私問卷尚未決定。
3. 持久管理員權限 cutover、Event 功能上線，依需要另排。
