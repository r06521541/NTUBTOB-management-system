# TASK-203 implementation evidence and scope consolidation

## PR271 merge evidence — 2026-12-09 (not enabled)

Exact pre-merge head 9ed6dd94f72318e9d3643db8d6eca44d19cf703f = 6eedf18 (approved
UI) merged with bc704c4. Commands: gh pr view 271 --json headRefOid,mergeable,
mergeStateStatus,statusCheckRollup -> MERGEABLE/CLEAN, all 16 checks SUCCESS;
gh run list -> run 44457035594 success on that SHA. git diff bc704c4 9ed6dd9 on
pubspec.yaml adds only flutter_localizations. No local test rerun for this
closeout; evidence is the hosted run plus the CI run on the docs commit.
Squash merge is source-only; no migration, deploy, provider, Secret or flag change.

## Activation-readiness candidate — 2026-10-24 (not enabled)

Final source checkpoint: exactbc704c492c0363197450f57f5c839206c8360185,
PR271 remains Draft. Hosted40067351434 completed SUCCESS, all16/16 jobs PASS;
PR head re-read equals exact same SHA. Android actual log:584tests passed,
56Dart files formatted0changed,analyze noissues,fictional signed AAB built.
PG15/16, unsigned iOS and fictional Keychain archive gates all PASS. No actual
Apple signing/upload/provider/custody/deployment inferred. Commands: gh run view
40067351434 --json headSha,status,conclusion,jobs; gh pr view271 --json headRefOid,isDraft.
Local command python -u -m unittest discover -s tests/portal_data -q on ownedPG16
at parent28e8ead:1216runOK/skipped2,350.186s; exact final changes no Python source.
python -m tools.repository_quality check --working-tree:37PASS; shared rebuilt/
installed and all direct suites above PASS. git diff/show --check clean.

Real next gate: keep existing incremental0 OR authorize a bounded paid staging
custody path below, and identify a dedicated non-production provider test identity.
Do not reuse Owner's true team identity. Internal operator/provider-specific
adapters and real custody/backup/deploy/device proof remain unfinished; do not
call all software/live readiness complete. Bind that next composition to confirmed
custody/roles and test identity, rather than inventing another unbound controller.
No live writes, new fees, production enablement or merge. All delegated work
received/handled/released; four owned containers stopped with data retained.
This final status is local handoff evidence for next substantive work, not another
status-only commit/PR/CI cycle.

### Pending cost decision (not authority)

Official rendered pricing rechecked2026-10-24, Taiwan(asia-east1), monthly radio:
Standard regional flat namespace USD0.02/GiB-month; ClassA USD0.005/1000,
ClassB USD0.0004/1000. General egress to Taiwan USD0.12/GiB at first tier;
same-region GCP transfer free, not Supabase/external transfer. AlwaysFree excludes
Taiwan. Browser pricing selections only, no resource/billing mutation.
Secret Manager five single-location versions at USD0.06 each means USD0.30/month
if existing shared free quota consumed; enabled AND disabled count. First10000
accesses free per billing account; conservatively allow USD0.03/10000 if consumed.

Planning envelope (not measured current DB size): combined active/noncurrent/soft
deleted storage <=1GiB-month, <=1000 A, <=10000 B, <=10000 secret reads and <=1GiB
external egress gives 0.02+0.005+0.004+0.30+0.03+0.12=USD0.479/month before tax/FX.
Do not present this component subtotal as all-in rollout pricing: current DB backup
size, CloudBuild/ArtifactRegistry/CloudRun existing quotas and inherited IAM remain
unverified. No PITR/paid DB/VM/SaaS. Prefer current project, exact approved Taiwan
buckets and existing API; no region change or general infrastructure expansion.

Suggested future authority, if Owner chooses paid path: one-off rollout budget
USD5 plus ongoing USD1/month for this bounded staging custody/key use, subject to
fresh measured inventory and priced operations fitting BEFORE dispatch. This is
a proposed budget, not permission or a provider-enforced hardcap. Unknown/exceeding
estimate still stops that operation; never destroy necessary evidence to meet it.
Alternative keep incremental0: keep feature off and retain source/CI readiness;
reusing CloudBuild bucket weakens isolation, US region changes approved locality
and still does not prove free account-wide quota. Neither is an automatic fallback.
Primary sources: https://cloud.google.com/storage/pricing and
https://cloud.google.com/secret-manager/pricing . Existing zero authority unchanged.

Exact28e8ead4115f25766f810d000ce928b926935d74 full localPG16 finished:
1216 tests run OK/skipped2 (1214 passed),350.186s. All four local fixture URL
variables bound to owned localhost55438; native bootstrap/head24 then discover
tests/portal_data, unbuffered Python preserved numeric summary. Shared-erasure
245PASS0.647s. Same exact hosted40066777010 Android format/analyze PASS,
582tests PASS/2FAIL: lost-response false/true cases both expect old online wording
at composition_test:93. Main changes only that literal to actual new wording;
independent source ACCEPT received/released, existing no-full-completion/no-secret/
no-double-verification assertions retained. Hosted40066777010 completed FAILURE:
all14 other jobs PASS including PG15/16 and both iOS; final gate failed due Android
tests only. Corrected samePR exact candidate still needs observation. No guard relaxation.

