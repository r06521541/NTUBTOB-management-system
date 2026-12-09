# TASK-203: Apple onboarding and account lifecycle

## PR271 convergence — 2026-12-09

Owner approved squash-merging PR271 into main as default-off source. The
2026-11-19 checkpoint below is superseded on one point: the approved UI commit
6eedf183 was merged with bc704c49 as PR head 9ed6dd94f72318e9d3643db8d6eca44d19cf703f
(conflicts resolved; native auth dependencies kept, flutter_localizations added),
and hosted run 44457035594 passed 16/16. The merge does not apply migrations
0020-0024, deploy, or enable any flag. Staging custody, dedicated provider test
identity, provider adapters and device/deploy acceptance continue on a new branch.

## iOS release integration checkpoint — 2026-11-19

Owner approved staging custody rollout up to USD5 one-off and USD1/month.
Measure expected cost before provisioning; stop the affected operation if costs
cannot be bounded within approval. Existing live-operation and isolation limits apply.
Remote UI incubator tip 5389def44c5c671e00dfa2eb3a522f71d6b70e5b is a reversible
MemberActionHome spike; the Owner-accepted UI revision is unconfirmed. Dry merge
against PR271 HEAD bc704c492c0363197450f57f5c839206c8360185 found conflicts in
pubspec.lock and production_demo_test.dart. Preserve the release branch's native
auth dependencies and retain both test intents when resolving the confirmed UI
revision. No merge or cloud provisioning was performed.

## Activation readiness continuation — 2026-10-24

Current Owner gate after source checkpoint: exactbc704c492c0363197450f57f5c839206c8360185
hosted40067351434 SUCCESS16/16; Flutter584PASS/analyzeclean/native fake AAB and
unsigned iOS PASS, PG15/16 PASS. Local fullPG16 priorPython1216runOK/skipped2.
No active delegates. SamePR271 stays Draft; not activation/wholeTASK completion.
Existing fee allowance0 still blocks unverified nonzero custody/storage/keys;
official component estimate/proposed USD5 oneoff+USD1/month is report only, NOT
authority. Need dedicated nonproduction provider identity before real consent/
revocation. Operator/provider adapters and live custody/restore/deploy/device
acceptance remain; next composition must bind confirmed resources/identity.
No production/cloud/provider/Secret/realaccount writes or new costs performed.

Exact28e8ead4115f25766f810d000ce928b926935d74 hosted40066777010 Android
format/analyze PASS; Flutter582PASS/2FAIL, both the same stale literal in
test/account_erasure_composition_test.dart:93. Main changes only expected wording
to the new explicit not-whole-completed message, no product behavior/guard change.
Review packet same task/branch; base=head=28e8ead4115f25766f810d000ce928b926935d74;
actor_id=/root/privacy_foundation; role=advisor; claim_id=task203-runtime-correction-review;
lease_version=6; owned_paths=none; write=read-only; report_to=/root;
scope=single composition-test literal versus existing status message/assertions.
No file/Git/DB/network/native/Secret/cloud/provider/fee actions. Mandatory ACK,
proactive verdict/tests/limits then freeze. Prior lease5 already released.
Lease6 ACCEPT received/handled/released; lost-response false/true parameter cases
(not two providers) retain all original secret/no-double-verify/not-completed checks.
No active delegated claims remain. Main must observe current fullPG/hosted gates
and then corrected one-line exact candidate; do not retry the unchanged failure.

Runtime correction reviewer lease5 ACCEPT received/handled/released. No active
delegates remain. Main owns frozen integration, full localhost55438 PG session63458
and next exact hosted candidate on samePR271. This is not activation acceptance;
zero-fee/custody/provider/Owner-device boundaries remain unchanged.

Provider-phase writer lease4 and compatibility writer lease4 completions received,
handled and released; reviewer task203-provider-phase-review lease4 ACCEPT received,
handled and released. Main verified frozen18 realPG PASS10.508s after3 genuine RED;
37Python quality PASS. Original failed fixture attempts remain report evidence,
not product regressions or authority to weaken native history preservation.

New bounded review packet task=TASK-203; same branch/base/head=d64ebcfbeba81bf18e6a966483435e16cf7e7318;
actor_id=/root/privacy_foundation; role=advisor;
claim_id=task203-runtime-correction-review; lease_version=5; owned_paths=none;
write=read-only; report_to=/root; scope=Main's three Dart dirty paths only:
lib/account_erasure_runtime.dart constructor tearoff, lib/account_erasure_status.dart
online wording and test/account_erasure_status_test.dart under clients/flutter_app.
Check no misleading full-completion claim or public receipt contract change;
no new implementation/native/DB/network/Git/Secret/cloud/fee actions. Mandatory
ACK/heartbeat/blockers/proactive verdict+limits then freeze. Native evidence is CI.

Current checkpoint: exactd64 hosted40065730871 completed FAILURE: PG15/16 and
services PASS; Android analyze/iOS unsigned fail on Client constructor tearoff.
Main fixes to http.Client.new; not yet claimed hosted PASS. First0024 PG fixture
run3/errors3 correctly hit native downgrade refusal after committed new phase
history. Retain localhost55435 unchanged; do not weaken guards or disable triggers.
Writer lease4 corrects new tests with existing FreshErasureDatabases owned clones;
new localhost55438 fictional container is Main verification only. Compatibility
writer27paths completion received/frozen; Main final verification pending.

Review packet task=TASK-203; branch=codex/account-erasure-activation-readiness;
base=head=d64ebcfbeba81bf18e6a966483435e16cf7e7318;
actor_id=/root/privacy_foundation; role=advisor;
claim_id=task203-provider-phase-review; lease_version=4; owned_paths=none;
write=read-only; report_to=/root; scope=independent source review of0024 exact-only
phase separation and six backend modules/pure retention, plus exact24 compatibility;
challenge mutation/dispatch fences, provider unknown never success, full completion,
plan retention/nonprovider closure, upgrade/downgrade/ACL/RLS and post-online scope.
Writer still fixes test isolation and two announced conservative SQL cases; do not
accept moving snapshot, report findings then wait for Main final frozen hashes.
Stop file/Git/DB/network/cloud/Secret/provider/fee mutation; no actual Flutter.
Mandatory received/executing, heartbeat/blockers, proactive verdict/tests/limits
and exact current SHA/dirty paths; Main retains acceptance and real PG testing.

Phase separation design received/handled/released at immutable
d64ebcfbeba81bf18e6a966483435e16cf7e7318. Main accepts already-approved policy:
online completion means verified local cleanup, not third-party revocation;
unresolved provider must not keep local account indefinitely or become success.
Migration proposal0024: additive function/constraint semantics only, no new target
table/status/long-term credential collection. Exact24-only new behavior; old schema
keeps previous guarded policy. No backfill to success. Upgrade refuses historical
completed rows lacking real provider closure. Downgrade refuses unresolved new
online/provider histories/post-online events/other incompatible used semantics;
empty/unused reverses exact function bodies/markers without discarding evidence.
Original23 retention completion/180 cleanup stays fail-closed; provider stage only
proven revoked, never missing/manual/unknown as success. Online+30 raw plan purge
may proceed once all nonprovider work/custody proved, preserving minimal outcomes.

Five-line checkpoint: goal=local/provider/backup phases without new workflow;
core=0024, fixed finalizers/provider event+reconcile/plan purge/pure retention;
invariants=nonprovider exact workset+restore proof, no post-online new dispatch or
target resurrection, no missing-to-success/automatic retry/permanent raw plan;
tests=RED then real PG mixed/unknown/late evidence/30purge/no full-completion,
ACL/RLS/rollback/old schema; blocker=no new Owner decision for approved semantics.

