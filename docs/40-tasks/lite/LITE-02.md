status: DONE
id: LITE-02
base: 1787213076ab806e76b5e6373f1dec83ef96f1fb
target: app/prj001/lib/warehouse_reports.rb
test: app/prj001/test/unshipped_outbound_test.rb
retries: 3

# 출고 주문 행별 미출고 수량 조회

## 요구사항
`BusinessEngine::WarehouseReports`에 `unshipped_by_order_line` 메서드 하나를 추가한다(기존 `shipped_by_order_line`, `pending_inbound_by_line`의 명명을 따른다). 생성자(`warehouse_id:`, `owner_id:` 양의 정수 검사, 위반 시 `Error "ID"`)와 `@scope`는 그대로 쓴다. 호출마다 DB를 읽고 `{ outbound_line_id => 미출고 수량 }` 해시를 반환한다. 수량은 `BigDecimal`이며 비교는 소수 3자리 기준이다(ADR-DEV-005).

데이터 연결(db/01_schema.sql, db/10_shipping.sql, lib/shipping.rb 확인):
- 요청: `outbound_line.request_qty`(0 초과). 범위는 `outbound_line.warehouse_id`, `owner_id`로 한정한다. 이 두 열은 `outbound_order`와 복합 FK로 같은 값이 보장되므로 `outbound_order` 조인은 필요 없다.
- 출고 확정: `shipment_line.ship_qty`. 연결은 `shipment_line.outbound_line_id = outbound_line.outbound_line_id`다(인덱스 `ix_ship_line_order`). `shipment_line`은 `SHIP_CONFIRM` 처리에서 `shipment.status = 'CONFIRMED'`와 함께 같은 트랜잭션으로만 만들어지고(shipping.rb:84-86), 취소·상태 열이 없다. 따라서 `shipment_line` 전부가 확정 출고이며 `shipped_by_order_line`과 같은 기준이다.
- 미출고 = 요청 − 같은 줄의 `shipment_line.ship_qty` 합계 − `outbound_line.cancelled_qty`(취소분). 출고가 여러 건(분할 출고)이면 합산한다. 요청 80·출고 30·취소 50이면 미출고 0이므로 결과에서 제외한다.
- `outbound_line.issued_qty`는 캐시 열이므로 쓰지 않는다. 원천인 `shipment_line` 합계를 쓴다(`v_ship_errors`의 `ISSUED` 규칙이 둘의 일치를 검산한다).

수치 예(EX-007 출고 시나리오, 요청 80):
- 요청 80, 출고 30이면 미출고 50.
- 요청 80, 출고 전이면 미출고 80(요청 전량).
- 요청 80을 30, 50으로 나눠 출고하면 두 건을 합산해 80, 미출고 0이므로 이 줄은 결과에서 제외한다.
- 요청 80, 출고 합계가 85(요청 초과)이면 미출고 −5이므로 결과에서 제외한다(음수 보정 후 제외).
- 줄이 두 개(요청 80 → 출고 30, 요청 50 → 출고 전)면 `{줄1 => 50, 줄2 => 50}`.

유지할 규칙:
- 읽기 전용이다. DDL, 스키마, 엔진, 기존 메서드(`received_by_receipt`, `shipped_by_order_line`, `totals`, `pending_inbound_by_line`)는 바꾸지 않는다.
- 다른 창고 또는 다른 화주의 줄은 결과에 나오지 않는다.
- 미출고 0 이하(음수 포함)는 결과에서 제외한다. LITE-01과 같은 규칙이다.
- SQL-01: `outbound_line`의 창고·화주 키로 범위를 한정한다. SQL-08: 한 번의 `outbound_line LEFT JOIN shipment_line ... GROUP BY outbound_line_id` 쿼리로 구하고 줄마다 조회하지 않는다(N+1 금지). 요청 − 출고 계산과 `HAVING ROUND(request_qty - cancelled_qty - COALESCE(SUM(ship_qty),0), 3) > 0` 필터는 DB에서 수행한다. SQL-05: 운영 데이터를 Ruby로 통째로 적재해 비교하지 않는다. 호출당 SQL 수는 줄 수와 무관하게 상수여야 한다. 수량은 `ROUND(...,3)` 후 `BigDecimal(qty.to_s)`로 변환한다.