Current0024 source checkpoint: exact revision separates verified local cleanup
from provider/backup closure. Unresolved provider no longer retains the local
account after every nonprovider item and restore suppression are confirmed;
it never becomes full completed or authorizes new dispatch. Late trusted evidence
can close only an existing started provider item, without the deleted target or
raw plan. Plan+30 purge requires both item and legacy-step nonprovider closure;
runtime RLS inventory includes steps. Missing/manual/unknown never permit full
completion/minimal180. Older revisions keep the original guarded policy.
No new tables/statuses/grants/long-term Google or LINE token custody.

Actual RED18:15PASS/3FAIL12.636s (last outcome sequence consumed by manual result,
same-timestamp downgrade, unresolved nonprovider legacy step). Corrected frozen
18 realPG PASS10.508s on fresh localhost55438, independent source ACCEPT received.
First fixture attempt3errors and next6errors were test isolation/inventory/replay
preconditions, not semantic RED: retained55435 untouched, new tests use existing
FreshErasureDatabases owned clones, never trigger disabling or evidence deletion.
Upgrade refuses historical false completion; unused native downgrade restores
exact function bodies/ACL. Used incompatible histories refuse native downgrade.
Old seq3 non-success history remains unresolved; no automatic repair/backfill.

Main37Python quality PASS; readiness29runOK/skipped6. Shared rebuilt/reinstalled
offline after initial filesystem permission rejection; installed Mobile127/Web267/
LINE26/notify11/broadcast28PASS. Current fullPG16 running, not yet called green.
Exactd64ebcfbeba81bf18e6a966483435e16cf7e7318 hosted40065730871 FAILURE:
PG15/16/services PASS; Android analyzer rejects Client class vs constructor tearoff
(Main fixes http.Client.new); iOS unsigned reports Development Team/Provisioning
requirement, not proven same cause. No signing settings changed to mask failure.
Same-PR corrected exact candidate must earn its own hosted evidence.

Remaining live gate is unchanged zero-incremental-fee authority: observed staging
has no isolated erasure/backup bucket. Taiwan GCS is outside Always Free regions;
five new single-location Secret versions could cost USD0.30/month if existing
billing-account free quota is consumed, before storage/operations/transfer.
Account-wide quotas not verified; Taiwan component rates now verified above,
not an all-in quote or zero-cost promise. No bucket/key/IAM/provider/deploy mutation performed. Actual
review/operator/custody/backup proof and provider-specific bounded adapters still
need integration before real account handling, never infer readiness from CI.
Sources rechecked2026-10-24: https://cloud.google.com/storage/pricing and
https://cloud.google.com/secret-manager/pricing . No budget increase assumed.

New default-off runtime continuation: actual API bootstrap conditionally injects
the intake/receipt/fresh-proof service, with distinct keys, exact guard opt-in,
complete Apple configuration and singleton nonce-bound Google audience. No
executor/materializer/store is created at intake. Actual three real App roots
share a strict staging-only entry gate; disabled behavior remains unchanged.
Optional post-native-auth bounded reachability refresh fixes pause/resume return
race, without another prompt or weakened offline/currentness. Stable options/
root across connectivity; config/platform/store replacement retires original root.
Independent bounded source ACCEPTs received for backend/App, Main corrected App
two lifecycle/root findings before acceptance; native tests still require hosted.

Actual isolatedPG Person regression reproduced a false online completion when
LINE credential_missing meant only no Apple credential row. Person exception now
Apple-only, consistent with pending; fictional success fixture explicitly confirms
its fake LINE revocation. RED1FAIL3.790s then full Person27PASS50.797s. Independent
source ACCEPT received, no actual provider revocation inferred. Real intake-only
factory three-provider PG regression1PASS1.252s proves receipt/fresh proof/blocking
without review, jobs, sealed plans or execution. Rebuilt/installed shared: Mobile127,
Web267,LINE26,notify11,broadcast28,shared-erasure244PASS. Backend focused21PASS.
Seven owned Dart files formatted in official cached isolated Dart3.13.0; no WDAC
bypass or local Flutter execution. New exact hosted candidate still required.

Exactfc70f9b6395aa4c729888619698ba74b418bc2bd run40064866377 completed SUCCESS
all16 jobs, including corrected Android matcher and PG15/16/native gates. Prior
564 PG16 log reports1194 tests OK skipped2,267.083s; local full exit0 count remains
unclaimed. These immutable runs do not prove the newer dirty runtime continuation.

Provider research rejects an unnecessary assumption of long-lived Google/LINE
refresh-token custody. Google native disconnect/access-token revoke exists; LINE
requires deauthorize, not merely logout/revoke. Actual source still lacks that
complete bounded adapter; no missing/unknown result is called revoked. Existing
online/provider completion coupling needs a minimal stage-aware continuation,
not a new generic workflow. Real cloud/custody/cost/provider/device gates remain.

