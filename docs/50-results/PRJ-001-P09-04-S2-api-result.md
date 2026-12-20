---
project: PRJ-001
id: P09-04-S2-api-result
status: implemented
date: 2026-12-21
---
# P09-04 2단계 결과 · 조회 API 3개

[API 계약](../20-spec/PRJ-001-P09-04-API.md) · [시험표 IN04-01~33](../40-tasks/PRJ-001-P09-04-tests.md) · [ADR-DEV-023](../30-decisions/ADR-DEV-023-P09-04-Read-API-Screens.md). 브랜치 `p09-04-ui-stack`. 화면 3개와 AG Grid는 포함하지 않는다. 읽기 전용이며 엔진·DDL·`harness.yml`·CI는 바뀌지 않았다(diff 없음).

## 구현

| 경로 | 컨트롤러 | 조회 객체(화면과 공유, Q7) |
|---|---|---|
| `GET /api/v1/stock-availability` | `StockAvailabilityController#show` | `Wms::StockQuery.availability` |
| `GET /api/v1/stock-slices` | `StockSlicesController#index` | `Wms::StockQuery.slices` |
| `GET /api/v1/count-evidences` | `CountEvidenceListController#index`(기존 POST 컨트롤러와 분리) | `Wms::EvidenceListQuery.call` |

공통: `Api::V1::ReadRequest`(엄격한 쿼리 읽기, `Wms::Grants.open_for` 판정, 거절 시 403 `DENIED`), `Wms::ReadRefusal`(거절 감사 1행을 새 트랜잭션에서 쓰고 실패는 경보만, 동작 코드 `STOCK_READ`·`EVIDENCE_LIST`), `Wms::Qty`(소수 3자리 문자열). 기존 `AuditReadRefusal`·`audit-events`는 바뀌지 않았다. 증빙 목록은 `EVIDENCE_REGISTER`·`EVIDENCE_APPROVE`·`EVIDENCE_CANCEL`·`AUDIT_READ` 중 하나가 열려 있으면 허용한다.

## 시험 결과 (2026-12-21, Windows, SQLite)

| ID | 결과 | 비고 |
|---|---|---|
| 01~13 공통 | 통과 | legacy 403, 인증 401/403, `UNKNOWN_PARAM`(이름만), `FIELDS`, `ID`(9종+배열), `LIMIT`, 거절 감사 1행(채널 API), 성공 조회 감사 0, 없는 쌍 NULL, 쌍 격리 양방향, 전후 표 동일, 감사 쓰기 실패 주입(403 유지+경보), 외부 트랜잭션 500 |
| 14~18 가용량 | 통과 | 뷰 값과 같음, 404, 400, 음수 표시, 조회 SQL 1건. **17은 서식 시험용으로 `stock_avail_ctrl.unalloc_reserved_qty`를 시험 DB에서 직접 올렸다.** 엔진이 공급보다 많은 예약을 막아 Action으로는 음수를 만들 수 없다 |
| 19~25 재고 조각 | 통과 | 8개 필드, 필터, 커서(2건씩 끝까지), 기본 50, `hold_qty`=미해제 합, 다른 쌍 없음, 조회 SQL 2건(1행·3행 쪽 동일, N+1 없음) |
| 26~32 증빙 목록 | 통과 | 전 상태 내림차순, `status`·`purpose_code`(MISSING 실데이터 포함)·`product_id` 필터, `STATUS`·`PURPOSE` 400, 16열만(숨김 8열과 신원 원문 없음), 밀리→문자열·null·UTC 밀리초, 역할표(COUNTER·SUPERVISOR·CANCELLER·AUDITOR 허용, VIEWER만·부여 없음·INBOUND는 `EVIDENCE_LIST` 거절), 커서·쌍 격리 |
| 33 | 통과 | 기존 IN03 시험 전부 통과(`count-evidences` 경로 충돌 없음) |

시험 건수: `app/wms` 257 → 296건, 7682단언, 실패 0(신규 39건). `app/prj001`의 `ruby bin/check.rb` 15단계 통과, PostgreSQL `pg_rails` 20건 통과(이 구현은 SQLite에서 시험, PostgreSQL에서 새 경로는 시험하지 않음).

**기존 시험 두 곳을 승인된 범위만큼 고쳤다.** API 라우트 목록을 정확히 고정하는 `inbound_documents_lib_test`(IN02-11)와 `ui_stack_test`(S06)에 승인된 GET 3개를 추가했다. 검사 취지(목록이 정확하고 동적 경로 없음)는 그대로이며 기대값을 완화하지 않았다.

되돌림 확인(시험이 실제로 잡는지): 권한 확인 제거(4건 실패), 거절 감사 쓰기 제거(3건), 해제된 보류 포함(IN04-23), 보류 N+1(IN04-25), 화주 조건 제거(3건), `issuer` 열 노출(IN04-29), `AUDIT_READ` 제거(전체), VIEWER 추가(IN04-31), 상태 필터 무시(IN04-27), 밀리 변환 오류(2건) 모두 대응 시험이 실패했다.

## SQL 원칙(SQL-01·02·08·09·12) 기록 — SQLite `EXPLAIN QUERY PLAN`

| 조회 | 호출당 SQL | 계획 | 비고 |
|---|---|---|---|
| 가용량 | 1 (`v_availability`) | `stock_avail_ctrl`·`stock_slice`는 (창고, 화주, 상품) 인덱스 검색 | **뷰가 `v_hold_sum`을 만들 때 열린 보류 전체를 읽는다**(`MATERIALIZE v_hold_sum`, `p03_active_hold` 색인 훑기). 상품 키로는 제한되지 않는다. 규모는 미측정(SV-05 §5.2의 약 0.5초 관찰은 구획 9만 개 PostgreSQL) |
| 재고 조각 | 2 (쪽 + 그 쪽 id의 열린 보류) | 쌍·상품 인덱스 검색 + `ORDER BY`용 임시 정렬, 보류는 `ix_hold_slice` 검색 | 쪽 크기와 무관하게 2건. 쌍의 조각 전부를 읽고 정렬한다(쪽 한도는 결과 행에만 적용). 큰 쌍은 미측정 |
| 증빙 목록 | 1 | 쌍만 있을 때 `count_evidence` **전체 훑기**, `before_id`가 있으면 기본키 범위 | 쌍별 색인이 없다(P09-03 미결과 같음, P08). DDL은 바꾸지 않았다 |

미측정: 가용량·조각·증빙의 규모별 지연, PostgreSQL 계획. 시험 데이터는 3구획·4건 규모이며 성능 판정에 쓸 수 없다(SQL-12, P08).

## 한계·미검증

- 화면 3개(S1 재고, S2 증빙, S3 감사), AG Grid, 거절 감사의 `UI` 채널 확인(L11 나머지)은 다음 조각이다.
- 새 경로의 PostgreSQL 실행, 동시 호출, 큰 데이터 시험은 하지 않았다.
- 응답의 `available_qty`는 뷰의 `raw_available`이며 음수일 수 있다(계약대로 그대로 표시).
