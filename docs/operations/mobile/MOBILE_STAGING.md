# Mobile staging operator package

This runbook prepares an isolated staging activation for a later Owner-approved
task. Nothing in this document authorizes resource creation, database migration,
deployment, IAM, Secret, LINE Console changes, real login, notification, signing
or distribution.

## Fixed boundary

- Production project `ntubtob-schedule-405614` is always rejected as a
  runtime, data or deployment target. TASK-157's shared-provider exception uses
  it only as the External／Testing Google Auth provider under the dedicated
  provider preflight; runtime, data and deployment remain isolated staging
  targets.
- Target service is `mobile-api-staging` in `asia-east1`, minimum instances 0,
  maximum 1 to 3. An update candidate receives no traffic; Cloud Run requires
  the first revision of a bootstrap service to receive 100% service traffic,
  so that bootstrap remains private until a separate IAM approval.
- Staging uses a dedicated project and dedicated PostgreSQL database at exact
  revision `0008_mobile_notification_delivery`.
- Runtime names are `PORTAL_DATA_DATABASE_URL`, `MOBILE_API_AUDIENCE`,
  `MOBILE_API_GOOGLE_AUDIENCES`, `MOBILE_ACCESS_SIGNING_KEY`, and
  `MOBILE_REFRESH_REPLAY_KEY`. The LINE channel ID and the bounded, comma-separated
  Google backend audience allowlist are plain configuration; the other three are
  version-pinned Secret references. This package never creates, reads or prints
  their values.
- The provider subject is private execution input. It must only be supplied as
  `MOBILE_STAGING_PROVIDER_SUBJECT` in a private process environment. It must
  never appear in a command line, transcript, manifest, hash or repository file.

## Discovery and exact Owner checkpoint

1. Choose a dedicated non-production project and database. Owner supplies the
   database provider and immutable provider project/resource ID independently of
   the DSN. Produce staging and production SHA-256 identities over canonical
   `provider/resource/postgresql://host:port/database`. The operator rejects
   equality or mismatch and never trusts a DSN to label itself staging. The
   manifest exposes only provider, approved alias and resource/target hashes.
2. Use `tools/mobile_staging_preflight.py` helpers with an injected/read-only
   runner. Cloud inventory only uses `gcloud config get-value`, Cloud Run list and
   Secret metadata list. Database inventory starts an explicit read-only
   transaction, accepts current revision 0008 or the two controlled forward
   prestates 0005／0006, and rejects production-shaped People or a partial
   TASK-112 fixture.
3. Render the redacted manifest with `redacted_manifest`. It contains no host,
   username, password, provider subject or Secret payload.
4. Main Work presents the exact project/billing/APIs, database provider/resource
   and monthly cost, LINE Provider and Developing channel, separate dedicated
   build and runtime service accounts,
   IAM/public ingress, Secret resource versions, scaling, full commit, image
   digest, migration/seed counts, smoke and cleanup plan to Owner.
5. Store Owner approval JSON and operator recovery state outside the repository.
   The approval must use the exact schema enforced by `load_approval`; extra or
   missing fields fail closed.

### Google Auth provider bootstrap preflight

`tools/google_auth_staging_preflight.py` is an offline verifier for a separate,
private provider approval. It performs no Google, cloud or network request and
never creates or modifies a provider resource. Executable schema version 4
binds a canonical UUIDv4 approval ID, one-shot execution nonce, complete
observed pre-state, exact provider/runtime pair, and existing-client correlation
to TASK-157, DEC-100, the stable Owner gate, and the active Main claim／lease.
Inventory observation, not-before, and expiry timestamps use exact
second-resolution UTC and each packet may span at most 30 minutes.
A private execution sidecar must consume the derived binding SHA-256; a
previously consumed binding fails closed.
The executable CLI uses a fixed, repository-external, machine-local and
user-local TASK-157 private consumption namespace from the operating system's
canonical user-state location. It is independent of checkout, worktree, clone
and repository names and derives the sidecar filename only from the execution
binding SHA-256. It atomically creates that sidecar with create-exclusive
semantics before it emits `PASS`, so packet copies in any checkout converge on
the same machine-wide per-user binding record and concurrent attempts have
exactly one winner.
The sidecar contains only its schema, binding hash, approval hash and UTC
consumption time. An existing empty, malformed or valid sidecar is the same
terminal replay failure. A write, flush, identity or postcheck failure leaves
the sidecar in place and must not be deleted or retried. The CLI exposes no
argument that can relocate this consumption namespace.

On Windows every task-owned namespace directory has inheritance disabled, is
owned by the current user, and is atomically created with exactly three
full-control inheritable allow ACEs: the current owner SID, `SYSTEM`, and the
current well-known logon SID. A restricted token must expose that same enabled
logon SID in both TokenGroups and TokenRestrictedSids; opaque restricting SIDs,
Everyone, built-in Administrators and other identities are never added.
Unexpected, inherited, duplicated or permission-drifted ACEs fail closed.
On POSIX the namespace must be owned by the effective user with exact mode
`0700`. Existing namespace ownership or ACL/mode drift is never repaired during
approval consumption and fails closed instead. All namespace ancestors retain
the no-symlink／no-reparse requirement.

Before the first approval consumption in a logon session, run the explicit
Owner-shell bootstrap once:

```powershell
py -3.10 -m tools.google_auth_staging_preflight --bootstrap-consumption-namespace
```

This mode takes no approval path or provider data, creates only the local ACL
namespace, and returns a sanitized idempotent `PASS` when it is newly created or
already exact. Normal approval consumption only verifies the existing
namespace; it never creates, repairs or rekeys it. A missing namespace, ACL
drift, or a changed/missing logon SID after reboot fails closed. A separate
future Owner-shell reconciliation may rekey retained consumption evidence for a
new logon session, but TASK-157 does not implement that rekey operation.

The approval path must remain outside the repository. The verifier rejects a
symlink／reparse ancestor, hardlink, non-regular file, oversized input, and any
opened-handle identity, size or modification-time drift. The exact provider is
`ntubtob-schedule-405614`, remains External／Testing and tester-restricted, while
the exact runtime/data project is `ntubtob-mobile-staging`.

The packet must correlate exactly one existing Web production-candidate client
and one existing Android debug/staging client without retaining raw identifiers
in repository output. The Web client action is `reuse-existing` solely as the
mobile staging server audience; its callback category is `production-only`, and
no staging callback or JavaScript origin may be added. The Android client action
is also `reuse-existing`. The partially configured Auth Platform in the staging
project is frozen and non-authoritative.