Writer packet task=TASK-203; branch=codex/account-erasure-activation-readiness;
base=head=d64ebcfbeba81bf18e6a966483435e16cf7e7318;
actor_id=/root/account_backend; role=codex-writer;
claim_id=task203-provider-phase-implementation; lease_version=4; report_to=/root;
write=allowed; owned_paths=migrations/versions/0024_erasure_provider_phases.py,
shared_lib/shared_module/portal_data/{erasure_fulfillment.py,
erasure_person_fulfillment.py,erasure_provider_execution.py,
erasure_provider_reconciliation.py,erasure_plan_store.py},
shared_lib/shared_module/portal_data/erasure_retention.py, shared_lib/tests/test_erasure_retention.py,
tests/portal_data/test_erasure_provider_phases.py plus existing focused
test_erasure_provider_reconciliation.py/test_erasure_retention.py (confirm names).
Scope exact minimal above, include24 compatibility within owned modules. No edits
old migrations/other paths; no actual DB/network/Secret/Git/cloud/fee actions.
Main owns actual PG/independent review. Mandatory ACK/heartbeat/blocker/proactive
dirty/tests/limits/external then freeze. Stop on unknown existing semantics needing
broader change; do not silently widen dispatch/reconcile capability.

Compatibility writer packet same task/branch/base/head/mandatory protocol:
actor_id=/root/erasure_scope_review; role=codex-writer;
claim_id=task203-schema24-compat; lease_version=4; write=allowed; report_to=/root;
owned_paths=existing exact23 compatibility readers/tools/readiness/current-head
assertions/native harness EXCEPT all provider-phase writer paths above; append24,
preserve historical23 fixtures and fail-closed native downgrade. No new migration/
phase predicate edits/DB/network/Secret/Git/cloud/fees. Main integrates exact24.

Active advisor packet: task=TASK-203; branch=codex/account-erasure-activation-readiness;
base=head=fc70f9b6395aa4c729888619698ba74b418bc2bd;
actor_id=/root/account_backend; role=advisor;
claim_id=task203-online-provider-phase-design; lease_version=3; owned_paths=none;
write=read-only; report_to=/root; scope=minimal already-approved online/provider
phase separation using existing item/reconcile fences, online+30 raw plan cleanup
and minimal post-online proof; propose additive schema compatibility/backfill/
rollback before coding if needed, no new general workflow or permanent target
tombstone. Stop on file/DB/network/cloud/Secret/Git mutation/cost. Mandatory
ACK/heartbeat/blocker/proactive concrete design+limits then freeze.

App review packet record: /root/privacy_foundation advisor
task203-app-runtime-review lease3 same branch/base/head, ownednone/read-only,
report_to=/root; scope current seven App runtime delta, not old own Google port.
No Windows Flutter/DB/network/Secret/cloud/Git/file mutation/cost; mandatory
ACK/heartbeat/blocker/proactive verdict then freeze. Main recorded this task entry
after dispatch/completion (late, not falsely preexisting). Source-only ACCEPT and
seven LF hashes received; Main independently reviewed writer corrections and
accepts source, not native/live behavior. Lease completed/released. Future packets
must be persisted before transport. Backend independent21PASS ACCEPT received/
released,8paths Main-owned. Native advisor findings/Person narrow ACCEPT received/
released; full Person27PG PASS50.797s after realRED. Main added real intake-only
factory3provider PG1PASS1.252s, no jobs/plans/provider-execution created. App seven
files safely formatted in official offline Dart container; hosted proof pending.
Exactfc70 run40064866377 SUCCESS/all16, not proof of these newer dirty changes.

Latest leases: backend task203-real-intake-bootstrap lease2 complete received/
frozen/released;8paths now Main-owned. Advisor /root/privacy_foundation
task203-intake-bootstrap-review lease2, same fc70 branch/base/head, ownednone/
read-only/report_to=/root reviews those8 paths; mandatory ACK/heartbeat/blocker/
proactive verdict then freeze, no DB/network/Secret/Git/file mutation/cost.
App writer task203-real-app-erasure-composition lease2 REQUEST_CHANGES received;
lease3 now owns original4 plus account_erasure_owner.dart,
account_erasure_provider.dart and test/account_erasure_provider_test.dart.
Correct native-auth lifecycle return race without weakening offline/currentness:
explicit optional post-authorization bounded reachability refresh, then recheck;
no second login. New opaque Basic root key on config/platform/store replacement,
not connectivity changes. Add pause/resume/native-return/stale/failure tests and
braces/analyzer self-review. Existing mandatory packet and no external ops remain.

Main provider-finalization correction scope: only erasure_person_fulfillment.py
and its PG test. Root target=non-Apple cannot use missing Apple credential rows as
provider completion; invariant missing/unknown !=success; actual RED1FAIL3.790s
returned confirmed/online_completed. Apple-only absence condition and fictional
LINE succeeded baseline replace that shortcut; new negative case stays missing.
Native advisor independently source ACCEPT, no writes; full Person suite running
on isolated55435. No true provider/result/schema mutation or policy change.

Advisor packet: task=TASK-203; branch=codex/account-erasure-activation-readiness;
base=head=fc70f9b6395aa4c729888619698ba74b418bc2bd;
actor_id=/root/native_setup_review; role=advisor;
claim_id=task203-provider-closure-scope; lease_version=1; owned_paths=none;
write=read-only; report_to=/root; scope=existing provider gate/native-token source
and primary public Google/LINE/Apple docs only. Determine minimum actual revocation
versus account-data deletion path, not assume new refresh-token custody necessary;
no missing/unknown-to-success or Owner-policy relaxation. Public web read allowed;
stop_conditions=file/DB/real-provider/Secret/Git mutation/cost or scope expansion.
Mandatory ACK/heartbeat/blocker/proactive conclusions+primary links+limits then
freeze; not legal/compliance or live acceptance. Main independently evaluates.

Parallel writer packet: task=TASK-203; branch=codex/account-erasure-activation-readiness;
base=head=fc70f9b6395aa4c729888619698ba74b418bc2bd;
actor_id=/root/erasure_app_adapter; role=codex-writer;
claim_id=task203-real-app-erasure-composition; lease_version=2; report_to=/root;
write=allowed; owned_paths=clients/flutter_app/lib/main.dart,account_erasure_entry.dart,
account_erasure_runtime.dart and test/account_erasure_runtime_test.dart. Scope
default-off actual real roots with existing root-owned owner/store/session, explicit
fresh Google port and stable entry options. Strict staging-only compile flag;
disabled no ports/storage/probe. No new dependency. Fixed public /health read-only
credential-free bounded/no-redirect/small-body reachability probe, initially false,
pause false/resume recheck; not service readiness. Optional entry retry callback,
no background timers/auto owner/installation-as-authorization. Preserve lifetime,
offline/provider gates; no SDK/global-policy bypass. Fake HTTP/lifecycle tests;
Main isolated formatter/hosted proof, no Windows Flutter under WDAC. Mandatory
ACK/heartbeat10–15min/immediate blockers/proactive completion then freeze.
stop_conditions=outside paths, unsafe contract, real DB/network/cloud/Secret/Git
mutation or costs. Main independently accepts; backend packet below is disjoint.

Current writer packet (supersedes released compat lease1): task=TASK-203;
branch=codex/account-erasure-activation-readiness;
base=head=fc70f9b6395aa4c729888619698ba74b418bc2bd;
actor_id=/root/account_backend; role=codex-writer;
claim_id=task203-real-intake-bootstrap; lease_version=2; report_to=/root;
write=allowed; owned_paths=apps/mobile_api/bootstrap.py,erasure_runtime.py,
tests/test_erasure_bootstrap.py,tests/test_erasure_runtime.py under that service,
its .env_example.yaml/README.md, shared_lib/shared_module/portal_data/erasure_components.py
and its exact existing shared test. Scope actual default-off bootstrap intake/
receipt/fresh-proof injection, sharing existing purpose-specific service assembly
and initial policy. No executor/materializer dispatch or request-time human review.
Explicit intake flag true requires erasure guards, valid Apple lifecycle, precise
three-provider audiences/nonce verifiers and distinct purpose keys; absent/false
preserves normal behavior/no new configuration IO. Invalid input fixed diagnostics,
no value output. Source seam is NOT standalone rollout approval: full guards,
custody/retention/operator/preflight remain prerequisites. Existing mandatory ACK,
10–15min heartbeat, immediate blocker, proactive completion then freeze apply.
stop_conditions=outside owned paths, true credentials, DB/network/cloud/Secret/Git
mutation or new costs. Main independently reviews/tests; no other active delegate.

