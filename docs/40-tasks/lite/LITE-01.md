status: DONE
id: LITE-01
base: 2d99fda4c47c44c389d9fb9d720b6440dfe9214d
target: app/prj001/lib/warehouse_reports.rb
test: app/prj001/test/pending_inbound_test.rb
retries: 2

# 입고 예정 대비 미입고 수량 조회

## 요구사항
`BusinessEngine::WarehouseReports`에 `pending_inbound_by_line` 메서드 하나를 추가한다. 생성자(`warehouse_id:`, `owner_id:` 양의 정수 검사, 위반 시 `Error "ID"`)와 `@scope`는 그대로 쓴다. `received_by_receipt`처럼 호출마다 DB를 읽고 `{ inbound_line_id => 미입고 수량 }` 해시를 반환한다. 수량은 `BigDecimal`이며 비교는 소수 3자리 기준이다(ADR-DEV-005).

데이터 연결(db/02_lab.sql, db/07_documents.sql 확인):
- 예정: `inbound_line.plan_base_qty`. 범위는 `inbound_order`의 `warehouse_id`, `owner_id`로 한정한다.
- 확정 입고: `receipt_line.confirmed_qty`. 연결 경로는 `inbound_line` ← `arrival_line.inbound_line_id` ← `receipt_line.arrival_line_id`다. `receipt_line.inspection_id`는 같은 `arrival_line`을 가리키므로 따로 거치지 않는다.
- 미입고 = 예정 − 같은 줄의 확정 합계. 입고 줄이 여러 건이면 합산한다.

수치 예:
- 예정 100, 확정 70이면 미입고 30.
- 예정 100, 도착·검수·확정 전이면 미입고 100(예정 전량).
- 예정 100을 확정 40과 30으로 나눠 받으면 미입고 30.
- 예정 100, 확정 100이면 미입고 0. 이 줄은 결과에서 제외한다.
- 줄이 두 개(예정 100 → 확정 70, 예정 50 → 미확정)면 `{줄1 => 30, 줄2 => 50}`.

유지할 규칙:
- 읽기 전용이다. DDL, 스키마, 엔진, 기존 메서드(`received_by_receipt`, `shipped_by_order_line`, `totals`)는 바꾸지 않는다.
- 다른 창고 또는 다른 화주의 줄은 결과에 나오지 않는다.
- SQL-01: `inbound_order`의 창고·화주 키로 범위를 한정한다. SQL-08: 줄별 합계는 `group(:inbound_line_id)` 한 번의 그룹 집계로 구하고 줄마다 조회하지 않는다(N+1 금지). SQL-05: 운영 데이터를 Ruby로 통째로 적재해 비교하지 않는다. 호출당 SQL 수는 줄 수와 무관하게 상수여야 한다.

## 시험 항목
- [x] T1 정상: 창고 1, 화주 1에서 예정 100인 줄을 INBOUND_REGISTER → ARRIVAL_REGISTER → INSPECTION_REGISTER(pass 100) → RECEIPT_CONFIRM(confirmed 70)으로 처리하면 `pending_inbound_by_line`이 `{inbound_line_id => 30}`을 반환한다. 준비는 `receipt_document_test.rb`의 `prepare`/`doc`을 참고한다.
- [x] T2 경계 미확정: 예정 100을 등록만 한 줄(도착 없음)은 100을, 도착·검수까지만 하고 확정하지 않은 줄도 100을 반환한다.
- [x] T3 경계 분할 입고: 예정 100의 한 줄을 확정 40, 30으로 두 번 나눠 받으면 30을 반환한다(합산 확인).
- [x] T4 경계 전량 입고: 예정 100, 확정 100이면 결과에 그 줄의 키가 없다(미입고 0은 제외).
- [x] T5 다중 줄: 한 입고 문서의 두 줄(예정 100 → 확정 70, 예정 50 → 미확정)이 `{줄1 => 30, 줄2 => 50}`으로 반환된다.
- [x] T6 범위 격리: T1 데이터에서 `warehouse_id: 2, owner_id: 1`과 `warehouse_id: 1, owner_id: 2`로 만든 인스턴스는 빈 해시를 반환한다. 다른 창고·화주에 만든 입고 줄은 창고 1·화주 1 결과에 나오지 않는다.
- [x] T7 거절: `WarehouseReports.new(warehouse_id: 1, owner_id: nil)`, `warehouse_id: 0`, `owner_id: -1`, `warehouse_id: "1"`은 `Error`를 일으킨다.
- [x] T8 읽기 전용·SQL 수: 호출 전후 전체 테이블 스냅샷(`receipt_document_test.rb`의 `snapshot` 방식)이 같다. 줄이 1개일 때와 5개일 때 `pending_inbound_by_line` 호출의 SQL 수가 같다(`ActiveSupport::Notifications`의 `sql.active_record` 구독, SCHEMA·트랜잭션 제외).
- [x] T9 기존 메서드 유지: T1 데이터에서 `received_by_receipt`는 `{receipt_id => 70}`을 그대로 반환한다.
- [x] T10 회귀: `app/prj001`에서 `ruby bin/check.rb`가 통과한다. EX-007 행 수와 원장·잔액 불변식은 변하지 않는다.

## 확인 필요 (사용자 결정 반영, 2026-12-21)
1. 미입고 0인 줄은 결과에서 제외한다.
2. 음수(예정을 입고량 아래로 낮춘 경우)는 0으로 보정하며, 0이면 제외한다. 시험은 evise 가능 여부를 확인해 가능하면 항목을 추가하고, 불가능하면 그 사유를 결과에 적는다.
3. 계획 외 도착은 이번 범위에서 제외한다.
4. 키는 inbound_line_id로 충분하다.

## 결과
- 개발: `WarehouseReports#pending_inbound_by_line` 추가. 시험 `pending_inbound_test.rb` 12건, `a7_test.rb`에 등록.
- Codex 검토 3회(읽기 전용, 한도 해제 후 실행):
  1. BLOCKER 5건: Ruby에서 예정·확정 해시 대조(SQL-05/08), T6 격리 시험 부족, T9 전표 ID 미검증, 음수 시험의 포괄 rescue, 소수 수량 시험 부재. → DB 측 LEFT JOIN 한 번으로 계산하도록 구현 변경, 시험 보강(소수 0.666+0.333, 같은 인스턴스 재조회).
  2. BLOCKER 2건: T6 단언 약함, 기록 불일치. → 외부 범위 줄 ID와 수량 55까지 대조, 기록 갱신.
  3. **BLOCKER 없음.** 재시도 한도(검토 1회)를 넘어 3회 검토했다.
- 시험(직접 실행): 단독 12 runs, 25 assertions, 0 failures. `ruby bin/check.rb` CHECK PASS (22 steps). PostgreSQL 5단계(pg_engine, pg_rails, sv03_pg, sv05_pg, sv06_pg)는 DATABASE_URL 없어 미실행 — PostgreSQL 잠금·동시성은 검증하지 않았다.
- 음수 보정: 도착 줄이 있으면 `INBOUND_REVISE`가 `ALREADY_ARRIVED`로 거절되어(documents.rb:242) 업무 경로로는 만들 수 없다. 시험은 SQL UPDATE로 산술만 확인한다.
- 수량은 SQLite 부동소수 오차를 피하려 `ROUND(...,3)` 후 `BigDecimal`로 변환한다.
- 상태: DONE. 병합은 사용자 승인 후.