Latest uncommitted continuation: additive0023 private verified-retention completion
and terminal180 minimal-evidence cleanup. Exact row permits, full stored postimage
checks, bidirectional FK inventory, global unlinked irreversible flag; preserve
authority operation/epoch/operator/time while removing only target linkage.
No per-target purge tombstone; missing root remains unverifiable, not success or
retry permission. Cancelled never-dispatched captured plans use the stronger
terminal180+verified-backup gate. No grants, shared-key destruction or activation.
Independent review initially REQUEST_CHANGES on four write-verification/catalogue
defects; actual RED7 failures plus one FK fixture error preserved. Corrected
13PG PASS4.918s. Main added real last-admin suspension/minimization regression;
fixture order/timestamp errors corrected without weakening production guards.
Latest focused15PG PASS5.799s includes14 cleanup tests and current metadata check,
which reports no pending operations. Metadata4offline PASS. Independent source
ACCEPT received (reviewer56offline PASS,38AST/diffPASS); Main shared242PASS,
quality38PASS, readiness/harness75runOK skipped13. Exact23 Python
compatibility retains historical22, unknown/multihead rejection and native guarded
fixture downgrade. Whole candidate still awaits full/latest hosted CI.

Google entry now propagates only explicit fresh port through captured actual root
context; ordinary login is not fallback. Default entry/main remain unchanged.
Four owned Dart files formatted in isolated cached official Dart3.13.0 container;
Windows Application Control was not bypassed. Local Flutter remains unverified.

Exact6e77e6aa17ea0b8a74e8c40413cbbdf9374a84d7 hosted run40062727377 completed
SUCCESS/all16 jobs (including PG15/16, Flutter, unsigned iOS and fictional signing).
Exact6e77 local freshPG16 full1178 run OK skipped2 (1176 passed),532.707s. These
prove that immutable snapshot, not this dirty0023 continuation. New fullPG16 is
running on fresh loopback55437; results must be recorded before claiming green.

Fresh55437 full portal_data discover completed exit0 on the unchanged Python
candidate committed as564712b231b199566dc62cbf130b3c7e857fbda7. Its final captured
tail contains buffered fixture stdout instead of unittest summary; no numeric
run/skip count is claimed for this run. Prior1178 count remains only6e77 evidence.
Shared rebuilt/reinstalled offline; installed Mobile113/Web267/LINE26/notify11/
broadcast28 PASS. No deployment artifact copy. Exact564 hosted40064421303 Android
failed one new test matcher: intentional StateError is not Exception. Main changes
only that expectation to throwsStateError; no product behavior or guard relaxed.
Other564 gates must be observed separately, and corrected head requires new CI.
Exact564 run40064421303 completed failure: all14 other jobs passed, including PG15/
16 and both iOS gates; Android matcher failure caused final gate failure. This is
not all-green. Same-PR one-line test correction will receive a fresh exact run.

Runtime audit confirms Docker bootstrap does not inject AccountErasureService and
main.dart does not enable entry. Apple has encrypted revocable credentials;
Google/LINE fresh identity assertions alone are not revocable token custody.
Internal review/operator composition, real custody/IAM/backup proof and bounded
staging migration/deploy/Owner device acceptance remain. No secret payloads read,
no cloud/provider/production/schema mutation, no runtime enablement/new fees.

Continuation adds reviewed exact-version GCS purge port (not durable coordinator
or all-copy absence), pure30/150/180 eligibility, additive0022 private backup
observations/global day150 new-effect fence and operator-only online+30 exact
sealed-plan purge. SQL permit/audit/delete are atomic, no shared-key deletion or
job completion change. Minimal-ledger180 cleanup and actual operator/runtime
assembly remain unfinished; do not deploy or call this readiness complete.
Independent bounded source ACCEPTs received for GCS/policy/SQL/plan-purge;
35 focused retention/PG/current-metadata tests PASS5.146s; 35 GCS tests PASS
(4 actualPG+31offline). Original intake concurrency+fresh components/helper+
initial retention selection51 PASS9.525s. These are not full latest-suite results.

Exact96da hosted run40061434140: iOS unsigned archive and fictional signing PASS;
Android format PASS but analyze one missing-braces lint failed; Quick expected
Apple guard contract failed; PG15/16 both fail fixture drop_preflight +teardown,
not product assertion. Main preserves the Apple guard and independent optional
Google registration, fixes lint, adds exact backend(pid,backend_start) read-only
close-drain before still-zero-session DROP. No FORCE/DDL retries.21 offline helper
contracts PASS; actual focused concurrency selection above PASS. CI raw output did
not contain connection identities, so the original root cause is not proven.
New candidate on same PR271 must obtain hosted gates; old run is not green.

New branch `codex/account-erasure-activation-readiness`, base
`8d1f7d46997701021fa3152ba8d143f8ff885ffb`. This substantial continuation is
not a claim that the previous source merge completed live deletion. Runtime/UI
activation, provider/cloud/Secret/deployment/production writes remain absent.