Current assignments: Main=/root on codex/account-erasure-activation-readiness,
base/head6e77e6aa17ea0b8a74e8c40413cbbdf9374a84d7. Minimal-retention-source
lease1 REQUEST_CHANGES received/handled/released. /root/erasure_scope_review now
writer task203-minimal-retention-fix lease2, owns only0023 migration and
test_erasure_evidence_cleanup.py: exact postimages/rowcounts and bidirectional FK
catalogue plus regressions; Main independently accepts. /root/account_backend
writer task203-schema23-compat lease1 owns existing exact22 Python compatibility
readers/executors, Mobile revision readiness/tests, migration readiness/operator
head assertions and current-head PG harness assertions; append23, preserve
historical22 fixtures. No overlap with0023/minimal metadata/cleanup tests.
Both packets require immediate ACK,10–15min heartbeat, immediate blockers and
proactive dirty paths/tests/findings/limits/external-mutation completion to Main,
then freeze. No DB/cloud/network/Secret/Git mutation or costs delegated.
Exact6e77 hosted run40062727377 completed SUCCESS all16 jobs; local1178 OK
skipped2 remains that snapshot only, not uncommitted0023 acceptance.

Advisor /root/erasure_app_adapter claim task203-runtime-closure lease1 uses same
branch/base/head and mandatory packet, read-only owned none, report_to=/root;
bounded scope actual Mobile bootstrap/provider custody/main.dart entry and existing
staging operator gaps only. No external operations/fees; completion then freeze.
Main independently reviewed Google entry four-path delta: explicit fresh Google
port only, captured options/currentness and offline paths preserved; default entry
and ordinary login unchanged. Official cached Dart3.13.0 formatter ran offline on
only four owned files (two test files formatted). No local Flutter runtime proof:
Windows Application Control remains unchanged; next exact hosted gate required.

Minimal-retention-fix lease2 completion received, Main formatted/reviewed and actual
13PG PASS4.918s; FK RED was pending-trigger fixture error, not a product RED.
Main added real suspension+minimization test (initial fixture ordering/time errors
corrected, no invariant relaxed). Full focused14 cleanup plus current-head metadata
=15PG PASS5.799s; Alembic reports no new operations. Recovery metadata4offlinePASS.
Compat writer completion received/frozen/released; 31paths Main-owned;108offline
run70PASS38PGskip,23affectedPASS. Reported metadata8/9column failure corrected by
Main to exactnullable/checkconstraint contract, not ignored. Runtime advisor
completion received/released: actual bootstrap and main entry remain unwired;
Google/LINE revocable custody absent; no actual activation acceptance.
Independent advisor /root/privacy_foundation task203-minimal23-independent-review
lease1, same branch/base/head, ownednone/read-only/report_to=/root, scope0023,
metadata/tests/exact23/harness only; no self-acceptance of its Google writer delta.
Mandatory ACK/heartbeat/blocker/proactive verdict then freeze; no DB/network/
cloud/Secret/Git/file mutation/fees. Main remains responsible for integration.

Independent0023 source ACCEPT received/handled/released: reviewer56offlinePASS,
38AST/diffPASS and LF manifest3cfec2491ea870e0c3c1daf301cc843ef80a97ae1158a499455e19f7c50af725.
No active delegated role remains. Main shared242PASS, quality38PASS, readiness/
harness75runOK skipped13. Fresh55437 full PG is running on frozen candidate;
samePR271 remains Draft, next exact hosted CI required. No live readiness inferred.

Next private minimal-ledger cleanup design packet (not implementation authority
for a different policy): actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-minimal-retention-design; lease_version=1; owned_paths=none;
branch=codex/account-erasure-activation-readiness;
base=head=6e77e6aa17ea0b8a74e8c40413cbbdf9374a84d7; report_to=/root;
read-only scope=small fixed SQL180 cleanup for fully terminal/effect-resolved,
effective-expired, actual-backup-horizon-passed/suppression-verified requests;
exact allowlisted delete permits, no cascade/trigger disabling/general tables;
avoid a new permanent per-target tombstone. Evaluate0019 pointer-preserving
minimization of only job/gen/scope while keeping operation/epoch/suspension and
all management guards, versus defer with explicit exception if not safely within
approved deidentification. No DB/network/Secret/Git/file mutation/fees. ACK,
heartbeat10–15min, blocker immediate, proactively send concrete minimal design,
tests/limits/findings to /root and freeze. Main awaits exact6e77 full/hosted CI;
no overlapping source mutation to that test snapshot.

Minimal-retention design received/handled/released; no active delegates. Fixed0023
may minimize only0019 job/gen/scope+timestamp while retaining operation/epochs/
operator/time and exact management suspension. Ordinary insert/update must never
mint a minimized approval. Exact old approval reader fails closed after linkage
removal. Root/receipt/effective chain, latest fixed backup op, all item+legacy-step
outcomes, sealed-plan absence and restoration quiescence are prerequisites; no
per-job permanent tombstone and no restore/key destruction in SQL cleanup.
Main also confirmed no current runtime sets completed after online_completed;
0023 needs an explicit private verified-retention completion operation before
terminal180 cleanup, not a silent status shortcut. No new Owner policy implied.
Existing6e77 full tests must finish before changing their migration snapshot.

Exact6e77 local full PG completed1178 tests OK skipped2 (1176 passed),532.707s;
new isolated loopback55436 with all four URLs, legacy bootstrap+upgradehead22.
Previous96da1150 result remains historical. Shared rebuilt/installed6e77;
postinstallWeb267/Mobile113/LINE26/notify11/broadcast28 PASS, shared erasure241
PASS, quick43 OK skipped1, compile/quality/diff PASS. Sdist filename scan confirms
retention module and no private input file names; no deploy dist copy.

Main0023 execution checkpoint:
1. Deliver explicit verified-backup completion and terminal180 minimal cleanup,
   never a runtime/fee/backup-absence claim or implicit retention extension.
2. Core new0023, private permits/minimized0019 metadata, exact23 compatibility,
   rollback-only PG fixtures and fixed diagnostics; keep0014–22 immutable.
3. Preserve management suspension/epoch/opactor, originals and unfinished evidence;
   no per-job tombstone, shared-key deletion, CASCADE or general table capability.
4. RED first; exact old/new boundary/ACL/rollback/unknown/lastadmin tests and review;
   then fresh full/hosted. Current6e77 snapshot finished before schema edits.
5. External inventory/restore quiescence is separate actual preflight; no Owner
   intervention needed for this approved deidentification source implementation.

Advisor packet: actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-minimal-retention-source; lease_version=1; owned_paths=none;
branch=codex/account-erasure-activation-readiness;
base=head=6e77e6aa17ea0b8a74e8c40413cbbdf9374a84d7; report_to=/root;
read-only scope=uncommitted0023 migration/minimal-cleanup tests plus subsequent
metadata/exact23 compatibility only. Initial8 actual rollbackPG PASS after RED
missingrevision. Inspect fixed permits/childorder/catalogue/lastadmin minimization,
global non-target irreversible flag, no target tombstone or false absence success.
Cancelled captured plans need exact180+all-backup-verified no-effects path because
0022 online+30 cannot apply to never-online cancellation; this is explicit same
plan permit, never a weaker second path for completed requests. No live/worker/
inventory acceptance. No edits/DB/network/Secret/Git/fees; ACK/heartbeat10–15m,
immediate blockers and proactive findings/verdict/tests/limits to /root then freeze.

Google-root writer completed/frozen packet received; claim released, four paths
now Main-owned for independent review/format/hosted proof. No Dart execution claim.

