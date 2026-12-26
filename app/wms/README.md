# PRJ-001 WMS (Rails 8.0.2, SQLite)

P09 Rails app. It runs the inventory engine in [app/prj001](../prj001) inside the same process. Scope and rules:
[P09-01 task](../../docs/40-tasks/PRJ-001-P09-01.md), [P09 engine rules E1~E5](../../docs/40-tasks/PRJ-001-P09.md).

UI stack (P09-04 stage 1, ADR-DEV-020): propshaft + importmap, Turbo/Stimulus, Tailwind 4 + daisyUI 5 (standalone binary, no Node), ViewComponent in `app/components`. CSS is built by `bin/rails tailwindcss:build` (output git-ignored; `bin/rails test` builds it when missing). Result: [P09-04 stage 1](../../docs/50-results/PRJ-001-P09-04-S1-result.md).

Browser screens (P09-04 stage 2, dev and demo only; `/ui/stock`, `/ui/count-evidences`, `/ui/audit-events` after login, and `/ui/proposals` while `WMS_LLM_PROPOSE=1`, [screens result](../../docs/50-results/PRJ-001-P09-04-S2-screens-result.md)): `WMS_DEV_LOGIN=1`, `WMS_DEV_LOGIN_SECRET` (16+ characters) and `WMS_AUTH_MODE=user`. Login at `/ui/login` with a user of issuer `urn:wms:dev` (create it with `bin/wms_bootstrap --issuer urn:wms:dev --subject NAME --scope 1:1`). Loopback requests only; boot is refused in production. Not production authentication. Result: [dev login](../../docs/50-results/PRJ-001-P09-04-S2-login-result.md).

Prototype and demo only. SQLite results say nothing about PostgreSQL locking or performance (E5).

## Run

```powershell
bundle install
ruby bin/rails wms:db:setup_lab          # empty development DB from app/prj001/db/*.sql (lab master data included)

$env:WMS_API_TOKEN      = "a-secret-of-16+chars"   # shorter than 16 characters or unset: every API call is refused (503)
$env:WMS_ALLOWED_SCOPES = "1:1"               # warehouse:owner pairs, without it every call is denied (403)
ruby bin/rails server
```

`POST /api/v1/receipts` with `Authorization: Bearer <token>` and a JSON body:

```json
{"request_key": "R-001", "source_id": "R-001", "effective_date": "2026-12-15",
 "lines": [{"arrival_line_id": 1, "inspection_id": 1, "confirmed_qty": 30}]}
```

The ids above are placeholders. A receipt needs an arrival line and a passed inspection: create them with
`POST /api/v1/inbound-orders`, `/arrivals` and `/inbound-inspections` (P09-02, see Rules). The older tests'
`test/support/wms_test_database.rb#prepare_receipt_basis` registers them through the engine's own documents instead.

The lab master data opens only business day 2026-12-15, so a request on another day answers 422 `PERIOD_MISMATCH`.

## Test

```powershell
ruby bin/rails test                                  # this app
cd ..\prj001 ; ruby bin/check.rb                     # the project's one "done" command (includes this app)
```

## Rules to keep

