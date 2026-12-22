---
project: PRJ-001
status: draft
updated: 2026-12-22
---
# RPT-02 · WarehouseReports#totals 합계 회귀시험

[작업 일지](PRJ-001-Work-Log.md) · [개발현황](../wiki/프로젝트관리/개발현황.md) · [시험 소스](../../app/prj001/test/auto_cases/warehouse_reports_totals_test.rb) · 기능 [PR #82](https://github.com/smg10djr/PRJ-001/pull/82)(RPT-01)

2026-12-22 · PRJ-002 작업서 V1.0의 TEST-08. RPT-01로 병합된 `totals`에 시험이 없었고, 후속 시험 RPT-02B는 구독 한도로 멈췄다(PRJ-002 기록). AUTO-18 자동 생성 결과가 아니라 Claude Code가 직접 작성한 시험이다. 업무 소스, 스키마, CI는 바꾸지 않았다.

## 시험 내용

입고·출고·증빙은 모두 엔진 명령(입고 예정 → 도착 → 검수 → 확정 → 적치 → 출고 예정 → 예약 → 할당 → 피킹 → 피킹 부족 → 출고 검수 → 출고 확정)과 `CountEvidenceStore`로 만든다. 다른 창고·화주의 마스터 행은 `labs/sql_verification/sv06`과 같은 방식으로 넣었다. 모의 반환은 쓰지 않는다.

| 사례 | 입력 | 기대 | SQLite | PostgreSQL 19.0 |
|---|---|---|---|---|
| 빈 범위 | 업무 행 없음 | received·shipped·pending_evidence 모두 정수 0 | 통과 | 통과 |
| 정상 합계 | 입고 확정 4+6, 출고 확정 2+1, PENDING 증빙 MISSING 2 + SHORTAGE_COUNT 1 | 정수 10, 3, 3. 목적별 조회가 `{"MISSING"=>2, "SHORTAGE_COUNT"=>1}`(Integer) | 통과 | 통과 |
| 범위 분리 | 창고 2·화주 1, 창고 1·화주 2에 같은 흐름 추가 | 기존 합계 불변, 다른 범위도 각각 10, 3, 3 | 통과 | 통과 |
| 상태 필터 | 같은 범위에 APPROVED 1, CANCELLED 1 추가 | 대기 합계 3 유지, 상태별 건수 3·1·1 | 통과 | 통과 |

마지막에 `v_invariant_errors`가 비어 있음을 확인한다. `CountEvidenceStore.available?`가 참인지 먼저 단언한다.

## 실행 명령과 결과

`app/prj001`에서 실행했다. PostgreSQL은 이 PC의 PostgreSQL 19.0 시험 클러스터이고, 시험마다 임시 DB를 만들고 지운다(`test_pg/pg_support.rb`). 접속 정보는 적지 않는다.

| 명령 | 결과 |
|---|---|
| `ruby -Eutf-8:utf-8 -rbundler/setup test/auto_cases/warehouse_reports_totals_test.rb` | 2 runs, 31 assertions, 0 failures/errors/skips |
| 같은 명령 + `DATABASE_URL=postgres://…` `BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql` | 2 runs, 31 assertions, 0 failures/errors/skips (PostgreSQL 19.0) |
| `ruby bin/check.rb` | CHECK PASS, 23단계. 새 단계 `auto_warehouse_reports_totals_test` 포함. PostgreSQL 5단계는 SKIP |
| `DATABASE_URL=… ruby bin/check.rb --only pg_engine,pg_rails` | pg_engine 46 runs·672 assertions, pg_rails 20 runs·170 assertions 통과(PostgreSQL 19.0) |

검출력 확인(시험 후 원복): `status = 'PENDING'` 조건 삭제, 증빙 조회의 화주 조건 삭제, `COUNT(*)`를 문자열로 반환하도록 바꾼 세 변형 모두 SQLite와 PostgreSQL 19.0에서 실패했다.

## 확인한 사실과 한계

- PostgreSQL 19.0 + pg 1.7.1에서 `select_rows`의 `COUNT(*)` 값은 Integer로 돌아오고 `totals`는 정수 3을 낸다. RPT-01 기록의 미확인 항목(정수 변환)은 이 환경에서 확인됐다.
- CI의 PostgreSQL 작업은 `--only pg_engine,pg_rails`만 돌므로 이 파일은 CI에서 SQLite로만 실행된다. CI에서 PostgreSQL로도 돌리려면 `harness.yml`과 워크플로 변경이 필요하다. 이 작업 범위가 아니며 별도 결정 대상이다.
- `sum_to_integer`는 합산 뒤 `to_i`로 소수를 버린다. 정수 수량만 사용했으므로 절삭 정책은 시험하지 않았고 바꾸지 않았다.
- 재고 변경 명령의 중복 요청·실패 롤백·동시성은 이 시험의 대상이 아니다(조회 시험). 기존 시험이 담당한다.
- 독립 검토 전이다. 자체 검토는 독립 검토로 집계하지 않는다.

위키 참조: [운영지침](../wiki/운영지침.md)·[지식 지도](../wiki/index.md). 개발현황에 RPT-02 행을 추가했고, 다른 주제 페이지는 영향 없음.
