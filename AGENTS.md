# AGENTS.md

本 repository 的 coding agent 工作規則。若子目錄另有 `AGENTS.md`，以最近者為準。

## 工作方式

- 用繁體中文回報；程式碼、識別字與既有英文文件維持原語言。
- 做 Owner 要的最小可用版本，不順手擴張範圍或重構無關程式碼；超出要求的機制先問。
- 動手前先 `git status --short`；既有未提交變更屬於 Owner，不覆寫、不回復、不一起 commit。
- 現況看 [`docs/coordination/PROJECT_STATE.md`](docs/coordination/PROJECT_STATE.md)，
  仍有效的決策看 [`DECISIONS.md`](docs/coordination/DECISIONS.md)，Windows 環境看
  [`AGENT_ENVIRONMENT.md`](docs/development/AGENT_ENVIRONMENT.md)。文件與程式衝突時以程式、測試和 Owner 最新指示為準。
- `docs/coordination/archive/` 只是歷史，平常不讀，也不構成現在的授權。
- 不以「測試通過」推定線上整合正確；沒驗證到的部分在回報中明說。

## Git

- 不直接 commit 到 `main`；在分支上工作。完整 SHA 用 `git rev-parse` 取得。
- Owner 要求的工作範圍內，可自行 branch、commit、push、開 PR、修 CI，CI 全綠後 squash merge（DEC-076）。
- Repository 是公開的：push 前確認沒有機密、個資或真實帳號識別。
- Commit 標題描述行為：`<type>(<scope>): <outcome>`。

## 需要 Owner 逐次核准的事

部署、正式資料庫 migration／DDL／DML、Secret／IAM／Scheduler／雲端資源變更、真實 LINE／Discord 通知、
商店簽署／上傳／發布、新增費用、不可逆刪除，以及連線正式 DB 或真實使用者資料。流程：唯讀查證 →
向 Owner 說明 exact target、影響與 rollback → Owner 核准 → 執行一次 → 立即驗證。結果不明時不重送，先唯讀查清楚。

帳密、驗證碼、MFA、consent 與 provider subject 由 Owner 本人操作，不交給 agent、不寫進 repository。
Owner 自建的隔離 staging 沙盒可依 DEC-100 自主操作，但不推論到 production。

## 機密

- 不讀、不顯示、不提交 `envs/**/.env.yaml` 或任何服務目錄的 `.env.yaml`；只參考 `.env_example.yaml` 的 key 名稱。
- 測試只用明顯的假 token／假資料，mock LINE、Discord、crawler、weather、GCP、Apple、Google 與資料庫。
- Secret 不進 source、Docker build arg、image、URL、例外或 log；Docker build context 要排除 `.env.yaml` 與憑證。
- 不為了讓測試通過而放寬 authentication、authorization、session、webhook signature 或 Cloud Run／Functions IAM。
  公開的 LINE webhook 必須驗證 signature。

## 專案概覽

Python 3.10 的 Flask／Functions Framework 服務部署在 Google Cloud，加上 Flutter App（`clients/flutter_app`）。

| 路徑 | 用途 |
| --- | --- |
| `apps/web_portal/` | Web Portal、LINE Login、出席與管理頁（Cloud Run） |
| `apps/mobile_api/` | Flutter App 的 API |
| `apps/game_broadcast_service/`、`apps/notify_cronjob_service/` | 廣播與排程通知（Cloud Run，private） |
| `functions/line_webhook_handler/` | LINE webhook（公開，驗 signature） |
| `functions/update_game_schedule/` | 更新賽程（private） |
| `shared_lib/shared_module/` | 共用 models、portal_data、LINE/Discord、設定 |
| `migrations/` | Alembic（schema `ntubtob`） |
| `envs/`、`makes/` | 環境設定與部署 targets |

修改 `shared_lib/` 會影響所有服務：本機要重新 build／install（`make build-and-install-shared-lib`，或
`python -m pip install --no-deps --force-reinstall ./shared_lib`），部署前要把新的 `shared_lib-0.0.1.tar.gz`
放進對應服務的 `dist/`。

## 驗證

- 修 bug 先寫能重現的測試；新增行為要有可離線執行的測試。
- 只跑受影響的 suite（CI 也一樣）：例如 `python -m unittest discover -s apps/web_portal/tests`，
  portal-data 用 `python -m unittest discover -s tests/portal_data`；需要 PostgreSQL 的測試在 CI 的 15／16 matrix 執行。
  一律從 repository 根目錄執行。
- Python 格式：`python -m tools.repository_quality check --working-tree`；需要時
  `python -m tools.repository_quality format --paths <owned files>`。不要跑全庫 `make format`。
- Flutter：在 `clients/flutter_app` 跑 `flutter analyze` 與相關 `flutter test`。
- 改到 App 使用流程（分頁、出席回覆、登入、通知、支援頁）時，回顧
  [`docs/user-guide/LINE_TO_APP.md`](docs/user-guide/LINE_TO_APP.md) 與 App 內 LINE 導覽，並在 PR 說明寫明結果。
- 交付前：`git diff --check`、`git status --short`。
- Windows 上 Black 多檔執行若卡住，改逐檔檢查；Makefile 依賴 Unix 工具時直接跑 Python 指令，不改 Makefile。
- Checksum-locked 文字 artifact 先把 CRLF 轉 LF 再算 SHA-256，沿用既有 generator／verifier，不用 `Get-FileHash` 重產。

## 程式慣例

- 維持 Python 3.10 相容；用既有 Black／isort，不引入新 formatter。
- Handler 保持薄層：解析／驗證 → 可測試的 helper → response。
- 時間用 `shared_module.settings.local_timezone` 或帶時區的 datetime（Asia/Taipei）。
- 網路請求要有 timeout；外部錯誤轉成不含 token、secret 或完整 response body 的訊息。
- Module import 時不做網路／資料庫操作，也不固定「現在時間」。
- 改共用 model、訊息格式或介面時，搜尋並更新所有 callers。
- Schema 變更要寫 Alembic migration，並說明相容性、回填與 rollback；新舊版服務要能在 rollout 期間共存。
- 通知、webhook、排程要考慮重試與重複投遞，副作用要有 idempotency。
- LINE Notify 已棄用；LINE Official Account／Messaging API、LINE Login、webhook 與 Discord 是不同能力，依實際 caller 使用。

## 回報

最後回報精簡說明：完成了什麼與重要取捨、實際跑過的驗證與結果、尚未驗證或需要 Owner 決定的事、變更檔案。
不隱藏測試失敗或環境限制。