Writer packet: actor_id=/root/privacy_foundation; role=codex-writer;
claim_id=task203-google-root-port; lease_version=1; task=TASK-203;
branch=codex/account-erasure-activation-readiness;
base=head=6e77e6aa17ea0b8a74e8c40413cbbdf9374a84d7; report_to=/root;
owned_paths=clients/flutter_app/lib/account_erasure_entry.dart,
clients/flutter_app/lib/basic_app.dart,clients/flutter_app/test/account_erasure_entry_test.dart,
clients/flutter_app/test/account_erasure_root_test.dart (confirm exact existing
test names first; if absent report before expanding paths).
Scope=carry explicit optional GoogleFreshAuthorizationPort from trusted erasure
entry options through captured actual root context into existing owner; never
ordinary GoogleLoginPort fallback, global nonce or new login/session. Default
entry null and main release untouched. Preserve currentness/epoch/offline and
ownerFactory controls, no I/O/provider on construction/rebuild. Tests use fakes
for explicit port/default absence/stale owner. No DB/network/native build/Git/
cloud/Secret/fees. Windows Dart is policy-blocked: do not retry or bypass; Main
handles safe formatter/hosted proof. ACK/heartbeat10–15m, blocker immediate,
proactive completion with paths/tests/limits/external mutations then freeze.

Retention execution checkpoint (Main, no delegate ownership):
1. Goal: executable approved30/150/180 eligibility, then private SQL controls;
   this is still source preparation, never proof of live backup inventory.
2. Core: new erasure_retention policy/tests, additive candidate migration only
   after eligibility regressions; do not alter immutable candidate0021.
3. Invariant: unfinished/unknown never purge, no expiry-as-deletion, no automatic
   retry or shared-key destruction; restore copies/key horizon explicitly checked.
4. Tests: RED/GREEN exact boundary/stale/unknown facts, then rollback-only true PG
   for ACL/fence/purge; independent review before final gate.
5. No new policy/fees/runtime grant; real custody inventory and zero-fee check
   remain required before external writes. Preserve unrelated dirty paths.

Pure-policy review task203-retention-policy-review lease1 received/handled ACCEPT,
then released; 13 focused tests PASS, not SQL/custody/global enforcement proof.
Main next owns additive0022 backup-check evidence/global new-start backstop.
Exact private operator records bind request/gen/original receipt + inventory digest;
runtime cannot forge by table INSERT/GUC. A future known horizon is not absence.
New starts check every retained request; existing result/reconcile and receipt/
intake remain usable. No grants or cleanup authority follows from this first seam.

Advisor packet: task=TASK-203; actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-retention-sql-review; lease_version=1; owned_paths=none;
branch=codex/account-erasure-activation-readiness;
base=head=96da843b9f1bdf1452c64dc44f8896d78638f911; report_to=/root;
write=read-only; scope=dirty0022 migration, retention models/PG tests and exact22
revision compatibility changes; global day150 starts including unrelated jobs,
private backup-check record/replay/ACL/RLS, continuity/recovery marker upgrade,
empty-only downgrade. No purge/runtime/live acceptance claimed. Ten rollback-only
PG tests PASS before compatibility expansion, not full-suite evidence. Read only,
no DB/network/secrets/Git mutation/fees. ACK/heartbeat10–15min/blocker immediately,
proactive verdict/findings/tests/limits/paths to /root, then freeze.

SQL day150-only review ACCEPT received/handled/released. Main subsequently adds
private exact one-row sealed-plan purge to uncommitted0022; this addition is NOT
covered by that earlier acceptance. New advisor packet same boundaries/transport:
actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-private-plan-purge-review; lease_version=1; owned_paths=none;
base=head=96da843b9f1bdf1452c64dc44f8896d78638f911; report_to=/root.
Scope=0022 private permit/row-delete guard/purge+replay/empty-only downgrade,
retention models/PG tests and fixed diagnostic mapping in six existing executors.
No shared-key deletion, online status/receipt changes or complete-retention claims.
Only plan SQL source acceptance requested; no DB/network/Secret/Git mutation.

Private-plan-purge ACCEPT received/handled/released;35 focused retention/PG/
current-metadata PASS (last2 strengthened cases included after memoryview assertion
correction). Fixture writer frozen received/handled/released; Main independently
reviewed exact backend-start/zero-session/one-DROP controls and ran51 focused
original race+fresh components/helper+initial retention cases PASS. No delegate
still running. All current changes remain same readiness delivery/PR271.

GCS writer claim task203-gcs-version-cleanup lease1 completed/frozen/released;
independent task203-gcs-purge-review lease1 ACCEPT bounded source received/handled,
then released. Main owns three paths and actual PG validation. No live cleanup claim.
New writer packet: task=TASK-203; actor_id=/root/privacy_foundation;
role=codex-writer; claim_id=task203-ci-fixture-cleanup; lease_version=1;
branch=codex/account-erasure-activation-readiness;
base=head=96da843b9f1bdf1452c64dc44f8896d78638f911; report_to=/root;
owned_paths=tests/portal_data/test_erasure_intake.py,
tests/portal_data/_fresh_erasure_database.py,tests/portal_data/test_fresh_erasure_database.py;
write=allowed; scope=deterministic owned fixture/session/thread cleanup for CI
cancel/materialization race; preserve active-session/drop preflight, no FORCE,
blind retry or timeout-only fix. Offline regression first; no DB/network/Secret/
Git/cloud mutation/fees. ACK immediately, heartbeat10–15min, blocker immediately,
proactive completion with SHA/dirty paths/tests/findings/limits/external mutations
to /root, then freeze. Main serializes actual PG. Other dirty preserved.

First candidate committed/pushed96da843b9f1bdf1452c64dc44f8896d78638f911;
unique Draft PR271 exists only for hosted/native evidence, not ready/merge/enable.
Exact fresh local PG16 CI setup run1150 tests, OK skipped2 (1148 passed); previous
failed rounds remain reported. Continue retention/runtime closure on same branch.
Retention design received/handled/released, no new policy required for approved
30/150/180. Main will own SQL/Python retention; separate bounded GCS adapter writer:
task=TASK-203; actor_id=/root/privacy_foundation; role=codex-writer;
claim_id=task203-gcs-version-cleanup; lease_version=1;
branch=codex/account-erasure-activation-readiness;
base=head=96da843b9f1bdf1452c64dc44f8896d78638f911; report_to=/root;
owned_paths=shared_lib/shared_module/portal_data/erasure_restore_store.py,
shared_lib/tests/test_erasure_restore_store.py,tests/portal_data/test_erasure_restore_store.py;
write=allowed; scope=version-bound read handle plus separate private GCS purge
adapter using exact UUID-derived object and generation precondition. Never add
delete to ordinary custody-writer authority; no arbitrary path/list/overwrite/
implicit retries. Ack only removes exact active version, NOT soft-delete/all
backups/policy completion. Unknown must retain prior facts/read-only next action;
404/412 cannot prove all copies absent. Fictional offline tests only; no real
SDK I/O/network/DB/Secret/Git mutation/fees. Other stop/report rules common packet.
Capture existing behavior before edits, freeze after tests/completion to Main.

Google native source review ACCEPT received/handled/released; historical resolved
SDK9.2.0 evidence TASK-200 report127–135 closes dependency-scope hold, NOT a claim
of current lock/binary. Main formatted six Dart paths using official Linux Dart
3.13.0 isolated no-network container; Windows policy unchanged, no Flutter test claim.
Advisor packet: task=TASK-203; actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-retention-implementation-design; lease_version=1;
branch=codex/account-erasure-activation-readiness;
base=head=8d1f7d46997701021fa3152ba8d143f8ff885ffb; owned_paths=none;
write=read-only; report_to=/root; scope=minimal executable retention design for
approved online+30 private-plan cleanup, day150 unknown-backup irreversible fence,
day180 condition-checked minimal cleanup and pending continuity; exact existing
tables/triggers/ports, additivity/ACL/key/restore invariants, sufficient tests.
Do not invent provider horizon, automatic permanent hold, policy/new framework or
new fees. Stop conditions and transport follow common packet; no DB/network/
secrets/edits/Git mutation. This is design, not implementation or live acceptance.