Implemented candidate: exact pending Apple/Google/LINE sealed capture/binding,
preserving historical wire/hash domains; non-Apple credential absence is not
silently confirmed by pending fulfillment. Additive0021 private continuity events
preserve original requested/due/receipt/evidence metadata and same receipt UUID.
SQL/Python readers validate the original-bound monotonic chain, including SQL
fresh-attempt triggers. Operator extension is private and exact/idempotent;
RLS-hidden or acknowledged evidence prevents native downgrade. Every caller must
be compatible before enabling it. No new runtime role grant or key-retention proof.

Google fresh-proof candidate uses official native per-request nonce APIs, not
ordinary login assertions or reinitialization with a global nonce. Optional owner
port stays null/default-off; server checks unchanged. Android unused client ID
normalizes empty, preserving the ordinary platform contract. Direct iOS SDK9.2.0
pin matches historical resolved evidence in TASK-200; it is not proof of a current
lock/binary. Source reviews accepted the bounded pending/continuity/Google changes;
live proof and native compilation are separate requirements.

Evidence actually run:
- Local PG16 pending fulfillment/plan suites48 PASS; continuity SQL/readers9 PASS,
  including original-day181 receipt/cancellation and fresh job/intake attempts.
- Affected seven legacy reader/intake/plan modules128 PASS before final SQL helper
  additions; this is not evidence for the latest full candidate.
- Shared erasure216, Mobile113, Web267, LINE26, notify11, broadcast28 PASS after
  shared sdist rebuilt/installed. Python compileall PASS; quality42 owned Python
  paths PASS; diff check PASS. Some later fixture-only edits separately formatted.
- Windows Flutter execution blocked by Application Control; not RED/PASS. Same
  Dart3.13.0 official Linux image, isolated/no-network, formatted six owned Dart
  paths. No local Flutter analyze/test/native-build claim.
- Full local PG first attempt had missing fixture environment and cascaded errors;
  second ran1144 tests with6 errors (uninitialized shared base, one stale current
  metadata head, four direct fixture-reuse target_provider errors), not green.
  Fixed the head/fixture compatibility and launched exact CI setup on a new,
  loopback-only disposable PG16 instance with all four required URLs:1150 run,
  OK skipped2 (1148 passed),336.638s. This predates0022 and is not latest full proof.

Read-only live inventory: exact staging GCP project/service is accessible and healthy;
no re-login needed. Existing staging storage list contains only the Cloud Build
bucket, not an independently isolated erasure custody/backup bucket. Exact optional
custody project search returned no accessible resource (not proof of global absence).
No secret payload, private input file or database row was read through that UI.
No resources/settings changed. Planned asia-east1 storage is not covered by GCS
Always Free's three US regions; zero incremental fee authority still blocks that
new storage operation, not offline/source work. Official public-repository standard
Actions runners are free; current repository is public and existing CI uses standard
ubuntu/macos runners, no larger runner or new artifact-upload step.

Remaining: controlled retention cleanup/150-day backup-unknown fence, actual provider
and internal review/operator/runtime assembly, custody/key/restore validation,
hosted native/PG evidence, staging migration/deploy/rollback and Owner device proof.
Do not mark ready, merge as complete or activate based on this partial candidate.

## Hosted acceptance and merge — 2026-10-20

All16 checks passed on exacthead e26d1edf104ad77aaf328454fbefaaebc45a0292,
run https://github.com/r06521541/NTUBTOB-management-system/actions/runs/39288894392 .
Includes PG15/16 full selected job, Android, both iOS platform jobs, services,
quality/quick/classifier and final gate. Earlier local cleanup timeout is retained
below and not retrospectively reclassified as local success.
PR270 ready then normal squash merge with --match-head-commit, no bypass;
API confirms merge2026-10-20T01:03:30+08:00, SHA8d1f7d46997701021fa3152ba8d143f8ff885ffb.
Post-merge main CI39290862387 targets that exact SHA, completed SUCCESS with all16
jobs green (API verified2026-10-20); heartbeat task-203-ci PAUSED via automation tool.
Main integration claim closed, all delegates released. No runtime activation/migration/deploy/real
provider or Secret operation/new fees. Worktree remains task branch to preserve
unrelated dirty changes. Post-merge status notes deferred to next substantive
planning commit per no-status-only-PR rule.

## Authenticated integration / CI in progress — 2026-10-19

### Hosted failure correction — 2026-10-20

Exact655fad1e7f4b5f4610c450bf6c17716fb910ef85 run39283447532 completed.
Both iOS platform jobs, service suites, classifier/quick/Python quality passed.
PG15/16 each failed five imports: new cross-API erasure tests import Mobile Flask
app but this job installed migration/shared dependencies only (929 tests reached,
five import errors, two skips; no full1120 claim). Android stopped at formatting
test/account_erasure_adapter_test.dart; this job did not reach App tests/build.
Minimal correction adds existing Mobile Flask==3.0.3 to portal test installation,
plus RED→GREEN workflow contract tied to that existing pin; no dependency/runtime
schema change. Adapter test diff only wraps a callback line using pinned formatter.
CI contracts42 OK(one skip), affected adapter6PASS, whole Dart format52files0change,
Python quality for contract1PASS and diffcheckPASS. Independent review and corrected
exact hosted gates required before ready/merge; no skipped failures or blind rerun.

