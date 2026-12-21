# WMS-REPORT-01 · 창고와 화주별 업무 집계

2026-12-21 · 입고, 실사, 출고를 각각 한 건씩 선정해 [업무 엔진](../../app/prj001/lib/business_engine.rb)에서 [WarehouseReports](../../app/prj001/lib/warehouse_reports.rb)를 사용할 수 있도록 했다. 기존 전표와 [실사 증빙](../wiki/업무/재고실사.md)을 읽는다. 호출자는 권한을 확인한 창고와 화주 번호를 모두 전달한다. 내부 Ruby 조회 기능이며 별도 화면이나 외부 API는 이번 범위에서 제외했다.

| 요구사항 | 시험 | 기대값과 SQLite 결과 |
|---|---|---|
| WR-01 입고 전표별 확정 수량 | [test_ex8_06_two_products_one_receipt](../../app/prj001/test/receipt_document_test.rb) | 두 행의 수량 40과 30을 전표별로 합산해 70 확인 |
| WR-02 용도별 승인 대기 증빙 건수 | [test_register_derives_facts_and_is_idempotent_by_source](../../app/prj001/test/count_evidence_test.rb) | 같은 증빙 재전송 후 MISSING 1건, 승인 완료 건 제외 |
| WR-03 출고 주문 행별 누적 출고량 | [test_complete](../../app/prj001/test/shipping_test.rb) | 두 차례 출고한 한 행의 합계 80 확인 |

세 조회 모두 창고 또는 화주가 다르면 빈 결과를 반환했다. 입고·출고량은 전표에 기록된 누계다. 취소나 후속 조정이 반영된 현재고는 [재고관리](../wiki/업무/재고관리.md)를 참조한다.

app/prj001에서 다음 명령으로 Minitest 88건, 검증 1,109개를 실행했다. 실패·오류·건너뜀은 모두 0건이다. 새 집계의 검증 범위는 SQLite이며 화면 접근 권한과 운영 데이터 규모의 성능은 별도 검증 대상이다.

```sh
bundle exec ruby -Itest -e "require 'receipt_document_test'; require 'count_evidence_test'; require 'shipping_test'"
```

[위키 운영지침](../wiki/운영지침.md)과 [지식 지도](../wiki/index.md)를 참조해 재고관리와 개발현황에 반영했다.