Google writer task203-google-fresh-proof lease1 received/frozen; Android unused
client finding corrected (new bridge normalizes empty, existing initializer stays).
Main owns formatting/integration now; local Windows Dart execution blocked by
Application Control, not a test result. Source/formatter evidence will be separate.
Advisor packet: task=TASK-203; actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-google-native-review; lease_version=1; owned_paths=none;
branch=codex/account-erasure-activation-readiness;
base=head=8d1f7d46997701021fa3152ba8d143f8ff885ffb;
write=read-only; report_to=/root; scope=writer's12 Google fresh-proof paths above;
nonce/currentness/ordinary login compatibility/native SDK signatures/config and
source-boundary tests. No DB/network/secrets/edits/Git mutation; mandatory transport
and stop conditions as common packet. Native compilation/live proof remain unverified.

Bounded writer packet: TASK-203; actor_id=/root/privacy_foundation;
role=codex-writer; claim_id=task203-google-fresh-proof; lease_version=1;
branch=codex/account-erasure-activation-readiness;
base=8d1f7d46997701021fa3152ba8d143f8ff885ffb; report_to=/root.
Previous pending-provider claim released and accepted; new ownership ONLY
clients/flutter_app/lib/integration.dart, lib/account_erasure_provider.dart,
lib/account_erasure_owner.dart, new lib/google_authorization.dart,
test/account_erasure_provider_test.dart, test/google_authorization_test.dart,
ios/Runner/GoogleAuthorizationBridge.swift, ios/Runner/AppDelegate.swift,
ios/Runner.xcodeproj/project.pbxproj, android/app/src/main/kotlin/tw/org/ntubtob/portal/MainActivity.kt,
new sibling GoogleAuthorizationBridge.kt, android/app/build.gradle.kts.
Goal: per-challenge nonce-bound fresh Google assertion, using official native
SDK request APIs, no global nonce/reinitialize hack, ordinary login unchanged.
Cached google_sign_in7.2.0 supports nonce only at initialization; native iOS6.3.0
and Android7.2.16 plugin sources demonstrate per-request nonce SDK support.
First report exact minimal design/toolchain constraints, then implement if no
unresolved security/design choice. No copying plugin private transport APIs.
Require nonce43 validation, current/online/singleflight, no raw errors/token logs,
strict server assertion verification unchanged, default activation still off.
No provider/cloud/DB/network/Secret/Git mutation or hosted runner; local fake
focused tests/analyze allowed via restored F toolchain. Native build/live proof
are separate evidence, not claimed from mocks. Dependency additions limited to
existing locked native SDK libraries/versions; otherwise stop/report.
Mandatory immediate received/executing, heartbeat10–15min, blocker immediately,
proactive completion with dirty paths/tests/findings/limits/external mutations;
freeze afterward. Main retains all backend, schema, runtime bootstrap work.

task203-continuity-readers lease1 REQUEST_CHANGES received/handled/released:
SQL attempt expiry and domain error mapping corrected, true local PG nine cases
PASS; legacy affected seven modules128 PASS. Format38 owned Python paths PASS.
Same actor new advisor claim task203-continuity-readers-rereview lease1,
same branch/base/read-only boundaries/report-to/ACK/heartbeat as packet below;
scope only0021 SQL deadline helper/attempt patches, reader exception mapping and
new regressions. No live acceptance. Main full isolated PG suite running; do not
run concurrent DB. No provider/cloud/deploy mutation has occurred.

Advisor packet (new claim; prior schema/pending claims released): TASK-203;
actor_id=/root/erasure_scope_review; role=advisor; claim_id=task203-continuity-readers;
lease_version=1; branch=codex/account-erasure-activation-readiness;
base=8d1f7d46997701021fa3152ba8d143f8ff885ffb; owned_paths=none; read-only;
report_to=/root. Review current uncommitted0021 migration/resolver plus receipt,
context/cancellation/verification/recovery/request/intake/plan-store readers and
revision compatibility changes. Return concrete blockers, missing callers and
tests; no acceptance of live readiness. Immediate received/executing, heartbeat
10–15min, blocker immediately, proactive completion with paths/tests/findings/
limits/external mutations. No DB/network/secrets/edits/Git mutation. Main owns
all implementation and may continue separate test fixtures while review runs.

Continuity design received/handled/released. Correction: no existing executor
30-day hard stop was found; prior min(due,evidence) claim is withdrawn. Due remains
the original overdue SLO. Main next owns additive0021 continuity migration/model/
resolver and expiry-reader integration/tests, not writer's six frozen-scope paths.
Compatibility: original receipt/due/evidence fields and sealed snapshot/AAD unchanged;
operator-only exact extension events apply to same UUID across intake materialization.
Old runtimes still expire at original horizon; do not enable continuity until every
reader/executor is compatible. Native downgrade rejects any acknowledged event;
only empty candidate can revert20. No production schema or external role grants.
Key retention/readability and restoration horizon remain actual activation checks,
not proven by the SQL event. No automatic arbitrary window or silent permanent hold.
Design claim task203-continuity-design lease1 received/handled/released.
Advisor packet: task=TASK-203; branch=codex/account-erasure-activation-readiness;
base=head=8d1f7d46997701021fa3152ba8d143f8ff885ffb;
actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-continuity-schema-review; lease_version=1; owned_paths=none;
write=read-only; report_to=/root;
scope=early review0021 migration, continuity Core metadata/resolver and offline tests,
especially private ACL, same-TX root chain, materialization, downgrade/RLS/lastadmin;
stop_conditions=edits/DB/network/secrets/Git mutation. Mandatory ACK/heartbeat/
immediate blocker and proactive completion /root; no live acceptance assumed.
Early REQUEST_CHANGES received: RLS downgrade and regressed SQL clock fixed;
recovery patch now replaces exactly one marker predicate, explicitly not full
installed-function attestation. Before final review add true-PG negative fixtures.
Same advisor claim scope expands to writer's completed six pending-provider paths
for independent source acceptance; writer completion received and frozen, no new
implementation assigned. Main actual PG validation still pending.

Owner explicitly requested deletion be complete/ready to enable before UI redesign,
and to proceed without repeated prompts. Main claim task203-activation-readiness
lease1, /root; branch codex/account-erasure-activation-readiness;
base/head8d1f7d46997701021fa3152ba8d143f8ff885ffb. Prior source PR270 is closed;
this is a new substantial readiness delivery, not a status-only follow-up PR.
Standing WIRE-01 staging permissions and zero incremental fees remain; no final
production activation/public release/real team-account deletion is authorized.

Execution checkpoint:
1. Goal: close verified product/runtime/retention gaps then prove readiness; no UI redesign.
2. Core: erasure components/fulfillment/receipt/retention, Mobile bootstrap/Flutter entry,
   provider proof/revocation adapters, exact staging preflight and tests.
3. Invariant: unchanged public access/guard/proof strength, no duplicate effects,
   no destroyed evidence while backup horizon unknown; preserve unrelated dirty files.
4. Tests: RED first, focused offline + actual isolated PG, independent review before
   full/hosted gates; real staging/device proof required, not replaced by mocks.
5. Stop only for necessary Owner login/consent, new cost/authority, unsafe isolation,
   irreversible unknown effects or policy choice not resolved by existing WIRE-01.

Advisor packet: task=TASK-203; branch=codex/account-erasure-activation-readiness;
base=head=8d1f7d46997701021fa3152ba8d143f8ff885ffb;
actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-activation-gap-review; lease_version=1; owned_paths=none;
write=read-only; report_to=/root; scope=readiness gaps versus current source and
approved WIRE-01; return prioritized concrete missing behavior/paths and necessary
Owner gates, no invented policy or claim of live verification;
stop_conditions=edits/DB/network/secrets/Git mutation. Use mandatory reporting:
immediate received/executing, heartbeat10–15min, blocker immediately, completion
proactively to /root with exact SHA/paths/checks/findings/limits/external mutations.
Main writes/tests; no other delegated claim active.

Gap review received/handled/released2026-10-24: five source/runtime/custody gaps
confirmed, not new Owner gates by themselves. Next two bounded roles, separate paths:

