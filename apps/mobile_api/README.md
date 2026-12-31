# Mobile API

Independent Flask/Cloud Run deployment unit for the native API. Basic access
remains isolated; Officer/Admin receive only explicitly projected bounded reads.
The canonical machine-readable contract is `openapi.json`.

The runtime core accepts only the rollout-compatible revisions
the explicit revision allowlist in `revision_readiness.py` (currently `0008`
through `0013`, using their full migration identifiers). This permits deploying
the compatible runtime before the Apple lifecycle migration; unknown, malformed,
and unlisted future revisions fail closed. Apple exchange and notifications use
the independent allowlist in `MobileRepository.apple_lifecycle_ready` (currently
`0010`, `0011`, `0012`, `0013`), not an exact-0010-only gate. Both require exactly
one known revision; an empty or multi-head version table fails closed. The
additive `0013_account_deletion_requests` receipt table preserves `0012`
authority checks, Apple admin-recovery handling and event notification fields;
it does not enable account-deletion requests in the default runtime. These are
code compatibility contracts, not evidence that any environment has been migrated.
All signing, refresh-response encryption, and
existing provider audience configuration must also be present. The
LINE audience and bounded `MOBILE_API_GOOGLE_AUDIENCES` allowlist are separate
plain runtime values. Apple lifecycle configuration is optional as one
indivisible group: exact client audience, runtime-injected client secret,
independent provider-credential encryption key, and exact notification audience.
The provider-credential key must differ from the mobile refresh replay key. A
missing or blank value, reused key material, or pre-`0010` lifecycle schema disables Apple
authentication and notifications only; LINE and Google remain available. Apple
ID tokens and server notifications use a bounded, thread-safe cache of Apple's
public RSA signing keys. Database, signing, replay, client-secret, and
provider-encryption keys remain Secret-backed. Readiness checks are read-only;
this directory contains no credential and no deploy target.

App Review sign-in (`POST /api/v1/auth/review-code/exchange`) exists only while
the `MOBILE_API_REVIEW_LOGIN_CODE` Secret holds a 32-256 character code; otherwise
the route is a 404. A matching code signs in as one reserved identity (provider
`google`, subject `app-review`; real Google subjects are numeric). The first
sign-in only creates a pending identity: an administrator links it to a dedicated
Basic Person before any session exists. Remove the code after review, or revoke
the identity, to end access.

Apple login accepts an exact nonce-bound ID token plus a single-use
authorization code. The server verifies the assertion before reserving the code,
exchanges it once with a bounded HTTPS client, correlates the returned subject,
and persists only an independently encrypted provider refresh credential plus
hashes. Timeout or unknown exchange outcomes are terminal and never retried.
The public notification route accepts exactly one bounded Apple-signed JWS;
revocation/deletion events atomically disable the Apple identity, its app
sessions, and provider credential, while email-forwarding events are receipt
only. Provider configuration, endpoint registration, active token revocation,
credential-state inspection, deployment, and provider smoke remain future
Owner gates. App access/refresh tokens remain server-owned application sessions,
not Apple provider sessions.

Bootstrap enables Apple first login (`allow_first_login=True`, DEC-112); the
constructor default stays off. A verified assertion first creates a pending identity/review thread,
then the single-use code is exchanged; credential completion rechecks the exact
pending identity. Provider failure can leave an assertion-verified pending row,
not an active Person or proof of credential acquisition. Unexpected completion
failure after provider success returns `service_unavailable`, `retryable=false`,
and fixed app-completion provenance; never replay the consumed authorization code.
Account deletion follows `docs/planning/MINIMAL_ACCOUNT_DELETION.md`.

Officer publishing uses the exact `notifications:publish` capability. Preview
recipient expansion and confirmation remain server-owned; confirmation writes
the immutable notification, recipients, append-only audit, in-app success and
retryable push outbox result in one transaction. Device registration is locked
to the current active Person/session/installation. Without `MOBILE_PUSH_TOKEN_KEY`
it accepts only uniquely owned, explicit `fake` provider tokens. With the key
(set it only after the database is at `0014_mobile_push_fcm`) it also accepts
`fcm` tokens and stores them encrypted.

Push sending is a separate Cloud Run Job running `python push_drain.py` from this
image. Each run checks for revision `0014_mobile_push_fcm`, sends
one bounded batch (`MOBILE_PUSH_DRAIN_LIMIT`, default 20, max 100) through FCM
HTTP v1 for `MOBILE_PUSH_FCM_PROJECT` using the job's service account, and exits.
A database lock lets one run send at a time. Logs carry only counts.

Every service that creates a push starts the job right after its transaction
commits (`shared_module.push_trigger`) when `MOBILE_PUSH_DRAIN_JOB` is set to
`projects/<project>/locations/<region>/jobs/<job>`; its service account needs
`roles/run.invoker` on that job. Unset, nothing is started. A failed start is only
logged, so keep a slow schedule on the job: it delivers what is left, and its
interval is the retry backoff. Each run is billed for at least one minute.
Deploy the job with the lock before setting the variable on any service.

Package the current `shared_lib-0.0.1.tar.gz` under `dist/` before an authorized
build. This task does not build, deploy, bind Secret Manager, change IAM or
connect to production.

The `0013_account_deletion_requests` migration is additive and the request
service is composed in normal bootstrap. A future rollout
must first establish a compatibility-ready rollback build that accepts 0013;
the earlier 0012-only build may fail its revision guard after migration. Roll
back only to that compatible application, never erase acknowledged receipts.
Its downgrade
retains the table; a schema downgrade followed by a blind re-upgrade is not a
supported rollback/retry procedure. Retained-schema reconciliation needs an
explicit reviewed plan; only guarded local fictional test harnesses remove it.

The staging operator package is documented in
`docs/operations/mobile/MOBILE_STAGING.md`. It defaults to dry-run, rejects the
production project and database identity, and does not authorize deployment.