2026-10-20 corrected full PG16 discovery1120/406.324s: original four errors resolved,
but one FreshErasureDatabases DROP exceeded existing5s statement_timeout, reported
as test+tearDownClass errors(two); two skips remain. Server log confirms timeout,
not a product assertion. Exact generated database retained with current owner and
zero connections; Main one-shot manual cleanup15s succeeded, no FORCE or base drop.
Do not report this full run green; no fixture timeout/guard policy changed.
Full Flutter initially526pass/one failure: production-demo future-window read real
today after fixed2026 fixtures elapsed. Minimal optional clock seam keeps real
DateTime.now default and injects existing fictional timestamp only in demo.
Independent task203-flutter-clock-review lease1 ACCEPT received/handled/released;
19 focused PASS, analyze3files noissues, full527 PASS. Final action-case clock
assertion placement verified by focused PASS. CI contract suite41 tests OK(one skip),
183 Python files quality PASS; staged233-file diff/literal checks completed.
GitHub official status reports Actions degraded since2026-10-19T15:49Z,
workflow processing delays: https://www.githubstatus.com/ . Corrected hosted run
39282478886 remains queued; obsolete initial run cancellation requested.
No bypass/ready/merge or production activation while required hosted proof absent.

Published default-off source commit91420e9bbddb5b70367672081671e68886caed7c;
single Draft PR270, initial hosted run39281943391 queued, no pending deployment gate.
Main canonical local PG16 discovery1120 tests/380.900s: four errors, two skips.
Two errors share stale verifier head0019, one metadata test upgrades only0019,
one historical mock omits explicit DBAPI autocommit=False. Existing failing tests
establish RED; minimal three-file correction22 offline PASS and independent
task203-ci-correction-review lease1 ACCEPT received/handled/released.
Focused PG attempt after full suite encountered retained Apple tables at legacy0005;
not treated as permission to drop evidence. Existing exact test-only native downgrade
to0004 plus Apple fixture helper restored canonical head; full discovery rerunning.
No migration artifact regenerated or runtime guard relaxed. Source commit remains
Draft until exact corrected hosted evidence; no activation/merge claimed.

Owner restored secure GitHub CLI login. Exact origin is the public canonical
repository; only existing standard hosted runners are selected, incremental fee0.
Publication review task203-publication-review lease1 ACCEPT received/handled;
fixture writer task203-ci-fixture lease1 completed33 offline tests and released.
Canonical bootstrap now accepts exact empty0019/0020 via native same-transaction
downgrade before prior fixture inventory; retained evidence still rejects cleanup.
Main is running full portal-data discovery after actual local PG16 head0020 upgrade;
no hosted result is claimed yet. Candidate scan233 files: restricted asset filenames0,
private-key/GitHub-token/Google-key literal patterns0 (not a complete secret guarantee).
Initial staged whitespace gate found0020 SQL literal trailing spaces missed by
unstaged-only checks of formerly untracked files; whitespace-only correction applied.
Excluded local recovery/TASK201/archive/privacy-draft changes remain preserved.
All runtime activation remains off; no real DB/provider/Secret/deployment operation.

## Nonblocking intake source delivery — 2026-10-19

Owner's two requested source connections are complete within the default-off
staging scope: explicit intake_enabled opt-in accepts intent without human review,
fresh proof revokes sessions and blocks access while review is pending, then one
transaction materializes the original UUID/receipt/dates into the existing immutable
job/sealed plan. Materialization never resets30/180days, rewrites scope or itself
dispatches a provider. Existing API response shapes are unchanged; normal bootstrap
and native release are NOT enabled.

Candidate0020 is additive: private intake/attempt tables, exact revision admission,
cross-kind/old-writer collision fences, deferred atomic materialization, original
operator ACL/owner and scope-bound recovery preserved. Any acknowledged intake
refuses downgrade; rollback cannot reopen old unguarded writers. Historical0014–19
migration bodies remain unchanged. No staging/production migration was executed.

Actually run by Main with Python3.10.11 / existing local PostgreSQL16.4:

- Final27 PG tests PASS8.346s:18 fresh intake scenarios,6 distinct-role authority
  compatibility,1 fresh-process metadata,2 historical30/180 receipt boundaries.
  Command: unittest tests.portal_data.test_erasure_intake.IntakePostgresTests
  tests.portal_data.test_erasure_0020_compatibility
  tests.portal_data.test_erasure_ledger.ErasureMetadataPostgresTests plus the two
  approved_receipt tests in test_erasure_request/test_erasure_restricted_request.
- unittest tests.portal_data.test_erasure_0019_execution_compatibility:168 PASS,
  90.348s (mixed offline/actualPG executions, not168 distinct product scenarios).
- Offline rebuilt sdist installed into an isolated target, then unittest discover:
  shared_lib/tests428, Mobile113, Portal267, LINE26, notify11, broadcast28 PASS.
  No dependency downloads or global install; expected failure-path logs are not
  failed tests. Python Google SDK support/deprecated installer warnings remain.