Writer packet: task=TASK-203; branch=codex/account-erasure-activation-readiness;
base=head=8d1f7d46997701021fa3152ba8d143f8ff885ffb;
actor_id=/root/privacy_foundation; role=codex-writer;
claim_id=task203-pending-provider-closure; lease_version=1;
owned_paths=shared_lib/shared_module/portal_data/erasure_composition.py,
shared_lib/shared_module/portal_data/erasure_fulfillment.py,
shared_lib/shared_module/portal_data/erasure_plan_store.py,
shared_lib/tests/test_erasure_composition.py,tests/portal_data/test_erasure_fulfillment.py,
tests/portal_data/test_erasure_plan_store.py;
write=allowed; report_to=/root;
scope=allow exact supported pending Apple/Google/LINE identity through existing
capture/sealed binding/local fulfillment, preserve historical snapshot serialization
and hash domain/Apple behavior; never equate missing Apple credential with nonApple
revocation success. Require reviewed injected provider result; unknown/manual stays
needs_attention. Add RED/GREEN offline and actual-PG-ready fixtures covering supported,
unknown/cross-provider/generation drift/shared-content rejection; no schema/runtime
enablement/provider adapter/private-data change. Main runs actual PG, writer noDB.
stop_conditions=outside owned paths, snapshot wire/hash incompatibility requiring
new version, guard weakening, DB/network/secrets/Git mutation. Mandatory ACK/heartbeat/
blocker/completion to /root; freeze after completion. Root reviews independently.

Advisor packet: task=TASK-203; branch=codex/account-erasure-activation-readiness;
base=head=8d1f7d46997701021fa3152ba8d143f8ff885ffb;
actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-continuity-design; lease_version=1; owned_paths=none;
write=read-only; report_to=/root;
scope=concrete minimal continuity/retention design against current invariants:
original request/due/receipt evidence immutable, no lost unfinished queries at180,
executor currently enforces original deadline, pending intakes/materialized jobs,
cancel/readback/plan/key/retention30/150/180 and independently authorized cleanup.
Recommend exact additive schema/ports and sufficient tests, flag genuine policy
ambiguity; do not implement or invent authorization/new framework.
stop_conditions=edits/DB/network/secrets/Git mutation. Mandatory immediate ACK,
heartbeat10–15min/blocker immediate, proactive final /root with paths/checks/limits.

## Active integration and hosted CI — 2026-10-19

Latest2026-10-20: source integrated via PR270 normal squash merge confirmed
8d1f7d46997701021fa3152ba8d143f8ff885ffb after all checks passed on e26d1edf104ad77aaf328454fbefaaebc45a0292
(run39288894392). Exact merged SHA main run39290862387 completed SUCCESS, all16jobs
green2026-10-20. Main task203-ci-integration lease1 closed; heartbeat task-203-ci
PAUSED, no delegated roles active. This source delivery is complete, not live product
activation; no further product branch or Owner action inferred.
Post-merge notes local until next substantive planning commit, no extra status PR.

Main task203-ci-integration lease1, /root; Owner explicitly resumed integration/CI.
2026-10-20 hosted correction checkpoint: exact655fad1 run39283447532 completed;
iOS/service/quality gates pass; Android formatting and PG15/16 fail.
Goal: restore full selected gates, no runtime change. Core: python-tests portal_data
dependency install, test_ci_workflow_contract regression, account_erasure_adapter_test
formatter-only correction. Invariant: keep full matrix/negative guards/default-off.
Tests: hosted Flask import RED, local format RED, offline workflow contracts and
adapter tests then exact pushed hosted run; no Owner ambiguity or new fee.
Advisor packet: task=TASK-203; branch=codex/task-202-privacy-retention-plan;
base=head=655fad1e7f4b5f4610c450bf6c17716fb910ef85;
actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-hosted-dependency-review; lease_version=1; owned_paths=none;
write=read-only; report_to=/root; scope=workflow/test/formatter-only three-file diff;
stop_conditions=edits/DB/network/secrets/Git mutation. ACK immediately, blockers
immediately, heartbeat10–15min; completion proactively to /root with verdict,
exact SHA/paths/tests/limits/external mutations. Main writes/tests/commits only.
Flutter CI correction checkpoint: full527 tests exposed one deterministic failure
in existing production-demo action scenario after fictional2026 dates elapsed.
Main owns BasicGamesView/MemberActionHome optional clock seam, production_demo.dart
fixed fictional clock and production_demo_test.dart regression only. Real default
continues DateTime.now; no auth/API/cache policy change. Focused reproduction is RED;
full Flutter tests/analyze and independent source review required before delivery.
Advisor packet: task203-flutter-clock-review lease1; actor=/root/erasure_scope_review;
role=advisor; owned_paths=none; report_to=/root; read-only; base=5d3efd0db9cff5209ff5b0fe4ac49e26c1c7c7fd;
scope=three Flutter clock-seam source/test diffs; no mutation/DB/network/secrets.
Immediate ACK, immediate blocker, proactive completion verdict/paths/limits to Main.
2026-10-20 integration correction: Main owns tools/portal_data_phase_c_migration.py,
tests/portal_data/test_postgres_constraints.py and test_persistent_admin_authority.py;
actual head0020 discovery exposed four errors (two share the verifier head literal).
Only update current-head expectations and explicit transactional mock; no artifact
regeneration, guard relaxation or runtime change. Existing failing tests are RED.
Follow-up advisor packet: actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-ci-correction-review; lease_version=1; owned_paths=none;
write=read-only; report_to=/root; base=91420e9bbddb5b70367672081671e68886caed7c;
scope=these three-file fixes; stop_conditions=edits/DB/network/secrets/Git mutation.
ACK immediately; blocker immediately; completion actively to /root with verdict,
paths/tests/limits/external mutations. Main alone runs actual PG tests.
Goal: one reviewed default-off source delivery and hosted evidence, not activation.
Core: accumulated TASK203 app/shared/migration/tests plus existing Python workflow;
exclude TASK201/SSD recovery reports and local Flutter launcher/environment edits.
Invariant: preserve unrelated dirty paths; no secret/public credentials, production,
cloud/provider/signing mutation, deployment or new fees. Exact origin only.
Tests: boundary review before commit; quality/security scan, canonical CI bootstrap
and head-schema compatibility, hosted PG15/16 and affected service/Flutter jobs.
Stop only on new authority/cost, unsafe publication, conflicting remote state or
Owner login/consent; no ceremonial reapproval for reviewed source corrections.
GitHub public repo/standard labels allow ordinary hosted runner use per current
official billing docs; no larger runners, artifact publishing or real signing.

Writer packet: task=TASK-203; branch=codex/task-202-privacy-retention-plan;
base=head=2b8e93e9029ac9be924967696b9be544f377c456;
actor_id=/root/privacy_foundation; role=codex-writer;
claim_id=task203-ci-fixture; lease_version=1;
owned_paths=tests/portal_data/_erasure_ledger_test_harness.py,
tests/portal_data/test_erasure_harness.py,tests/portal_data/test_erasure_fixture_callers.py,
tests/portal_data/_account_deletion_test_harness.py,
tests/portal_data/_persistent_admin_authority_test_harness.py,
tests/portal_data/_event_guest_lifecycle_test_harness.py,
tests/portal_data/_apple_lifecycle_test_harness.py;
write=allowed; report_to=/root;
scope=canonical CI head0020 bootstrap compatibility with old retaining fixtures;
stop_conditions=runtime/migration/workflow/other files, DB/network/secrets/Git mutation.
Main alone runs actual local PG; confirm hypothesis before implementing, TDD.
Latest source review confirmed canonical head0020/0019 dispatch missing from old
fixtures. Native empty-only downgrade to0018 must precede existing exact inventory;
any retained intake/recovery evidence rejects transactionally, no forced cleanup.
Draft PR exception: this unit requires hosted PostgreSQL15/16/Flutter evidence;
create at most one Draft PR after source-boundary review, ready only after gates.