## 파일 범위와 시험 등록
- `target`은 `app/prj001/lib/warehouse_reports.rb` 1개, `test`는 신규 `app/prj001/test/unshipped_outbound_test.rb` 1개다. 준비는 `shipping_test.rb`의 `setup`(스키마 `01_schema 02_lab 03_masters 07_documents 10_shipping`)와 `ship_lab.rb`의 `prepare`/`partial`/`ship`/`exercise_ship`를 쓴다.
- 신규 시험 파일은 `a7_test.rb`의 `require_relative` 목록에 한 줄 등록해야 `ruby bin/check.rb`에 포함된다(LITE-01이 `pending_inbound_test`를 등록한 방식, test-writer.md 절차). 이 한 줄 등록은 `target`/`test` 외 변경이지만 등록 목적에 한정한 허용 범위로 본다. 그 밖의 `a7_test.rb` 내용은 바꾸지 않는다.

## 시험 항목
- [x] T1 정상: 창고 1, 화주 1에서 요청 80인 줄에 `partial`로 첫 출고(`ship(15)`, 30)까지 처리하면 `unshipped_by_order_line`이 `{@ol => 50}`을 반환한다.
- [x] T2 경계 출고 전: 요청 80을 `register_allocation`(출고 등록·예약·할당)까지만 하고 출고하지 않으면 `{@ol => 80}`을 반환한다.
- [x] T3 경계 분할 출고: 30, 50으로 두 번 출고(`exercise_ship`)하면 합계 80이 되어 결과에 그 줄의 키가 없다(미출고 0은 제외). 두 번째 출고 직전(합계 30)에는 50이다.
- [x] T4 경계 초과분(음수): T3 완료 데이터에서 `shipment_line`에 `ship_qty` 5를 SQL로 직접 추가(요청 80, 출고 합계 85)한 뒤 호출하면 결과에 그 줄의 키가 없고 음수 값이 나오지 않는다. 직접 추가가 FK·제약으로 불가능하면 그 사유를 결과에 적고 이 항목은 산술 확인용 SQL 시험으로 대체한다.
- [x] T5 다중 줄: 한 출고 문서의 두 줄(요청 80 → 출고 30, 요청 50 → 출고 전)이 `{줄1 => 50, 줄2 => 50}`으로 반환된다.
- [x] T6 소수 수량: 요청 1.000을 0.333, 0.333으로 두 번 출고한 상태에서 `BigDecimal("0.334")`를 반환한다(`ROUND(...,3)`, 부동소수 오차 방지). 엔진 경로로 만들 수 없으면 SQL로 `shipment_line`을 직접 넣어 확인한다.
- [x] T7 범위 격리: T1 데이터에서 `warehouse_id: 2, owner_id: 1`과 `warehouse_id: 1, owner_id: 2`로 만든 인스턴스는 빈 해시를 반환한다. 다른 창고·화주에 만든 출고 줄은 창고 1·화주 1 결과에 나오지 않는다.
- [x] T8 거절: `WarehouseReports.new(warehouse_id: 1, owner_id: nil)`, `warehouse_id: 0`, `owner_id: -1`, `warehouse_id: "1"`은 `Error`를 일으킨다.
- [x] T9 읽기 전용·SQL 수: 호출 전후 전체 테이블 스냅샷(`shipping_test.rb`의 `snapshot` 방식)이 같다. 줄이 1개일 때와 5개일 때 `unshipped_by_order_line` 호출의 SQL 수가 같다(`ActiveSupport::Notifications`의 `sql.active_record` 구독, SCHEMA·트랜잭션 제외).
- [x] T10 기존 메서드 유지: T1 데이터에서 `shipped_by_order_line`은 `{@ol => 30}`, `totals[:shipped]`는 30을 그대로 반환하고, `pending_inbound_by_line`, `received_by_receipt`는 시그니처와 반환이 변하지 않는다(입고 데이터 없으면 빈 해시).
- [x] T12 취소 반영: 요청 80에 30을 출고하고 `OUTBOUND_CANCEL`(엔진 경로, 불가하면 SQL로 `cancelled_qty` 설정)로 50을 취소하면 그 줄의 키가 없다. 취소 20만 한 경우(요청 80·출고 30)는 `{@ol => 30}`이다.
- [ ] T11 회귀: `app/prj001`에서 `ruby bin/check.rb`가 통과한다. EX-007 행 수와 원장·잔액 불변식은 변하지 않는다. 신규 시험 파일이 `a7_test.rb`에 등록되어 실행된다.