Auth Platform registration, consent, tester, Web／Android client create／update／
delete, callback/origin, Secret, IAM, public-access, billing, runtime, traffic
and data mutation counts must all be exactly zero. This approval is architecture
and ownership evidence only; it is not a mutation packet.

The CLI fails closed until read-only inventory proves all of the following:

- production runtime has no Google identity key or Google Secret binding;
- staging runtime identity is `staging_only`;
- `secret_reference_project` is `staging_only` or `absent`;
- `data_binding` is `staging_only`;
- staging Google audience, server-client and Android-client bindings are absent
  before the separately gated runtime-binding delivery.

`unknown`, `production` or `mixed` Secret/data ownership, duplicate or
non-correlated clients, a changed callback category, any provider/client
mutation, or project-pair drift fails closed. Schema versions 2 and 3 remain
parseable only through the library for dry reconciliation; the executable CLI
rejects them and consumes only schema version 4.

```powershell
python -m tools.google_auth_staging_preflight C:\private\google-auth-approval.json
```

Success emits only `classification=PASS` and the canonical approval SHA-256.
It never emits tester accounts, client identifiers, signer fingerprints,
callback/origin data, Secret metadata or private file content. Runtime binding,
deployment and real-provider smoke remain separate gates; rollback retains
existing provider resources and evidence rather than deleting them.
Argument and contract failures emit only `ERROR: PROVIDER_APPROVAL_INVALID`;
usage output never repeats the private path or other argument values.
Library callers may use `load_provider_approval` for offline dry validation and
inject a consumed-binding inventory for tests or sidecar reconciliation. That
API does not consume the packet and is not execution-gate or mutation authority;
only a successful CLI invocation with its retained atomic sidecar establishes
consumption.

Any later production Publish must explicitly review the reused Web
production-candidate client and retire／migrate／review the Android debug/staging
use. TASK-157 staging evidence cannot publish or validate production Auth.

The LINE Login channel must remain `Developing`, under the same Provider as the
related channels. Configure Mobile app identities `tw.org.ntubtob.portal` for
Android and iOS. Channel ID is non-secret; no channel secret is required by the
official ID-token verification flow. This task does not operate LINE Console.

## Local PostgreSQL rehearsal

Use only an isolated local database named `ntubtob_portal_local`:

```powershell
$env:PORTAL_DATA_DATABASE_URL = 'postgresql+psycopg2://<local-only>'
python tools/setup_portal_data_legacy.py
python -m alembic upgrade 0008_mobile_notification_delivery
$env:MOBILE_STAGING_PROVIDER_SUBJECT = '<private-fake-test-value>'
python tools/mobile_staging_seed.py
$env:MOBILE_STAGING_ACTION = 'cleanup'
python tools/mobile_staging_seed.py
```

The fixture uses three fictional active Basic People, bounded guest-player
qualifications, three future Games, multiple attendance states and exactly one
private tester mapping. Seed is retry-safe; partial rows, changed labels or a
different tester mapping stop both seed and cleanup. Cleanup validates the exact
fixture before deleting it. Output contains counts only.

## Remote data operation

`tools/mobile_staging_data.py` defaults to a redacted, zero-mutation plan. A
future approved execution gates the private DSN with provider/resource identity.
For an exact empty dedicated database it uses one controlled connection and one
PostgreSQL transaction to execute the repository-owned legacy fixture, stamp
`0001_legacy_baseline`, and upgrade through exact 0008. It then verifies the
complete table/legacy-backfill fingerprint, seeds the separate TASK-112
fictional fixture, and performs a second read-only post-check.

An existing exact 0005 or 0006 staging schema is a controlled
`upgrade_pending` state. The operator verifies its revision-specific complete
table set and canonical fictional-fixture fingerprint (Person values and access,
identity binding, qualifications, Games, attendance ownership/timestamps,
audits, and absence of other owned rows), upgrades through the repository-owned
0006／0007／0008 migrations in one injected Alembic transaction, then reruns the
same verifier against exact 0008 tables and requires an unchanged fingerprint
before seeding. Read-only preflight exposes only the exact identity-binding
boolean, never the private provider subject. A migration or
post-check failure rolls back that transaction and requires a new read-only
recovery observation; revision 0007, an unknown revision, or any table/fixture
drift is not a resumable state and fails closed.

The normal Alembic CLI remains localhost-only. Remote migration is possible only
through the operator-injected Alembic connection after database identity
validation; no environment flag can turn the general CLI into a remote runner.
The canonical recovery states are `not_started` (no `ntubtob` schema),
`upgrade_pending` (exact 0005／0006 schema and fixture awaiting the controlled
forward migration), `seed_pending` (exact 0008 legacy fixture, no mobile
fixture), and `completed` (both exact fixtures). A schema without its
revision-specific exact table set, unknown rows,
partial fixture IDs, an unexpected revision, or legacy attendance/backfill drift
stops recovery without retry. Database errors are returned as redacted operator
errors without the DSN.

Legacy fixture IDs 9101 through 9604 remain repository-owned and are not
replaced by the mobile seed. Migration 0004 links the attendance-bearing legacy
Member to its inactive Person/qualification/audit row. Mobile seed and cleanup
own only IDs -112001 through -112003 and reply types 1 through 5 when they were
fixture-created. Cleanup does not remove the legacy fixture. Downgrade, database
deletion, or recreation remains a separate exact Owner approval. This task did
not run this operator against any remote database.

On Windows, invoke the data operator as a repository module so both `tools` and
`shared_lib` resolve from the repository root:

```powershell
python -m tools.mobile_staging_data --approval C:\private\candidate-approval.json --execute
```

The database URL and private tester subject remain process-only environment
inputs. A failed import, identity check or recovery check performs no mutation;
do not retry a later-stage failure until read-only recovery classifies it.

### Attendance fixture repair

TASK-118 adds one bounded forward repair for the original TASK-112 fictional
attendance state. Run `--inspect-attendance-repair` first. The only executable
pre-state is exact revision 0008 with all three original fixture replies still
timestamped at `2035-01-10T10:00:00Z` and exactly the two proven additional
reply IDs `1` and `2` for Person/Game `-112001`. Both rows must be `undecided`, have
null legacy user/member ownership, and each must match its own UTC window:
ID `1` is `2026-08-19T15:39:15Z` through `15:39:35Z`; ID `2` is
`2026-08-19T15:44:45Z` through `15:45:05Z` (inclusive). These windows bound the
saved request timestamps `15:39:23.883620Z` and `15:44:55.572527Z`; they allow
only the small request-to-`utc_now()` persistence delay. Any different count,
reply, relationship, ID-specific timestamp or fixture content is drift and
stops without mutation.