Advisor packet: task=TASK-203; branch=codex/task-202-privacy-retention-plan;
base=head=2b8e93e9029ac9be924967696b9be544f377c456;
actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-publication-review; lease_version=1;
owned_paths=none; write=read-only; report_to=/root;
scope=accumulated TASK203 publication boundary/closure/default-off/CI fixture review;
stop_conditions=edits, DB/network/secrets/Git mutation. Mandatory reporting per
COLLABORATION2; explicit recipient /root, completion must be actively delivered.

Current Owner decision package: [TASK203-WIRE-01](../../planning/APPLE_ONBOARDING_DELIVERY.md).
2026-10-19 Owner approved the package except incremental fees: allowance0, prioritize
existing resources/verified quotas. Unknown/new charges pause only the affected
operation; source/offline integration continues. Earlier proposal-only statements
below are historical and superseded by this exact restriction.
Main decision-package claim task203-wire-decision lease1: existing planning/task/
report/review/HANDOFF documents only; no source, cloud, DB or key changes.
Advisor packet: task=TASK-203; branch=codex/task-202-privacy-retention-plan;
base=head=2b8e93e9029ac9be924967696b9be544f377c456;
actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-wire-decision-review; lease_version=1;
owned_paths=none; write=read-only; report_to=/root;
scope=existing planning decision package, scope/approval/retention/cost/target limits;
stop_conditions=edits, DB, network, secrets, Git mutation.
Decision review completed ACCEPT; Main handled/released lease. Owner subsequently
approved with zero incremental fees as stated above; production exclusions remain.

## Approved no-incremental-cost execution — 2026-10-19

Main claim task203-wire-policy lease1 (/root): existing erasure_composition.py and
shared_lib/tests/test_erasure_composition.py plus task/report/review/HANDOFF/plan.
Checkpoint: implement explicit approved30day fulfillment/180day initial receipt and
evidence deadlines as a pure existing-type factory; preserve UTC/aware validation,
no implicit activation/deletion/authority, no new dependency. Test RED-to-GREEN,
focused composition/components suites and owned quality. No live I/O or fees.
Independent advisor packet: task=TASK-203;
branch=codex/task-202-privacy-retention-plan;
base=head=2b8e93e9029ac9be924967696b9be544f377c456;
actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-wire-policy-review; lease_version=1;
owned_paths=none; write=read-only; report_to=/root;
scope=minimal nonblocking intake design against immutable scope/proof/current schema,
then frozen approved-policy factory/test review; no new queue/controller/platform;
stop_conditions=edits, DB, network, secrets, Git mutation. Main runs all tests.

## Current scope — 2026-10-16 consolidation

### Current continuation — 2026-10-19 nonblocking intake

Main claim task203-intake-integration lease1, /root. Previous policy claim complete.
Goal: accept intent without precompleted human review; retain original receipt,
fresh-proof/session-revocation/access-block boundaries, then atomically freeze the
existing execution scope after review. No empty approval or overwritten scope.
Core paths: existing erasure request/service/components/readers/guard and tests;
one additive0020 intake candidate plus local-only compatibility. All default-off.
Minimum evidence: receipt30/180 durable regression (storage-truncation finding
withdrawn: original INSERT already preserves180days), linked/pending/blocked intake,
proof/replay/cancel/finalize rollback/races, existing executor compatibility,
affected suites and independent review. No fees/cloud/real DB/provider/Secret/Git
mutation. Migration is candidate only; old writers must quiesce for activation;
rollback retains acknowledged intake and must not reenable old unguarded writers.
The candidate is additive: no backfill or rewriting historical jobs/receipts;
readers retain the legacy path when no intake exists. Empty-only downgrade may
remove candidate tables; any acknowledged intake/attempt refuses marker rollback.
Main owns task/report/review/HANDOFF and receipt-policy regression tests.
Main compatibility paths: identity_lifecycle.py, repository.py, Mobile revision
readiness/README/tests, migration-readiness tool/test and current metadata test.
These admit exact0020 only and exclude verified intakes from reachable-admin count;
no historical migration rewrite or broad future-revision acceptance.

Writer packet: task=TASK-203; branch=codex/task-202-privacy-retention-plan;
base=head=2b8e93e9029ac9be924967696b9be544f377c456;
actor_id=/root/account_backend; role=codex-writer;
claim_id=task203-intake-writer; lease_version=1;
owned_paths=shared_lib/shared_module/portal_data/erasure*.py,
migrations/versions/0020_erasure_intake.py,
tests/portal_data/test_erasure_intake*.py,shared_lib/tests/test_erasure_intake*.py;
write=allowed; report_to=/root;
scope=bounded additive nonblocking intake, same receipt/fresh proof/access guard,
atomic reviewed immutable execution-job materialization and existing service wiring;
stop_conditions=external I/O, real DB/provider/secrets, Git mutation, other paths.
Use existing trusted builder/proof/receipt/cancel contracts; do not introduce a
generic queue or alter historical scope hashes/0014-0019 migration bodies.
Main alone runs actual fictional PostgreSQL. Report per COLLABORATION section2.

Advisor packet: task=TASK-203; branch=codex/task-202-privacy-retention-plan;
base=head=2b8e93e9029ac9be924967696b9be544f377c456;
actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-intake-review; lease_version=1;
owned_paths=none; write=read-only; report_to=/root;
scope=early security design challenge then frozen intake/receipt integration review;
stop_conditions=edits, DB/network/secrets/Git mutation. No fee authorization.

Continuation source complete: writer completion/exact27-path packet received and
accepted/released; independent source review ACCEPT received/handled/released.
Main final27 actualPG16, older0019 compatibility168, rebuilt-installed
shared428/Mobile113/Web267/LINE26/notify11/broadcast28, static26, quality48 PASS.
Cross-kind SQL collision corrected RED→GREEN; exact tests/limits are in report.
No new fees/commit/push/CI/deploy/real-account operation. Normal activation off.
Historical checkpoint (superseded by active integration above): Owner interaction was needed only to restore GitHub CLI login for authenticated
delivery/CI quota discovery: visible standard command
`gh auth login --hostname github.com --web --git-protocol https`.
No PAT/password in chat; no --insecure-storage; cancel on unavailable secure store.
This was login/consent, not new policy approval. At that checkpoint no claim remained active except Main
handoff maintenance; no delegated task may silently continue.

Type: delivery; delivery_group: apple-account-lifecycle.
Branch: codex/task-202-privacy-retention-plan.
Base/current HEAD: 2b8e93e9029ac9be924967696b9be544f377c456.
Main: /root; no delegated implementation is active.

Owner requested scope reduction after the uncommitted tree reached53,895 added
and341 deleted lines across231 files. This is the entire accumulated tree, not
one turn or an independently attributable TASK203-only diff. Preserve unrelated
and preexisting changes. Owner approved consolidation, not safety removal.

Current entry points: this task; [report](../reports/TASK-203.md);
[review](../reviews/TASK-203.md); [HANDOFF](../HANDOFF.yaml).
Historical packets/evidence are preserved locally in
`docs/coordination/archive/task203-pre-consolidation-20261016/` (not published in
this source delivery). Current authority and acceptance are fully recorded here.
Archive material is historical evidence, never current role or operation authority.

## Effective decisions and authorization

DEC-112: Apple first login may create a pending identity, not team access; complete
service-account deletion covers pending and linked accounts, not just Apple unlink.
DEC-113: common LINE announcements are separate from personalized notifications;
it is NOT approval of a simplified deletion implementation.
DEC-114: remove attributable personal content; ambiguous/shared text needs bounded,
traceable authorized review, not whole-record deletion or cosmetic UI redaction.
Keep DECISIONS.md as decision authority; do not duplicate its full text here.

Source/offline/fake/disposable-local-PG work is permitted. Runtime activation,
real erasure, provider effects, migrations on real databases, new custody resources,
IAM, Secret payload changes, billing and deployment remain outside this package.
Earlier no-manual-export attestation is retained; it does not prove zero provider
backup retention. No new project architecture has been approved by consolidation.

## Execution checkpoint

1. Outcome: reduce active coordination/context and define one bounded delivery path.
2. Owned paths: this task, report, review, HANDOFF and exact historical archive copies.
3. Invariants: preserve history/authority, all safety behavior and unrelated dirty work.
4. Verification: LF-normalized archive equality, document links, focused review, diff check.
5. Limits: no runtime/migration/test-code deletion; no external writes or new resources.