- Migration-readiness static / Mobile readiness / admin-count suites26 PASS.
- Main repository_quality check:48 Python paths PASS; git diff --check PASS.
- Fresh schema upgrade→alembic.check→empty downgrade smoke PASS; final current
  metadata test also PASS. All generated fresh databases were fixture-owned.
  Final catalog check found0 generated databases; disposable package-install
  directory removed. Existing test base remains0015 with its volume preserved;
  the previously stopped Docker container was returned to stopped state.

Failures retained: direct old Person-job insertion could overlap pending intake
after mapping (actual RED); fixed both SQL directions, same regression GREEN.
Main's first authority fixture gave SELECT only, insufficient for SHARE lock;
corrected trusted schema ownership, not runtime/operator grants. Last bootstrap
fixture initially had wrong DB authority mode; corrected to persistent while
retaining exact bootstrap rejection assertion. Final27 supersedes those failed
runs, not hides them. Receipt-truncation finding was erroneous and withdrawn:
original INSERT already preserved180days; min(due,receipt) safety check retained.

Writer task203-intake-writer lease1 completed active notice/exact27-path packet;
Main received, verified and released. Independent task203-intake-review lease1
ACCEPT received/handled/released after cross-kind correction; reviewer static only,
Main supplied actual PG evidence including final bootstrap negative.

New writer files2145 lines (1085 source/schema,1060 tests); Main additionally added
the small0020 compatibility test. This is not another53k-line rewrite; existing
uncommitted work remains preserved. No commit/push/PR/CI/deploy/cloud/provider/
Secret/real-account mutation or new fees. Local Docker/test DB was started solely
for fictional tests; no image download. No full PostgreSQL15/16 matrix or native
device revalidation is claimed.

Remaining engineering limits: requested pending identity remap fails closed and
keeps receipt status, not automatic rebind; non-Apple pending fulfillment remains
unsupported by the existing pending executor. Controlled unfinished180day extension,
retention/purge enforcement, real provider/custody/roles and runtime activation
remain outside this bounded source acceptance. Cancel-first race direction was
tested, not all possible interleavings.

Historical authentication checkpoint (resolved; active integration continues): GitHub CLI API read returned authentication required.
Hosted CI quota/cost and authenticated delivery cannot yet be verified. No CI or
billable fallback was started. Complete the visible standard login only:
`gh auth login --hostname github.com --web --git-protocol https`.
Do not supply PAT/password in chat or use --insecure-storage; cancel if secure
credential storage is unavailable. This is an authentication action, not renewed
policy/budget approval. Incremental fee allowance remains0.

## Earlier initial-policy checkpoint — 2026-10-19 (superseded above)

Owner approved TASK203-WIRE-01 except incremental fees: allowance zero. Prefer
existing resources and verified quotas; unknown/new charges stop only that
operation, not source/offline work. Historical USD20+USD5/month proposal is rejected.

Added explicit ErasurePlanPolicy.initial_request: aware UTC, policy20261019,
request+30day fulfillment and +180day initial receipt/evidence. No runtime enablement,
automatic purge or receipt extension. RED missing factory reproduced; GREEN43
service/composition/components tests. Rebuilt sdist, installed offline in isolated
target: same43 and Mobile113 PASS. Owned two Python files quality PASS. Independent
task203-wire-policy-review lease1 ACCEPT received/handled and released.

Packaging initially failed because sandbox TEMP changes per command, then legacy
setuptools rejects braces in sandbox paths. Rebuilt/installed in one workspace
temporary directory with task-scoped TEMP/TMP; no dependency download or global
environment change. Initial failed import runs are not passing evidence.

Correction after complete SQL-path review: both request paths INSERT the original
receipt deadline; min(due,receipt) only bounds the request transaction, not stored
receipt validity. Prior180day truncation finding withdrawn by Main and advisor;
retain that safety check. Add actual PG30/180 boundary regression rather than fix
a nonexistent storage bug. Current request requires complete human review before
job creation. Read-only design recommends dedicated intake with same UUID/receipt,
fresh proof/access block, then atomic materialization of immutable job/plan after
review; never empty reviews, overwritten scope or forced reapplication. This is
not implemented/schema-approved evidence. No cloud/DB/provider/Secret/billing/Git
mutation or deployment; normal runtime remains default-off.

## Historical Owner decision proposal — 2026-10-16 (superseded above)

Owner requested one consolidated proposal, not execution. Existing
[delivery plan](../../planning/APPLE_ONBOARDING_DELIVERY.md) now contains
TASK203-WIRE-01: staging-only target, all-provider deletion/fresh proof, nonblocking
intake and authorized review,30day SLO/180day receipt with controlled continuity,
conditional evidence cleanup, bounded custody/role/key changes, necessary encrypted
staging migration backup/restore and incremental USD20+USD5/month proposed budget.
Corrected prior inference: Editor was observed on production project; existing GCP
staging must be checked/reused before conditional new custody project. No live IAM
or SKU/cost estimate, new resource, backup, data/Secret/provider/Git mutation here.
Independent review requested clarification on150day cutoff/180day unfinished-query
continuity and backup-key isolation; all corrected, final document ACCEPT received
and lease released. Diff check PASS. Source tests were not rerun for this proposal.
Owner approval, technical feasibility and live acceptance are distinct; HANDOFF
now awaiting_owner_approval. No new task/branch/controller or implementation started.