After a separate Owner/Main Work execution checkpoint, the existing private
candidate approval and database identity gate may invoke
`--execute-attendance-repair`. One transaction deletes only the two inspected
row IDs and changes only the three TASK-112 reply timestamps to deterministic
`2000-01-01T00:00:00Z`. Its postcheck must report `state=repaired`, zero hidden
rows and `removed_hidden_rows=2`. A retry after an exact completed state is a
zero-delta success. After an uncertain result, inspect again; never blindly
rerun or use ad-hoc SQL. The repair does not mutate schema, notification state,
production data or any non-fictional Person/Game.

### Fictional Officer acceptance state

TASK-119 adds a separate bounded state machine for the already-linked fictional
tester only. First run `--inspect-officer`; it is read-only and accepts only
revision `0008` plus the complete TASK-112/TASK-118 fixture. The only mutable
Person is `-112001`; every other fixture row, identity, qualification, Game,
reply, legacy audit, audit request ID, access level and version is exact-checked.

The accepted semantic states remain `baseline`, `granted`, and `restored`.
TASK-119's version 1/2/3 states and fixed grant/restore audit pair are accepted
as legacy generation zero. TASK-126 permits later complete generations: each
transition increments Person version, appends one generated-identity audit and
uses a deterministic request ID derived from the prior version. The complete
chain must alternate Basic and Officer with exact target, linked identity,
before/after role and monotonic version. Restore never deletes or updates an
audit and therefore returns to a semantic Basic baseline, not the raw pre-grant
database bytes. Unknown audit rows, request IDs, versions, identity links or
non-fixture rows are drift and stop before mutation.

With the existing private candidate approval and identity gate, the bounded
commands require the same private, process-only tester-subject environment input
used by the fictional seed. It is validated against the linked identity but is
never printed, persisted, or included in an approval artifact. The commands are:

```powershell
python -m tools.mobile_staging_data --approval C:\private\candidate-approval.json --inspect-officer
python -m tools.mobile_staging_data --approval C:\private\candidate-approval.json --grant-officer
python -m tools.mobile_staging_data --approval C:\private\candidate-approval.json --restore-basic
```

`--grant-officer` changes a valid `baseline` or `restored` generation to
`granted`; retrying exact `granted` is a zero-delta success. `--restore-basic`
changes only exact `granted` to `restored`; retrying exact `restored` is
likewise zero-delta. Any
uncertain result requires another read-only inspection; do not use ad-hoc SQL,
delete audit rows, or retry an unclassified state. This operator does not make
the Officer account an administrator, alter production, send notifications, or
change the mobile/Web role policy.

### Runtime attendance residue repair

TASK-120 adds a separate, one-purpose repair for the two documented fictional
runtime attendance rows left by the TASK-115 acceptance sequence. It is not a
general attendance reset and it never changes any `mobile_*` record. Before an
execution checkpoint, run the read-only command with the same private,
process-only tester-subject input required by the Officer commands:

```powershell
python -m tools.mobile_staging_data --approval C:\private\candidate-approval.json --inspect-runtime-residue
```

The only executable state has the canonical TASK-112/TASK-118 replies (IDs
`-112003`, `-112002`, and `-112001`, all at `2000-01-01T00:00:00Z`) plus exactly
these two rows: ID `3` is Game/Person `-112001`, null legacy user/member,
reply `5`, and `2026-08-19T16:33:02.723958Z`; ID `4` has the same ownership,
reply `1`, and `2026-08-19T16:36:23.695486Z`. Any timestamp, tuple, row count,
or additional attendance row is drift and stops without mutation.

The Officer state machine can coexist with empty mobile tables or with any
nonempty fictional runtime history whose ownership is exact. Every session must
belong to linked identity and Person `-112001`; every refresh token, refresh
attempt, exchange, and idempotency row must join to one of those sessions;
exchanges must be LINE and idempotency rows must target that Person. This lets a
legitimate Officer login or refresh add sessions and children without breaking a
later restore. The operator reads only ownership metadata and counts—never
tokens, assertions, attempts, installation identifiers, encrypted payloads, or
their hashes. Cross-principal, orphaned, malformed, or unowned history fails
closed.

With the existing private candidate approval and identity gate, the bounded
mutation is:

```powershell
python -m tools.mobile_staging_data --approval C:\private\candidate-approval.json --execute-runtime-residue-repair
```

One transaction rechecks the full state, deletes only the two full-tuple,
timestamp-qualified rows, requires rowcount `2`, and postchecks the canonical
baseline. An already repaired exact state is a zero-delta success. Any uncertain
result requires another inspection; do not retry with ad-hoc SQL. This repair
does not establish provenance beyond those task-defined tuples and does not
touch production, schema, notifications, mobile records, or another Person/Game.

### Mobile principal aggregate diagnostic

TASK-121 adds one read-only diagnostic for investigating a possible mismatch
between the TASK-119 fictional Officer Person and active mobile sessions. It
requires the existing private candidate approval and exact database identity,
but it does not require `MOBILE_STAGING_PROVIDER_SUBJECT`:

```powershell
python -m tools.mobile_staging_data --approval C:\private\candidate-approval.json --inspect-mobile-principal
```

The action opens an explicit read-only transaction, requires revision
`0008_mobile_notification_delivery`, and reads only Person `-112001` access level,
status and version plus aggregate active-session ownership counts. Output states
are `no_active_sessions`, `expected_only`, `mixed_principals`, `other_only`, or
`binding_drift`; `expected_person_match` is true only for an active Officer at
the terminal version of a complete valid lifecycle generation, including
legacy version 2. Expected tuple, expected-Person binding mismatch and
other-principal counts are mutually exclusive and must sum to total or the
diagnostic fails closed. Revoked sessions are excluded.

The query and output never include session IDs, installation identifiers,
tokens, refresh attempts, assertions, idempotency values, hashes, encrypted
payloads, provider subjects, or another Person's identity or role. Aggregate
`expected_only` does not prove which session a particular device token uses.
Correlating a client requires its existing redacted `/me` response containing
only `id`, `access_level`, and `capabilities`; do not provide the token to the
operator or copy it into a transcript.

### Repeatable relational fixture lifecycle

TASK-126 adds a reset/reconciliation boundary for future fictional acceptance
runs. Inspect is explicitly read-only and returns only `ready_basic`,
`ready_officer`, or `reset_required`:

```powershell
python -m tools.mobile_staging_data --approval C:\private\candidate-approval.json --inspect-fixture-lifecycle
```

Attendance ownership is derived from reserved fixture Person/Game relations.
Row ID, timestamp and total count are never ownership evidence. Canonical IDs
may be absent or have reconstructible reply values, but an ID collision, a row
with only one reserved side, legacy owner columns, or a relation outside the
reserved fixture graph is unknown drift and stops. Existing TASK-118/TASK-120
commands remain available only for their historical exact repair contracts;
new run cleanup uses the relational lifecycle action.

With candidate approval, reset reclassifies under a serializable transaction,
locks all reserved Person, identity and Game roots, restores a valid Officer by
appending one audit, removes only relationally-owned noncanonical attendance,
and reconstructs canonical values without a timestamp precondition:

```powershell
python -m tools.mobile_staging_data --approval C:\private\candidate-approval.json --reset-fixture-lifecycle
```

Postcheck uses relational absence and canonical-value assertions, not an
affected-row count. `ready_basic` is a zero-change success. Every `mobile_*`
row and all prior audits remain untouched; mobile ownership is validated only
through the session/identity/Person foreign-key graph and aggregate metadata,
never token, assertion, attempt, installation, encrypted payload or hash
material. Serialization failure or an unknown result requires a new read-only
inspect and must not be blindly retried.

### Forward upgrade 0008 to 0013

`tools/mobile_staging_head_upgrade.py` moves a completed 0008 staging fixture to
`0013_account_deletion_requests` for the account-deletion App acceptance. It
reuses the same approval artifact and database identity gate. Without
`--execute` it is a read-only precheck (`upgrade_pending` or `completed`). With
`--execute` it upgrades in one transaction and rolls back unless the revision,
the exact table set and every existing table's row count match afterwards.

```powershell
python -m tools.mobile_staging_head_upgrade --approval C:\private\candidate-approval.json
python -m tools.mobile_staging_head_upgrade --approval C:\private\candidate-approval.json --execute
```

`tools.mobile_staging_data` only knows revisions up to 0008 and fails closed on
a 0013 database, so run any tester binding or fixture reset before the upgrade.
Downgrade stays a separate Owner approval.

## Build, candidate, promotion and recovery

There are two separate Owner approvals and cost checkpoints:

1. Build approval fixes project, full commit, exact build ID, image URI and
   dedicated build service account, but has no digest. `build` creates a fresh
   shared sdist from that clean HEAD in a temporary directory, copies it into the
   Docker context only for the build, validates the returned build ID/image URI/
   digest, records private state, and removes both copies in `finally`. A stale
   checked-in or pre-existing dist artifact is rejected. If the response is lost,
   `recover-build` describes the exact build ID; it never resubmits the build.
2. Main Work presents the resulting digest and build evidence to Owner. Candidate
   approval fixes that existing digest and either `bootstrap` or `update` mode.
   `candidate` only deploys the approved digest and never invokes Cloud Build.

Default invocation performs no cloud command:

```powershell
python -m tools.mobile_staging_operator
```

With a private approval artifact and private database URL, omitting `--execute`
still only prints a redacted manifest:

```powershell
$env:MOBILE_STAGING_DATABASE_URL = '<private-dedicated-staging-dsn>'
python -m tools.mobile_staging_operator --approval C:\private\approval.json
```

A later task needs the matching fresh Owner approval before each mutation:

```powershell
python -m tools.mobile_staging_operator --approval C:\private\build-approval.json --state-file C:\private\build-state.json --execute build
python -m tools.mobile_staging_operator --approval C:\private\build-approval.json --state-file C:\private\build-state.json --execute recover-build
python -m tools.mobile_staging_operator --approval C:\private\candidate-approval.json --state-file C:\private\candidate-state.json --execute candidate
python -m tools.mobile_staging_operator --approval C:\private\candidate-approval.json --state-file C:\private\candidate-state.json --execute recover-candidate
python -m tools.mobile_staging_operator --approval C:\private\approval.json --state-file C:\private\state.json --execute promote
python -m tools.mobile_staging_operator --approval C:\private\approval.json --state-file C:\private\state.json --execute rollback
```

Cloud Run rejects `--no-traffic` when creating a new service. The operator
therefore deploys a bootstrap revision as the private service's required 100%
traffic target, while update candidates use `--no-traffic`. Service traffic is
not public authorization: bootstrap remains inaccessible to unauthenticated
callers until a separate IAM approval. Revision describe remains image/readiness
evidence and service describe is authoritative for traffic. Bootstrap requires
no prior service and `rollback_revision=null`; failed bootstrap cleanup or
service deletion needs separate approval. Update requires one exact baseline
revision at 100% before candidate promotion and can roll back to it. Both modes
reject traffic, digest, ingress, runtime identity or scaling drift outside their
exact mode contract.
An update never changes the existing service IAM policy; only bootstrap passes
`--no-allow-unauthenticated`. Cloud Run may retain the known counterpart
revision as an explicit zero-percent traffic entry after promotion or rollback.
The operator accepts only the approved active revision at 100% plus that one
known counterpart at 0%; an unknown, duplicate or nonzero extra target fails
closed. Each accepted traffic target contains only `revisionName` and `percent`;
tagged URLs, `latestRevision` aliases and any unknown routing field are rejected
even at zero percent.
`recover-candidate` is read-only and never redeploys. Rollback restores 100%
traffic only in update mode;
candidate/image deletion and full staging cleanup remain separately approved
cost-bearing actions.

## Bounded mobile staging launch console

`tools/Invoke-MobileStaging.ps1` runs exactly one declared local action. `help`,
`preflight`, `status`, and every routine action stay on a separate code path
from the Owner-private actions: they do not initialize `gcloud`, resolve a
Secret reference, read the private tester subject/database URL, or load the
staging mutation operator. Repository tests mock every executable; TASK-123
does not run this console against an emulator, staging, or cloud resources.