## 확인 필요 (사용자 승인 답)
1. 승인: 취소분(`cancelled_qty`)을 미출고에서 뺀다. 취소 시험 T12를 추가했다.
2. 승인: 미출고 0 이하는 결과에서 제외한다.
3. 승인: 음수는 오류 없이 제외한다.
4. 승인: 키는 `outbound_line_id`로 충분하다.
5. 승인: `shipment_line` 전체를 확정 출고로 본다(`shipped_by_order_line`과 동일). 향후 출고 취소·반품 상태가 생기면 집계 기준을 다시 정한다.

6. 사용자 승인(2026-12-23)으로 별도 worktree에서 기존 초안을 마무리한다. 작업 일지, 위키, 원격 반영은 미루며 결과는 여기 기록한다. 푸시, PR, 병합 금지.
7. T6는 요청량 사후 변경 없이 엔진으로 출고하고 v_invariant_errors 0건 확인. T9는 5줄에서도 outbound_order, outbound_line 포함 전체 스냅샷 비교.
8. 필수 검사 ruby bin/check.rb --fast, ruby test/unshipped_outbound_test.rb -n "/test_t[0-9]/", ruby bin/check.rb --only a7,invariants,precision. T11 전체 검사도 실행하고 main의 기존 Rails 실패 2건(WmsMcpServerTest, Ui::ProposalConfirmTest)과 비교한다. 신규 실패 불허. PostgreSQL 환경 없으면 미검증. DDL, SQL 파일, 검산 완화, 과거 자료 변경, bin/a7.rb 및 bin/crosswalk.rb 실행 금지.

## 결과
2026-12-23 사용자 요청으로 Claude 한도 도달 후 Codex 작업자로 교체. Codex 주 세션이 17ee6520fcb51eabc3c770ff43fb314f290b8cf1에서 직접 검증했다. 수정 요청 0회. 승인한 신규 실패 0건 기준 충족. T11 전체 통과는 미달이다.

- 변경 파일은 위 target, test, app/prj001/test/a7_test.rb(등록 한 줄)와 이 작업서다.
- app/prj001에서 ruby bin/check.rb --fast 통과. EX-007 28표 78행, STEP 00~20 불변식 통과.
- ruby test/unshipped_outbound_test.rb -n "/test_t[0-9]/" 통과. T1~10 및 T12 13건 51단언. T6 요청 1.000에서 0.333씩 2회 출고 후 BigDecimal 0.334, v_invariant_errors 0건. T9 1행 및 5행 각각 전체 테이블 불변, 호출당 SQL 1회.
- ruby bin/check.rb --only a7,invariants,precision 통과. A7 179건 2253단언, 정밀도 5건 184단언.
- T11 ruby bin/check.rb 종료 1. 21묶음 통과, Rails 462건 중 main과 같은 2건 실패(WmsMcpServerTest의 Ruby 3.4 경고, Ui::ProposalConfirmTest의 로그 공백). 신규 실패 0건. DATABASE_URL 미설정으로 pg_engine, pg_rails, sv03_pg, sv05_pg, sv06_pg 미검증. PostgreSQL 잠금·동시성 미확인.
- 로컬 후보만 생성했다. 작업 일지와 위키 반영은 보류했다.