## Current result — 2026-10-16

Source implementation has local evidence; TASK203 is NOT deployed or live-complete.
The latest continuation made no Git/cloud/IAM/real-DB/provider/store mutation.
Normal Mobile bootstrap does not inject the optional erasure service; Flutter
entry remains explicit injection and guard examples remain false.

[Task/scope](../tasks/TASK-203.md) is current; [review](../reviews/TASK-203.md) records
bounded acceptance. Historical evidence and packets are preserved in
the local-only `docs/coordination/archive/task203-pre-consolidation-20261016/`
snapshot, which is not part of this published source delivery.
Older counts are historical checkpoints, not cumulative test totals.

## Current App single-entry convergence — 2026-10-16

Removed parallel root erasureFlow injection from BasicBootstrapApp/BasicHome and
Support UI. Root only accepts AccountErasureEntryOptions; support uses one builder,
captured once at tap. Removed obsolete dual-injection guard, not currentness,
session/epoch/generation checks or owner disposal. FlowPage is still directly
testable through a standalone explicit builder. Default has no enabled erasure entry.
Updated owner comment/README to describe the same path, without owner logic edits.

Main captured six complete pre-edit file texts: LCS comparison29added/71removed,
net42fewer lines, including product source29fewer lines. This is relative to this
continuation, not HEAD or a reduction of the entire53k-line accumulated package.
Baseline three suites27PASS; after26PASS. The only removed case was impossible
dual-root-injection construction; two unauthenticated onboarding cases now exercise
EntryPage without owner/request/store mutation. Actual root purge, login switch,
dispose, receipt retention, signed-out restart/unknown/no-replay/offline tests remain.
All existing account_erasure suites129PASS; focused Flutter analyze7items no issues.
Dart format6 and final diff check PASS. Independent six-file review ACCEPT,
completion handled and lease released. No process/agent remains active.

No backend/native SDK/proof contract/migration/provider/deployment activation.
GoogleLoginPort has no nonce argument and is deliberately not substituted for fresh
proof. Normal Mobile bootstrap still omits account_erasure. Trusted review/policy
sources, concrete custody/keys/roles and approved deadlines remain prerequisites;
do not insert fictional defaults just to claim end-to-end readiness. The previous
test-isolation experiment is not expanded.

## Current test-isolation pilot — 2026-10-16

Only candidate composition's existing nine HTTP/restart scenarios now use one
fresh0019 template plus a separate generated database per case. Original test IDs
and assertions remain inherited unchanged. Two fixture hooks preserve original0018
setup; no runtime/shared/migration changes. Other historical fixtures still use
their guarded rewind. No broader replacement or safety-check deletion is claimed.

FreshErasureDatabases only accepts the existing local base URL with loopback and
empty query; CREATE names are internally generated. DROP requires acknowledged
creation, owned engine identity, current DB owner and zero active connections.
No base DROP, FORCE, disconnect, unknown-create cleanup or automatic retry.
Failures preserve primary/secondary information and class cleanup fails explicitly.
It is a test-only fixture, not an operator or real-data deletion tool.

Baseline: first direct run had9shared-fixture setup errors; existing foundation
initialization restored the fixture (setup+cases10PASS7.597s). Repeated old
candidate9PASS6.643s; original0018 after hooks9PASS6.491s. New isolated0019
9PASS6.093s even with shared base left at0013. Base revision remained0013 and
generated DB count remained0 before/after. One timing sample is not a benchmark
or proof of stable speedup. Main offline17PASS0.057s; quality4/diffPASS.

Independent four-file static review ACCEPT, including unchanged commit/restart/
provider-unknown assertions; actual PG results are Main evidence. Full candidate
module regression166PASS95.191s. All writer/reviewer leases accepted/released;
no processes remain running. This pilot adds helper174lines/tests267lines
plus wiring: it does NOT reduce source volume or retire the old1493line test
harness+tests. Expand only if measured isolation benefits justify the added surface.
No hosted/full portal-data suite or device/runtime activation in this pilot.

## Latest source changes and evidence

- Exact0019 ordinary request/verification/execution admission in11modules/13points;
  preserve proof/generation/RLS/replay/survivor and commit-before-I/O predicates.
  Candidate compatibility suite163PASS105.417s:112actualPG+51offline.
- Persistent authority/event/Mobile readiness accept exact0019, not all15-18.
  Authority4actualPGPASS0.631s; suspended fresh receipt recovery1PGPASS0.273s.
- Last-admin executor requires an already locked job plus exact generation/scope;
  only count==0 consults native durable suspension authority on the same connection.
  No DTO bypass/promotion/resume. Dedicated9PASS4.577s includes one committed
  full fake-provider Person purge and8offline tests.
- Management suspension race:4PASS0.502s, including real PG rollback/commit rounds.
  Dedicated race/lastadmin55434 tmpfs containers were identity/mount checked and
  removed after tests; only fictional ephemeral data was removed. Original55433
  container retained. No real operation history was deleted.