Every invocation writes exactly one compressed, de-identified JSON object. Its
top-level classification is one of `PASS`, `OWNER_ACTION_REQUIRED`, `DRIFT`,
`TIMEOUT`, or `FAILED`, with fixed `standing_authorization=DEC-098`,
`report_to=main-work`, bounded `stop_only_on`, action-specific `operator` and
`owner_gate`, and `retention_owner=TASK-123`. A non-`PASS` result exits nonzero.
No caller needs raw process output to classify an action.
Every non-PASS `details` object also contains exactly one bounded allowlisted
`reason_code`: `CONFIG_INVALID`, `SNAPSHOT_INVALID`, `DISK_UNAVAILABLE`,
`TOOLCHAIN_UNAVAILABLE`, `LOCK_UNAVAILABLE`, `OWNER_ACTION_REQUIRED`,
`RUNTIME_TIMEOUT`, `RUNTIME_FAILED`, or `OUTPUT_REDACTION_FAILED`. Raw
exception text, paths, child output, and sensitive values are never copied into
the governed result. If the nominal result itself fails the sensitive-output
gate, the fixed `OUTPUT_REDACTION_FAILED` fallback replaces it as the only JSON
line and forces process exit 2; a `FAILED` envelope never exits successfully.

The value-free config contains only the exact detached snapshot, absolute
toolchain/cache paths (including one absolute `apkanalyzer` package inspector),
one AVD and serial, package/activity constants, task-owned
`E:\codex-evidence\task-123` and `E:\codex-temp\task-123` roots, disk floor,
artifact name, Android user-home inventory, and one allowed signer fingerprint.
Each inventory entry is the actual `ANDROID_USER_HOME`; signer discovery checks
only its direct `debug.keystore` child. It does not append another `.android`
directory or accept a nested `.android\debug.keystore` fallback.
It contains no endpoint, channel ID, provider subject, DSN, token, Secret value,
or keystore path. A typical routine invocation is:

```powershell
.\tools\Invoke-MobileStaging.ps1 `
  -Action preflight `
  -Mode fake `
  -Commit <full-accepted-sha> `
  -ConfigPath C:\private\task-123-launcher.json
```

The real config loader is contract-tested with the complete value-free schema,
including its Android user-home array. Loop and assignment names are checked
against PowerShell automatic/read-only variables so case-insensitive collisions
such as `$home`/`$HOME` fail review rather than runtime dogfood.

The routine actions are `help`, `preflight`, `avd-start`, `status`, `build`,
`signer-check`, `install`, `cold-launch`, `health`, `stop`, and `cleanup`.
`status` derives package/activity first. Package absent, portal background, and
portal stopped return their stable state with zero login/projection counts and
never invoke the accessibility dump. Activity classification accepts exactly
one anchored resumed/top-resumed/focused activity record; retained back-stack
entries are ignored, while duplicate or malformed current records fail closed.
Only an exact portal foreground component captures one
bounded accessibility hierarchy directly in memory through exact
`adb -s <serial> exec-out uiautomator dump /dev/tty` arguments. It never uses a
device temp file, `cat`, `pull`, or `rm`; it prohibits DTD/external resolution,
and accepts exactly one mutually exclusive state. A single `status` process may
make at most three accessibility observations, two seconds apart, only when the
prior observation was unavailable or malformed. Size violations, semantic
drift, and unknown failures stop immediately; retries never persist or expose
the hierarchy. Logged-out requires one
enabled, clickable `android.widget.Button` in package `tw.org.ntubtob.portal`
with exact `LINE 登入` content description; merged prompt text is ignored.
The remaining principal state requires exactly one complete debug projection
with the accepted package-1 vocabulary: Basic/report-disabled or
Officer/report-enabled or Officer/report-disabled, followed by exactly one
source token `fresh_server`, `offline_cache`, or `unknown` and its matching
bounded localized source label. Basic may only be report-disabled; Officer may
be report-enabled or report-disabled. `fresh_server` is the only authoritative
principal provenance. `offline_cache` and `unknown` produce stable
`*_non_authoritative` states and must not be used as authorization PASS
evidence; the status observation remains bounded and a future harness must
classify those states as `EVIDENCE_GAP`. The logged-out state has
`provenance=none` and is mutually exclusive with every principal projection.
Legacy projections without a source, duplicate or coexisting projections,
role/report inconsistency, mismatched source labels, missing fields, malformed
fields, or oversized states fail closed. It returns only stable state, count,
and provenance tokens; it never persists or returns the hierarchy, localized
labels, names, coordinates, OCR, screenshots, or logcat.
Governed status failures expose only fixed stage codes: `ADB_UNAVAILABLE`,
`ADB_INVALID`, `PACKAGE_UNAVAILABLE`, `PACKAGE_INVALID`, `ACTIVITY_UNAVAILABLE`,
`ACTIVITY_INVALID`, `ACCESSIBILITY_UNAVAILABLE`, `ACCESSIBILITY_INVALID`, or
`SEMANTIC_DRIFT`. Operational unavailable/invalid stages classify `FAILED`;
semantic mismatch classifies `DRIFT`. All exit 2, and no exception, command
output, path, XML, or label is included.
The status dispatcher wraps its actual ADB-serial, package, activity, and
accessibility calls independently. Each boundary preserves only its documented
fixed safe messages; any other PowerShell/.NET exception becomes that stage's
fixed unavailable result before it reaches the governed envelope.
Every successful status shape includes fixed `result=observed`. The common
entrypoint validates that every action returns a bounded lowercase result before
reading it; a missing or malformed result returns one
`FAILED/ACTION_RESULT_INVALID` envelope with exit 2 and no raw exception.
Package inventory treats timeout or nonzero exit as unavailable. Only a
successful empty result means `package_absent`, and only one successful exact
`package:` line means installed; other successful output is invalid and never
echoed.
`install` additionally requires `-PreserveSession` and only issues
`adb install -r` after the absolute package inspector proves the artifact is
exactly `tw.org.ntubtob.portal` and artifact/installed signers agree. Build
evidence likewise records only the package identity returned by that exact
inspection; missing, duplicate, malformed, or mismatched output fails closed.
`cold-launch`
uses semantic package/activity/PID checks, performs no coordinate/OCR/raw UI XML
or logcat classification, and does not retry a timed-out `am start`. Any network
setting changed by that action is restored in `finally`. Cleanup is limited to
the two task-owned roots and retains evidence unless `-PurgeEvidence` is
explicit. Flutter receives direct `--dart-define` arguments for a closed public
identifier set only: fake mode has `APP_FLAVOR` and `CLIENT_MODE`; staging has
those plus `API_BASE_URL` and `LINE_CHANNEL_ID`. Flutter 3.47 does not support
stdin/environment input for `--dart-define-from-file`, so no named-pipe
transport is used. This public-identifier exception does not permit any Secret,
token, subject, DSN, assertion, credential, or arbitrary key in argv. The
launcher never emits or persists the child command line, child output, origin,
channel ID, or define values, and clears define/argument collections in
`finally`.