## Delivery boundary

Required end-to-end acceptance is:
App request -> fresh ownership proof -> durable verified request/access blocking ->
authorized scoped fulfillment -> truthful receipt/result and local cleanup.
Pending and linked identities both need coverage; no email/name auto-merge.
Manual content exceptions must be tracked internally, without making the user
request deletion repeatedly. Unknown outcomes never imply permission to redispatch.

Keep now:
- Fresh proof and generation/session binding; receipt ownership and access fences.
- Scoped Person/Member/legacy/structured cleanup, shared-content preservation.
- Provider commit-before-I/O/idempotency and explicit unknown reconciliation.
- Local storage/cache cleanup and essential negative/concurrency tests.
- Existing restore and last-admin guards until an independently reviewed replacement
  proves equivalent behavior. No automatic admin promotion or management resume.
- Until backup/export horizons are established, do not automatically expire/delete
  suppression evidence. Indefinite retention is not approved; online_completed is
  not overall completion. Unresolved horizons require attention, not silent closure.

Separate/defer:
- Disaster-recovery backup acquisition and general restore operations.
- New isolated GCP custody project provisioning, billing and broad IAM remediation.
- General-purpose administration recovery/resume features.
These are not grounds to bypass already coupled safety prerequisites.

Simplify, subject to equivalence:
- One current status plus exact evidence links, not repeated historical active packets.
- Separate historical migration/retained-downgrade tests from current-head behavior.
- Prefer disposable per-group databases for new fixture design; do not implement
  unsafe schema drops or simply delete existing rewind safety checks.
- Keep a small explicit migration/ACL matrix and the full current-head behavior suite.
  Do not drop different-revision tests merely because their test methods are inherited.
- Preserve proof purpose/key/nonce separation; receipt/recovery proof wrappers already
  reuse underlying implementations and are not a demonstrated duplication target.

Out of this delivery's functional diff:
- SSD recovery/toolchain E-to-F changes and old TASK201 closeout.
Preserve these changes for separate integration; do not revert or commit them here.

## Current evidence versus missing integration

Source reviewed locally: exact0019 intake/execution and authority; durable exact
job/generation/scope-bound last-admin execution; runtime guard plumbing default-off.
Final source evidence and limits are in report/review. No hosted acceptance of this
dirty tree, deployment, native revalidation or real-provider result is established.

Normal Mobile bootstrap does NOT inject account_erasure. Flutter's entry is explicit
injection, not an enabled release feature. Runtime guard flag false is NOT complete
service activation. Components remain prerequisites, not a completed product.

Next engineering acceptance before activation:
1. Define and wire concrete trusted review/policy sources and provider/custody ports.
2. Verify real schema/role separation and coordinated all-writer readiness.
3. Rehearse exact end-to-end flow with fictional accounts and failure injection.
4. Verify device behavior and accurate completion/retention disclosure.
5. Only then propose a bounded live operation/deployment package.

## Scope reduction audit and test disposition

Uncommitted baseline categories: tests32,911 added lines; runtime/config13,562;
docs6,071; migrations1,351. Classification is by path, not cost or necessity.
New backend modules39/9,922 lines; new Flutter modules8/2,129 lines.
TASK203 task/report/review historical text totaled4,602 lines before consolidation.
Archival reduces active context, NOT total repository lines.

No source file has yet been proven safely removable. Candidate0019 compatibility
inherits16 PG and4 unit classes across genuinely different revision settings;
test counts are executions, not counts of independent user scenarios.
Next test-restructure proposal must state preserved scenarios, database isolation,
migration coverage and expected runtime savings before editing harnesses.
Do not collapse six candidate migrations without verifying their deployment/use.

## Claims

Main consolidation claim: task203-scope-consolidation, lease1, /root, main-work.
Write: current four documents plus exact archive copies/INDEX; no source/test edits.
Independent advisor packet:
task=TASK-203; branch=codex/task-202-privacy-retention-plan;
base=head=2b8e93e9029ac9be924967696b9be544f377c456;
actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-consolidation-review; lease_version=1;
owned_paths=none; write=read-only; report_to=/root;
scope=frozen consolidation documents, historical equality and authority/coverage limits;
stop_conditions=edits, DB, network, secrets, Git mutation.
Reporting follows COLLABORATION section2; no new implementation is assigned.
Consolidation advisor completed ACCEPT; Main received/handled it and released lease1.
Main consolidation is complete; subsequent source/test changes need a bounded claim.

## Current test-isolation pilot — 2026-10-16

Main claim task203-test-isolation lease1: owns existing components integration test
and0019 compatibility module, plus task/report/review/HANDOFF. No runtime edits.
Checkpoint: replace only candidate components9cases' retained-schema rewind with
fresh per-case databases cloned from a once-migrated empty fictional template.
Keep identical test IDs/assertions and independent commits; no source or migration
changes. Compare focused behavior/time; prototype success is not full-suite acceptance.
Only the validated local fixture URL may host generated disposable databases.
Never drop preexisting/base DBs, force-disconnect users, use arbitrary names, or
silently retry uncertain creation. Keep other historical fixtures unchanged.

Writer packet: task=TASK-203; branch=codex/task-202-privacy-retention-plan;
base=head=2b8e93e9029ac9be924967696b9be544f377c456;
actor_id=/root/privacy_foundation; role=codex-writer;
claim_id=task203-fresh-db-fixture; lease_version=1;
owned_paths=tests/portal_data/_fresh_erasure_database.py,
tests/portal_data/test_fresh_erasure_database.py;
write=allowed; report_to=/root;
scope=small generated-name local-only template/clone fixture and offline safety tests;
stop_conditions=runtime/shared/migration/other files, real DB/network/Git/secrets.
Main alone runs actual fictional PG; writer uses mocks only.

Advisor packet: task=TASK-203; branch=codex/task-202-privacy-retention-plan;
base=head=2b8e93e9029ac9be924967696b9be544f377c456;
actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-isolation-review; lease_version=1;
owned_paths=none; write=read-only; report_to=/root;
scope=frozen Main fixture hooks/9case subclass and fresh-db helper/tests after freeze;
stop_conditions=edits, DB, network, secrets, Git mutation.
Pilot complete: independent ACCEPT; all writer/reviewer leases accepted/released.
Main17offline/original9/isolated9/fullcandidate166PASS; quality4/diffPASS.
No wider fixture conversion, source reduction or runtime activation is claimed.

## Current App entry convergence — 2026-10-16

Main claim task203-single-entry lease1, /root: own BasicBootstrapApp/BasicHome,
support_app_info.dart/account_erasure_entry.dart and existing entry/root/owner tests.
Owner comment and client README may be corrected to describe the same single path;
no executable owner logic changes are included.
Outcome: remove parallel root erasureFlow injection; keep captured-session
AccountErasureEntryOptions as the single root path, WidgetBuilder for support UI.
Invariant: retain generation/currentness guards, confirmation, default-off and all
request/provider/receipt protections. Direct flow-page widget tests remain possible.
Minimum verification: focused Flutter entry/root/owner tests and analyze; exact
legacy ambiguity test may retire only because the invalid API no longer exists.
No backend activation/new SDK/nonce workaround/cloud/provider/data operation.
Independent advisor packet: task=TASK-203;
branch=codex/task-202-privacy-retention-plan;
base=head=2b8e93e9029ac9be924967696b9be544f377c456;
actor_id=/root/erasure_scope_review; role=advisor;
claim_id=task203-single-entry-review; lease_version=1;
owned_paths=none; write=read-only; report_to=/root;
scope=frozen six Dart files and test coverage equivalence;
stop_conditions=edits, DB, network, secrets, Git mutation.
Completed ACCEPT; Main handled/released reviewer. Focused26/all-erasure129PASS,
analyze7clean; net42lines removed versus pre-edit six-file snapshot. Default off;
no policy/custody/Google proof or actual backend activation inferred.