- Strict PORTAL_DATA_ERASURE_CHECKS_ENABLED: missing/exactfalse stays off;
  exacttrue propagates consistently, invalid configuration fails closed.
  Portal rejects PhaseC mismatch/demo fallback; Mobile is independent of PhaseC.
  New tests cover both repositories and three nested Portal constructions.
  This flag neither injects erasure service nor enables fulfillment/API/UI.

Main final local verification:
- Known foundation setup plus full portal-data discovery:1073 executions325.701s,
  OK(skipped2). The two fresh-DB scenarios separately ran as above.
- Offline sdist rebuilt/installed in isolated temporary target; installed suites:
  shared419, Mobile113, Web267, LINE26, notify11, broadcast28, all PASS.
- Owned Python quality checks and git diff --check passed.
- Four example-template keys checked textually for single quoted-false entries;
  PyYAML unavailable, so no YAML-parser validation claimed.
- No final hosted CI, Flutter/native-device, live provider, real DB role or deployment
  verification. Tests use fake provider/policy/custody ports, not actual services.
- Runtime source and new service tests independently accepted; earlier claims released.

## Read-only external inventory — not provisioning authority

Supabase authenticated; exact ntubtob-mobile-staging project
nmjfnhalsabszpfvjale is Healthy, Free/NANO, ap-southeast-1.
Dashboard says No backups; its No migrations badge does not prove Alembic state.
Owner attested no manual exports. Provider-internal retention remains unknown.
No SQL/records/connection strings/keys accessed.

GCP authenticated on ntubtob-schedule-405614. Storage list shows15buckets,
none a dedicated erasure suppression store; no object contents accessed.
IAM Allow visibly grants legacy App Engine default service account project Editor.
Google-provided grants were not included, so no complete effective-IAM claim.
Bucket-local grants alone cannot prove isolation from project-level authority.
Do not silently remove old roles or provision a new project. An isolated custody
project is a proposal only; exact IAM, costs and resource approvals remain unresolved.

## Consolidation audit and disposition

Baseline whole dirty tree:231files;53,895 additions/341deletions, including untracked.
By path: tests32,911; runtime/config13,562; docs6,071; migrations1,351 added lines.
This includes preexisting TASK201/SSD changes; no per-turn ownership/size claim.
New backend39modules/9,922lines; Flutter8modules/2,129lines.
Historical TASK203 task/report/review4,602lines plus HANDOFF339lines are archived.
Archival preserves total evidence and does not reduce whole-repository line count.

Keep security/data boundaries and supported deletion scenarios. Defer new cloud
and general recovery expansion. Separate unrelated recovery/closeout integration.
Proof wrappers already reuse framing; AST check found no exact same function AST
of at least16lines among untracked Python files (not proof of zero conceptual duplication).
Candidate revision suite reuses16PG/4unit classes; repeated executions test distinct
revision contexts. Removing them blindly would remove coverage, not just duplication.

No runtime or test-code reduction in consolidation. Migration/harness restructuring
requires a behavior-equivalence proposal first; do not rewrite undeployed-looking
migrations without establishing all environments and downstream dependencies.

## Consolidation verification

Main verified all four archive files equal their complete pre-edit LF-normalized
in-memory snapshots (not just line counts). SHA256: task1cca1b0e79683f0efe690a4c221db9f794d8f57cfbf0f0db36adf846cdc8c0df;
report b06a3007d9ab1b739e31e6d33f3855118583a0c6595924b40dbbc8d97a2848c3;
review95679953b33744c236bd98e11c29c2832067ca1c52b4f681d83536b79ad63af3;
handoff0d00930dcbb3d2e8ebdfa92ecb6222b76ae6898a868b4816197f1c57f3bb7436.
Four active documents initially reduced from4,941 to266lines; later review/evidence
notes may adjust this. Fourteen relative links in current Markdown/INDEX resolved.
git diff --check passed. Independent consolidation review ACCEPT, received and
released; retention clarification included. No new full suite needed for
documentation-only changes; earlier source tests were not rerun or committed.

## Next test restructuring: equivalence boundary, not deletion authorization

Historical matrix must retain real0014-0018 upgrade/retained-downgrade, RLS/ACL,
unknown/multihead refusal and evidence-preserving failure cases. Current0019
behavior must retain linked/pending request, fresh proof, restricted request,
receipt ownership/recovery, cancellation, provider unknown/no-redispatch, scoped
Person/shared-content cleanup, suspension race and exact last-admin authority.
Provider-dispatch evidence must use independent committed connections, never
replacement savepoints. Candidate compatibility inherits16PG/4unit classes;
some repetitions deliberately prove different revision behavior.

The existing composition integration already covers nine HTTP/restart/failure
scenarios and should be extended into real composition acceptance, not replaced
with another parallel generic controller. These are fake-provider/custody tests.
Before replacing historical fixture rewind, prototype fresh per-group database
isolation and compare collected cases/results. Keep old safety checks until the
replacement proves equivalent. No speculative test deletions or runtime savings
are claimed by this consolidation.