Flutter build also receives a child-only `APPDATA` rooted beneath the validated
TASK-123 temp root. This isolates Flutter 3.47 from inherited user-level
`.flutter_settings`, allowing the approved `ANDROID_HOME` and
`ANDROID_SDK_ROOT` to remain authoritative without running `flutter config`.
The launcher does not alter `HOME`, `USERPROFILE`, or global Flutter settings.
The isolated APPDATA directory is removed with normal task-temp cleanup; its
path and contents are not evidence and are never emitted.

APK package and signer inspection use a child-only Java selection: `JAVA_HOME`
is the normalized approved E-drive JDK and child `PATH` contains exactly that
JDK's `bin` directory plus trusted Windows `System32`, which Android batch
tools require. `SystemRoot` must resolve exactly to the OS-reported Windows
root; inherited user PATH is never copied. The same closed child environment
sets `ANDROID_HOME` and `ANDROID_SDK_ROOT` to the normalized approved E-drive
SDK, so inherited SDK configuration cannot redirect build-tools discovery.
This prevents stale Java or SDK selection for `apkanalyzer` or `apksigner`
without changing parent environment or global configuration, and no configured
path or child output is emitted.

Configuration also binds `apkanalyzer` to the same approved SDK root. Its
canonical location must match
`cmdline-tools/latest|<numeric-version>/bin/apkanalyzer.bat` beneath that root;
cross-SDK or unexpected layouts fail during config loading before any child
tool starts, with no path in governed output.

Owner-private actions are one interactive invocation only:

```powershell
.\tools\Invoke-MobileStaging.ps1 `
  -Action grant-officer `
  -Mode staging `
  -Commit <full-accepted-sha> `
  -ConfigPath C:\private\task-123-launcher.json `
  -ApprovalPath C:\private\candidate-approval.json
```

They are `private-inspect`, `grant-officer`, and `restore-basic`. Non-interactive
execution returns `OWNER_ACTION_REQUIRED` before config, `gcloud`, Secret, or
operator initialization. The Owner enters the private provider subject as a
secure prompt; the approved database Secret value and subject exist only in the
single child environment and are cleared in `finally`. Grant/restore always run
read-only inspect, require exact non-sensitive `GRANT-OFFICER` or
`RESTORE-BASIC` confirmation, attempt at most one mutation, then independently
inspect the terminal state. An interrupted or unknown mutation is never retried;
only read-only reconciliation is permitted. The console never prints child
stdout, endpoint/channel values, DSN, subject, token/assertion, keystore
material/path, raw UI/log output, or sensitive exception text.

The same task-owned exclusive lock covers the complete Owner-private lifecycle:
inspect, confirmation, at most one mutation, independent postcheck, and
`finally` cleanup. A concurrent or stale lock fails before Secret retrieval or
operator initialization. An acquired lock is removed on a handled failure or
interruption; an unowned stale lock is never silently removed.

Artifact evidence is bounded to accepted commit, mode, package, artifact hash,
public signer fingerprint, classification, and retention owner. Concurrency and
stale task ownership fail closed through the exact task lock; the launcher kills
only the child process it started and never performs global process/cache/app
cleanup.

TASK-123 deliberately defers these four follow-ups:

- A: named resumable Staging Acceptance Harness.
- B: no-disclosure credential launcher/broker.
- C: relational fictional fixture lifecycle/reset/reconcile preserving audits
  (implemented by TASK-126; runtime execution remains separately gated).
- D: acceptance observability contracts defined before runtime claims.

Cloud Run semantics checked against the official
[deploy documentation](https://cloud.google.com/run/docs/deploying),
[`gcloud run deploy` reference](https://cloud.google.com/sdk/gcloud/reference/run/deploy),
and [traffic rollout documentation](https://cloud.google.com/run/docs/rollouts-rollbacks-traffic-migration).

The operator never runs project/API/billing/database/Secret/service-account/IAM
or LINE-channel creation. Public ingress and IAM remain Owner-controlled steps.

## Privilege-separated broker core

TASK-128 provides a repository-only private broker contract for the exact
`inspect`, `reset`, `grant`, `restore`, and `reconcile` vocabulary. The caller
supplies only an opaque operation ID. A baked fictional candidate approval and
the broker/operator source bytes are normalized and SHA-256 checked against the
non-secret manifest before Secret access or TASK-126 operator import. The
runtime does not claim to verify its own image digest: the static deployment
contract instead requires an immutable digest, while runtime attestation binds
the source and build inputs actually present in the image.

The broker does not cache raw Secret payloads. The PostgreSQL engine is created
only after the process-local gate and artifact checks; its pool necessarily
retains the database DSN for the engine lifetime. The provider subject remains
request-local and is never stored in the journal, response, log, exception, or
temporary file. `mutation_issued` is the durable no-retry boundary: resume and
`reconcile` perform read-only inspection against the same journal row and never
issue a second TASK-126 mutation.

Integration requires accepted TASK-130 commit
`6099fce0cb9ecdbbb69ec7452df5771417540f20`; do not deploy TASK-128 alone.
Main combines both packages in one delivery branch and PR. Any later external
rollout must first reach exact revision 0008, which retains the 0006 journal
schema, before running the broker. Cloud Run, IAM, Secret versions and staging
execution remain separate Owner gates; the checked-in deployment files are static
contracts only.

Before a real staging broker build, TASK-135 prepares a private immutable build
context. The packager requires an exact clean full source SHA, archives only its
fixed git-tracked allowlist, validates the existing private candidate approval,
preserves its approved bytes except for CRLF-to-LF normalization, and substitutes
those same validated bytes only in a new task-owned E-drive context. The
repository's fictional approval remains unchanged. Governed output and the
retained state contain only the source SHA and normalized artifact hashes; they
never contain approval fields, Secret references, endpoints, provider subject,
or private paths. Any dirty source, SHA drift, reparse input, existing output,
malformed archive, or mismatch from the independently accepted staging database
identity fails before a build or cloud action. Original path components and the
opened approval file identity are checked before use; a failed private partial
cleanup returns `PRIVATE_CLEANUP_REQUIRED` without disclosing its path.

```powershell
python -m tools.mobile_staging_broker_rollout `
  --source <clean-repository-snapshot> `
  --approval C:\private\candidate-approval.json `
  --output E:\codex-evidence\task-135\<new-context-id> `
  --commit <exact-full-sha>