- No Rails migrations, `schema.rb` or `db:*` tasks: the tables come from the engine DDL only.
- Never wrap an engine call in `transaction` (E2). Never take `authorize`, `business_day`, `approval` or `partial_policy` from a request (E1).
- Keep Rails on 8.0.2 while the engine pins `activerecord 8.0.2`.
- Secrets (`WMS_API_TOKEN`, `config/master.key`) stay out of Git.
- AUTH-04: `WMS_AUTH_MODE=legacy` (default, shared token) or `user` (verifier + `wms_user` + grants). Any other value stops the boot. In user mode no Proc reaches the engine and the shared token is never accepted (E6).
- First administrator: `RAILS_ENV=... bin/wms_bootstrap --issuer ISS --subject SUB --scope 1:1` (once; prints only ids; an already registered DB is never re-initialized). It gets scoped `USER_ADMIN` grants only.
- Account authority (D17): `create_user!`, `disable!`, `enable!` and `USER_ADMIN` grants need **global** authority (ACCOUNT_ADMIN). It is not a stored role: it exists only while the server setting `WMS_ACCOUNT_ADMINS` (JSON array of `[issuer, subject]` pairs, kept out of Git) lists the identity of an ACTIVE `wms_user`. Missing, malformed or disabled means every global operation is refused. A scoped `USER_ADMIN` may grant and revoke general roles on its exact (warehouse, owner) pair only. Nobody administers themselves. Global authority gives no business permission.
- Changing the global administrator (ops): (1) create the successor user with a current global administrator; (2) add its pair to `WMS_ACCOUNT_ADMINS` and restart; (3) `bin/wms_account_admin_status` must print `active` equal to the number you expect (it prints counts only); (4) only then remove the old pair. Never remove the last pair.
- Keep at least 2 active global administrators (ADR-DEV-029): `ruby bin/wms_account_admin_status` exits with status 1 when fewer than 2 are active. The last one cannot be disabled: nobody disables themselves, and two administrators disabling each other at the same time leave one. Going from 2 to 1 is allowed and raises the `wms.alarm` event `FEW_ACCOUNT_ADMINS`. Taking pairs out of `WMS_ACCOUNT_ADMINS` is not blocked: run the status command before and after every change.
- Recovery when no usable global administrator is left (ADR-DEV-029, server console): (1) in `WMS_ACCOUNT_ADMINS` add the new administrator's pair and take out every pair that cannot be used; (2) with the same environment run `RAILS_ENV=... ruby bin/wms_admin_recover --issuer ISS --subject SUB --operator STAFF_ID`; it creates the user or re-enables a DISABLED one, refuses with `ADMIN_EXISTS` while an active configured administrator exists (judged by the `WMS_ACCOUNT_ADMINS` of the shell that runs it, so it prevents mistakes and is not a security boundary: compare it with the setting of the running server first), and writes one audit row (`USER_CREATED`/`USER_ENABLED`, reason `ADMIN_RECOVERY`, channel `OPS`, the operator in `agent_id`); (3) restart the server; (4) as the new administrator, disable the lost accounts and add a second administrator. Grants are not restored. If the new pair belongs to a user who is already ACTIVE, step 1 and a restart are enough, but that leaves no audit row: keep the change record of the server setting. Whoever can run this controls all accounts, so restrict server access; the `--operator` value is what the person typed, not a verified identity.
- Duplicate source (D20): in `user` mode, `POST /api/v1/receipts` answers 409 `{"error":{"code":"SOURCE_CONFLICT"}}` when another request key already used the same `source_id`, whether the stored content was the same or different. No `line_no`, params or existing id is added. The engine's own `DUPLICATE_EVENT` / `EVENT_CONFLICT` stay in the ops log (`wms.business_rejection` event). `legacy` mode keeps both codes.
- Request key (D21): the client creates and stores `request_key` **before the first submit** and sends the same key, `source_id` and body again after a lost response (UUID v4 is recommended, an existing ERP key stays valid; no format is enforced and the server never makes a new key per call). For one key the server applies the replay rule first: no origin evidence, another user or a lost grant -> 403; the originator with the same body -> the stored result (200); the originator with a changed body -> 409 `REQUEST_CONFLICT`.
- Refusal records (D18/D19): only permission or duty refusals write an `AUTH_AUDIT` `DENIED` row (one per refused attempt, after the business transaction ended). Business failures and system faults go to the ops log (`wms.business_rejection`, `wms.system_fault`); a failed refusal-audit write raises the `wms.alarm` event `DENIED_AUDIT_WRITE_FAILED` and keeps the original refusal. Connecting these events to a real alerting channel is an operations task and is not done here.
- P09-02 document paths (POST only, command fixed by path on the server): `/api/v1/inbound-orders` INBOUND_REGISTER, `/api/v1/arrivals` ARRIVAL_REGISTER, `/api/v1/inbound-inspections` INSPECTION_REGISTER, `/api/v1/custody-returns` CUSTODY_RETURN. legacy mode allows them through `AccessPolicy::ALLOWED_CODES`; user mode needs INBOUND (plan, arrival, inspection) or RETURNER (return) on the exact pair. A null `inbound_line_id` answers 422 `PLAN_REQUIRED`, another pair's reference 403 `SCOPE`, a duplicate document number or active inspection portion 409 `DOCUMENT_CONFLICT` (proposals of the API contract, to be confirmed). Contract: `docs/20-spec/PRJ-001-P09-02-API.md`, result: `docs/50-results/PRJ-001-P09-02-result.md`.
- P09-05 write paths (ADR-DEV-031; POST only, user mode only, legacy answers 403 `FORBIDDEN`): `/api/v1/putaway-tasks` PUTAWAY_TASK_CREATE and `/putaways` PUTAWAY_EXECUTE (PUTAWAY), `/outbound-orders` OUTBOUND_REGISTER, `/reservations` STOCK_RESERVE and `/allocations` STOCK_ALLOCATE (OUTBOUND), `/pick-tasks` PICK_TASK_CREATE and `/picks` PICK_EXECUTE (PICKER), `/outbound-checks` OUTBOUND_CHECK and `/shipments` SHIP_CONFIRM (SHIPPER), `/stock-holds` STOCK_HOLD and `/hold-releases` RELEASE_HOLD (HOLDER). `putaway-tasks` and `pick-tasks` take one line (400 `LINES`); the flat commands take no `lines`. A number of a pair where the caller holds no role answers like a missing one (404). No verifier is configured outside the test environment, so these paths succeed only in tests. Contract: `docs/20-spec/PRJ-001-P09-05-API.md`, result: `docs/50-results/PRJ-001-P09-05-result.md`.
- The production identity verifier is not decided; only `Wms::Auth::TestVerifier` (test environment) exists. Until one is configured, user mode answers 503 `AUTH_NOT_CONFIGURED`.
- Existing SQLite files: `ruby ../prj001/bin/auth_upgrade.rb --check|--apply DBFILE` (backup first, see the AUTH-04 task).
- P09-03 evidence paths (user mode only; legacy answers 403 `FORBIDDEN` on all four): `POST /api/v1/count-evidences` (register, COUNTER), `POST /api/v1/count-evidences/:id/approve` (SUPERVISOR), `POST /api/v1/count-evidences/:id/cancel` (CANCELLER, body `{"reason": "COUNT_ERROR"}`), `GET /api/v1/audit-events?warehouse_id=&owner_id=` (AUDITOR of that pair; optional `kind`, `evidence_id`, `from`, `to`, `limit` 1-200 default 50, `before_id`; at most 31 days; 16 fields; no identity text). Actor, approver, canceller, grant, business day and the (warehouse, owner) pair are never read from the request (`UNKNOWN_PARAM`). A target that does not exist, or a pair where the caller holds no role at all, answers 404 `NOT_FOUND` (the `DENIED` audit row of the service stays); another role of the pair answers 403 `DENIED`. Approve and cancel resent by the same user with the same result answer 200 without writing. BUSY is retried at most 3 times per service call. A refused audit read writes one `DENIED` row (`AUDIT_READ`) in its own transaction; a successful read writes nothing. Contract: `docs/20-spec/PRJ-001-P09-03-API.md`, result: `docs/50-results/PRJ-001-P09-03-result.md`.
