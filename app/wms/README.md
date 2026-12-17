# PRJ-001 WMS (Rails 8.0.2, SQLite)

P09 Rails app. It runs the inventory engine in [app/prj001](../prj001) inside the same process. Scope and rules:
[P09-01 task](../../docs/40-tasks/PRJ-001-P09-01.md), [P09 engine rules E1~E5](../../docs/40-tasks/PRJ-001-P09.md).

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

The ids above are placeholders. A receipt needs an arrival line and a passed inspection, and this app has
no API to create them yet (later P09 steps). `test/support/wms_test_database.rb#prepare_receipt_basis`
shows how to register them through the engine's own documents.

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
- First administrator: `RAILS_ENV=... bin/wms_bootstrap --issuer ISS --subject SUB --scope 1:1` (once; prints only ids). Recovery after losing the only administrator: separate procedure needed, not decided.
- The production identity verifier is not decided; only `Wms::Auth::TestVerifier` (test environment) exists. Until one is configured, user mode answers 503 `AUTH_NOT_CONFIGURED`.
- Existing SQLite files: `ruby ../prj001/bin/auth_upgrade.rb --check|--apply DBFILE` (backup first, see the AUTH-04 task).