```

The resulting `context` directory is the only approved root context for the
subsequent broker image build. Packaging itself does not call `gcloud`, read a
Secret payload, migrate a database, deploy a service, or invoke the broker.

## TASK-134 no-disclosure broker client

`tools/Invoke-MobileStagingBroker.ps1` is the repository-side client boundary
for TASK-128. It is deliberately separate from TASK-129 until cloud
provisioning and one controlled client dogfood are accepted. The only actions
are `status`, `inspect`, `reset`, `grant`, `restore`, and `reconcile`.
Operations require a caller-generated opaque 16–64 character operation ID;
`status` accepts no ID.

The value-free config has exact fields: schema version 1, `provisioned`, the
fixed staging project/region/service, active operator account, dedicated caller
service account, dedicated broker runtime service account, immutable image
digest, an exact SHA-256 for an absolute `gcloud.cmd` beneath an approved
standard Google Cloud SDK root, and a task-owned
`E:\codex-evidence\task-134\...` lock path. It contains no endpoint, Secret
reference or payload. `provisioned=false` returns
`OWNER_ACTION_REQUIRED/BROKER_PROVISIONING` before gcloud, token or network
access.

When provisioned, the client first obtains read-only service and IAM metadata.
It requires one ready revision at 100% traffic, the exact digest/runtime
identity, max instances 1, concurrency 1, normal authenticated `run.app`
ingress, no `allUsers`/`allAuthenticatedUsers`, and exactly one dedicated
caller service account with one unconditional `roles/run.invoker` binding and
no additional invoker member. The configured operator obtains one bounded
gcloud access token, then calls IAM Credentials `generateIdToken` in memory for
the dedicated caller. The service audience is present only in that bounded
HTTPS body, never process argv. This requires a separately approved minimal
Token Creator binding. Tokens, service URL and raw service/broker responses
remain process-local and are cleared or disposed in `finally`; they are never
emitted or persisted. Redirects are disabled, and external output and HTTP
bodies are rejected at fixed byte limits before unbounded strings can form.

One client invocation sends at most one broker request. Timeout, interruption
or unknown HTTP outcome is terminal and must not be retried. A later caller may
use the same opaque ID with explicit `reconcile`; the TASK-128 journal decides
the authoritative outcome. Broker failure responses are reduced to the closed
reason-code vocabulary, while malformed or mismatched responses fail closed.
Output is one deidentified governed JSON envelope and never includes the
operation ID. Lock acquisition and cleanup are exception-safe; a cleanup
failure replaces any nominal success with a fixed governed failure rather than
leaking a path or raw PowerShell exception.

Repository acceptance does not authorize provisioning. Before first use, an
Owner-gated rollout must create/version the fictional tester-subject Secret, deploy the
accepted broker image and migration in the documented TASK-128/TASK-130 order,
bind the two exact Secret versions to the runtime identity, grant only the
dedicated caller `roles/run.invoker`, and grant the approved operator account
only the impersonation permission needed for that caller. No production
project, public invoker, broad Secret access or payload copy/paste is allowed.

## TASK-129 staging acceptance harness

> **Experimental／manual-on-demand／non-release-gating.** The complete scenario
> orchestrator and its UIAutomator convergence/retry layers are retained for
> bounded diagnosis only. They must not block a repository merge or be resumed
> automatically. Prefer the accepted atomic TASK-123 launcher, broker and
> checkpoint primitives. A runtime invocation requires an explicit task need;
> one layer split and one source correction are the maximum for the same
> blocker, after which the result is recorded as inconclusive.

`tools/Invoke-MobileStagingAcceptance.ps1` is a separate scenario orchestrator;
it does not add a default multi-step launcher action. Invoke exactly one named
scenario with an explicit staging mode, accepted full SHA, value-free TASK-123
config, and a checkpoint beneath the configured task-owned evidence root:

```powershell
.\tools\Invoke-MobileStagingAcceptance.ps1 `
  -Scenario basic-authorization `
  -Mode staging `
  -Commit <full-accepted-sha> `
  -ConfigPath C:\private\task-123-launcher.json `
  -CheckpointPath E:\codex-evidence\task-123\task-129\basic.json
```

Officer roundtrip additionally receives the provisioned value-free TASK-134
client config. The config path is not needed for Basic acceptance:

```powershell
.\tools\Invoke-MobileStagingAcceptance.ps1 `
  -Scenario officer-authorization-roundtrip `
  -Mode staging `
  -Commit <full-accepted-sha> `
  -ConfigPath C:\private\task-123-launcher.json `
  -BrokerConfigPath E:\codex-evidence\task-134\staging\broker-client.private.json `
  -CheckpointPath E:\codex-evidence\task-123\task-129\officer.json
```

The harness emits exactly one deidentified JSON envelope per invocation. Its
checkpoint contains only scenario/step, accepted SHA, artifact SHA-256, public
signer fingerprint, package/version, AVD/serial, producer vocabulary version,
and a bounded prior result. Checkpoint replacement is same-directory atomic;
an existing lock, malformed state, wrong scenario, or changed binding stops
without replaying a mutation. `-Resume` is mandatory when a checkpoint exists.

