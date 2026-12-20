# SV-05·SV-06 독립 검토 반례 (Claude, 2026-12-20)

기준 커밋 `0204544`. 업무 소스·설계서·DDL·기존 시험은 고치지 않았다. `bin/check.rb`에 넣지 않는다(`cx_*`는 관찰된 문제를 단언한다). 문제가 고쳐지면 기대 동작으로 바꿔 정규 시험으로 옮긴다. 보고서: [SV-05·06 검토 001](../../../docs/70-review/claude/PRJ-001-SV-05-06-Design-Review-001.md).

| 파일 | DB | 시험 | 내용 |
|---|---|---|---|
| `counterexamples_test.rb` | SQLite 메모리 | `ok_01` | 반입 문서 경로(`receipt_document.rb`)에서 도착·검수 범위 열을 직접 바꾸면 `BASIS`가 ⑥보다 먼저 거절하고 전체 롤백 (R-05) |
| `counterexamples_pg_test.rb` | PostgreSQL(`prj001_t_*` 임시 DB) | `fixed_02` | R-01 수정 확인: `resolve_diffs!`가 이벤트 없는 키의 NO_HISTORY 차이를 고치기 전에는 해소하지 않고 마감도 `OPEN_DISCREPANCY`로 차단(수정 전에는 해소 1건·마감 통과가 관찰됐다) |

```powershell
cd app/prj001
ruby -Eutf-8:utf-8 -rbundler/setup ../labs/review_sv05_06/counterexamples_test.rb --seed 1234
$env:DATABASE_URL="postgres://postgres@localhost:5433/postgres"; $env:BUNDLE_GEMFILE="../wms/Gemfile"; $env:BUNDLE_WITH="postgresql"
ruby -Eutf-8:utf-8 -rbundler/setup ../labs/review_sv05_06/counterexamples_pg_test.rb --seed 1234
```

`DISCOVER=1`이면 단언 대신 관찰값을 출력한다. 변이(⑥ 삭제) 확인은 `git archive HEAD app`을 저장소 밖에 풀어 그 사본에서만 했다.
