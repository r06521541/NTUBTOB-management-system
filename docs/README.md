# 專案文件索引

本目錄依用途分成「協作與狀態」、「產品規劃」及「營運」三類。新工作應先從下列入口閱讀，不要依賴不存在的 `docs/STATUS.md` 或 `docs/ROADMAP.md`。

## 協作與目前狀態

- [`../AGENTS.md`](../AGENTS.md)：agent 工作規則、需要 Owner 核准的事、驗證指令。
- `coordination/PROJECT_STATE.md`：現在的系統狀態與下一步。
- `coordination/DECISIONS.md`：仍然有效的產品、架構、授權與安全決策。
- `coordination/archive/`：歷史紀錄，平常不讀、不構成現在的授權。舊版協作規範、交棒檔與 DEC 原文在
  `archive/governance/`；TASK-169～203 的 task／report／review 在 `archive/tasks-169-203/`；已完成的一次性 runbook、SQL
  與被取代的規劃在 `archive/docs-2026-12/`（保留原路徑）；更早的依階段分在其他子目錄。

新工作以 PR 說明記錄範圍、驗證與限制，不再另建 task／report／review 三件組。

## 產品規劃

- `planning/WEB_PORTAL_PLAN.md`：Web Portal 產品方向與長期風險清單；部分早期事實已由後續任務解決，最新狀態以 `PROJECT_STATE.md` 為準。
- `planning/ROLE_ACCESS_PROPOSAL.md`：普通隊員、幹部與系統管理者的權限方向及未決議題。
- `planning/EVENT_MANAGEMENT_PLAN.md`：Event／Activity、多場比賽、旅遊與非聯盟活動願景。
- `planning/FLUTTER_CLIENT_PLAN.md`：Flutter 第一階段產品、session、mobile API、通知與 staging 規格草案。
- `planning/MOBILE_AUTH_API_CONTRACT.md`：TASK-108 的 native LINE、App session、API v1、出席 enum 與 idempotency 契約。

規劃文件不自動授權 schema、migration、部署或正式環境操作。落地範圍必須另寫入當前 `TASK-xxx.md`。

## 使用說明

- `user-guide/LINE_TO_APP.md`：從 LINE 搬到 App 的老隊友導覽主文件（LINE 公告與 App 內導覽依此改寫）；使用流程變更時要回顧。

## 營運與部署

- `operations/DEPLOYMENT_RUNBOOK.md`：production 部署批准閘門、停止條件與 rollback 原則。
- `operations/GEN2_FUNCTION_ROLLBACK.md`：Cloud Functions Gen2 recovery 流程。
- `operations/deployments/`：歷次部署證據與 rollback 基準。
- `operations/data/TASK-049-SUPABASE-CATALOG-SANITIZED.md`：TASK-049 去識別化的
  production schema catalog，供本機 migration fixture 與 review 使用；不含資料列或憑證。

## Release readiness

- `releases/MOBILE_RELEASE_MATRIX.md`：去識別化的 Android Closed Testing／公開版與 iOS
  TestFlight／公開版 gate matrix；區分 repository evidence 與未來 store、signing、真機、provider
  及 production Owner gate，不代表已上傳或可發布。

部署文件記錄歷史證據；真正部署前仍須重新查證 exact commit、revision、traffic、identity 與 Secret reference metadata，並取得當次 Owner 授權。

## 本機開發

- `development/INFRASTRUCTURE_RELIABILITY.md`：簽署、CI/CD、憑證、migration 等重要基礎建設的實作指引與教訓；
  不額外授權外部操作。

- `development/AGENT_ENVIRONMENT.md`：Windows／Codex runtime、Git、Black、gcloud、Docker、psql、checksum 與
  中斷重試的已知陷阱；本機作業必讀。
- `development/LOCAL_PORTAL_DATA.md`：TASK-048 專用的隔離 PostgreSQL、Alembic migration rehearsal、contract tests 與 named-volume 清理方式；不授權或連接 production。

## 維護規則

- 現況改變：更新 `PROJECT_STATE.md`（保持在一個畫面內，只寫現在與下一步）。
- Owner 核准持續有效的方向：在 `DECISIONS.md` 加一到兩行；被取代的移到 archive。
- production deployment：新增 `operations/deployments/` 證據。