Preparation consumes only accepted TASK-123 actions. A matching artifact
manifest/fingerprint proves the build artifact, not the installed APK, so a
fresh scenario still runs `signer-check`, session-preserving `install -r`, and
one cold launch. A bound resume checkpoint revalidates instead of reinstalling.
Immediately after fresh preparation, Basic writes an `await_observation`
checkpoint before reading UI state. If bounded readiness is unavailable, the
checkpoint remains and `-Resume` revalidates the exact artifact binding but
does not repeat install or cold launch; an exact logged-out observation advances
it to `await_login`.
The production dependency factory loads TASK-123 into an isolated in-memory
PowerShell module, then captures its value-free config, accepted binding, and
module-bound function ScriptBlocks before the factory scope ends. Delayed
closures invoke only those bound callables; launcher parameters and functions
are not exported into the harness or global scope.
`signer-check` succeeds only with its exact `matched` result vocabulary.
The AVD preparation step accepts only the launcher's two successful outcomes:
`started` for a newly started approved AVD or `reused` for the already-running
exact approved serial. Any other action result stops with the bounded
`ACTION_RESULT_INVALID` reason and does not expose the raw value.
Cold launch likewise accepts only `running` or TASK-123's bounded
`timeout_but_running` terminal classification. It never retries either result;
`timeout_unknown` remains fail closed.
Build/install/cold actions stay bound to one isolated launcher module. Each
semantic observation invokes TASK-123 `status` in a new noninteractive
PowerShell child and consumes exactly one governed JSON result, so the
long-lived Gradle/ADB action host cannot pollute API36 UIAutomator inventory.
The child argv contains only the launcher path, action, mode, accepted full SHA,
and value-free config path; raw child output is never forwarded.
After a terminal cold launch, semantic readiness may retry only the exact
read-only TASK-123 accessibility-unavailable, malformed-inventory, or non-exact
foreground semantic conditions, at most five attempts with three-second waits.
Acceptance still requires a later exact allowlisted state; persistent semantic
drift, unknown status failures, and every other invalid state exhaust or stop as
bounded terminal evidence without raw diagnostics. Exhausted accessibility
unavailable and malformed states retain `ACCESSIBILITY_UNAVAILABLE` and
`ACCESSIBILITY_INVALID`; exhausted foreground semantic mismatch retains
`SEMANTIC_DRIFT`. Unknown failures remain `STATUS_UNAVAILABLE`. This distinction
does not add attempts or authorize a retry.
The same bounded envelope also retains pre-accessibility terminal reasons:
`ADB_UNAVAILABLE`, `ADB_INVALID`, `PACKAGE_UNAVAILABLE`, `PACKAGE_INVALID`,
`ACTIVITY_UNAVAILABLE`, and `ACTIVITY_INVALID`. These stages are never retried
by the harness; unrecognized codes remain `STATUS_UNAVAILABLE`.
Status-child transport is also bounded without forwarding child output:
`STATUS_HOST_UNAVAILABLE`, `STATUS_CHILD_TIMEOUT`, `STATUS_CHILD_STDERR`,
`STATUS_CHILD_OUTPUT_INVALID`, `STATUS_CHILD_ENVELOPE_INVALID`, or
`STATUS_CHILD_RESULT_INVALID`. None of these terminal reasons is retried.
Parseable JSON with a null, scalar, array, missing root fields, or non-object
`details` is classified as `STATUS_CHILD_ENVELOPE_INVALID` before any field access.
Missing or drifted provenance performs the bounded sequence `cleanup-artifact`, `build`,
`signer-check`, session-preserving `install -r`, and one `cold-launch`; a
drifted retained artifact and its manifest are first removed without deleting
the TASK-129 checkpoint subtree. Root-level evidence cleanup is never called
while a scenario checkpoint lock is held. Every action result is checked before
the next step.
Manifest identity and accepted SHA are checked before invoking APK inspection
tools. A known stale task-owned manifest is therefore classified as drift
without inspecting its artifact. Tool timeout, failure, or exception is
`ARTIFACT_UNAVAILABLE` and stops without cleanup; only proven manifest or
artifact drift may enter task-owned evidence cleanup.

Principal/provenance is consumed only from TASK-127 `status`. Additional
TASK-124 aggregate/report observations are parsed in memory from their exact
debug accessibility producer labels after, and only after, that governed status
proves the portal is foreground. Package-absent, background, stopped,
non-authoritative, ambiguous, or malformed states do not request an
accessibility dump. The harness never persists or emits UI XML, labels,
identity, endpoint, token, credential, screenshot, or logcat.

The report-entry claim uses the exact static Flutter semantic node
`出席報表` plus `Officer／Admin 唯讀`, enabled and clickable, in the portal
package. Basic requires exactly zero such nodes; Officer requires exactly one.
Duplicate/coexisting nodes stop as drift. The hierarchy parser reuses the
TASK-123 bounded transport extraction rules: exactly one hierarchy element,
no DTD/external resolver, capped in-memory input, and no retained raw output.

`officer-authorization-roundtrip` first requires an authoritative Basic
baseline. Without a provisioned value-free broker config it exits
`OWNER_ACTION_REQUIRED/BROKER_PROVISIONING` before broker credential access.
With one, status and each operation run in a bounded isolated TASK-134 client
process and consume exactly one governed JSON result. The public checkpoint
continues to contain no operation ID. Each grant/restore ID is generated once
in a binding-bound, atomic `*.broker-<action>.private.json` sidecar before the
intent checkpoint and before any request. Normal completion and any
intent/result crash window use the same ID for explicit read-only `reconcile`;
the harness never generates a replacement ID or retries the mutation. Missing,
orphaned, malformed or binding-mismatched private state stops fail closed. The
sidecar also binds the LF-normalized SHA-256 of the exact value-free broker
config. Reads reject reparse paths, multi-link files, oversized content and
before/after file-identity changes before invoking the broker child. The child
envelope must retain TASK-134's exact Owner gate and stop policy. Sidecar writes
validate the full destination ancestor chain before creating any private bytes.
Every launched child is followed by the config-fingerprint check even when it
times out, fails, or returns malformed output.
Logout remains a portal action and never enters the broker vocabulary.

TASK-138 wires the real broker only. Network controls and report navigation
remain separate acceptance seams; they must be implemented and reviewed before
claiming a fully automated Officer roundtrip. Repository tests and review do not
run an emulator, staging mutation, cloud, Secret or Owner login/consent flow.

## Flutter staging command template

After staging exists, Flutter Domain Work may use this value-free template:

```sh
flutter build apk \
  --dart-define=APP_FLAVOR=staging \
  --dart-define=CLIENT_MODE=real \
  --dart-define=API_BASE_URL=https://<mobile-api-staging-origin-without-api-v1> \
  --dart-define=LINE_CHANNEL_ID=<numeric-developing-channel-id> \
  --dart-define=GOOGLE_CLIENT_ID=<approved-platform-client-id> \
  --dart-define=GOOGLE_SERVER_CLIENT_ID=<approved-web-server-client-id>
```

On Android, `GOOGLE_SERVER_CLIENT_ID` is the required Web client ID; the platform
client value is retained as an exact approved build input but is not passed to
the Android SDK initializer. On iOS, `GOOGLE_CLIENT_ID` is the iOS client ID and
the same approved Web client ID is used as `GOOGLE_SERVER_CLIENT_ID`. The iOS
build also requires a private `ios/Flutter/AuthConfig.xcconfig` containing the
matching reversed iOS client-ID URL scheme; the Xcode build phase fails closed
when it is absent or malformed.

Do not put a channel secret, database URL, provider subject or app session key in
the build. Do not upload, sign or distribute an APK under this task.

## Tabletop and cleanup

Sequence: read-only discovery, redacted manifest, Owner exact approval, local
artifact validation, mode-specific candidate, revision/digest/runtime-reference
post-check, explicit promotion, smoke, then rollback if needed. Expected future
external mutations are exactly one build/image upload, one Cloud Run candidate
and, for update mode, one explicit traffic update. Cleanup may delete the candidate,
image, staging data/database and eventually the dedicated project only under a
separate approval that includes residual billing checks.
