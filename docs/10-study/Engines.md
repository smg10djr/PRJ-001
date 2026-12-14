---
status: study
version: "1.0"
---
# Java와 Rails 구현 읽기

[Java 예제](../90-reference/PRJ-001-stock-engine-java.zip) · [Rails 모듈](../90-reference/prj001-inventory-v1-rails8.zip)

|읽는 순서|Java / Oracle|Rails / PostgreSQL|
|---|---|---|
|트랜잭션 진입|StockPostingService|stock_posting_service.rb|
|업무 로직|StockPostingEngine|stock_posting_engine.rb|
|출고 제한|StockRestrictionPolicy|stock_restriction_policy.rb|
|저장 계층|MyBatisStockStore와 StockMapper.xml|active_record_stock_store.rb|
|검증 출발점|EngineSelfTest와 OracleDemo|domain_test.rb와 posting_integration_test.rb|

C1 요청의 키를 선점하고, 구획을 확인하고, 현재고와 원장을 갱신하는 순서로 읽는다. 중복 재시도 때 기존 결과를 반환하는 지점과 원장 저장 실패 시 트랜잭션이 끝나는 지점을 표시한다. [[TASK-002]]의 T1~T6으로 동일 동작을 비교한다. Rails 묶음은 기존 앱에 넣는 모듈이다. 이 보관함에서 두 예제를 실행하거나 DB 동시성을 검증하지 않았다.

## 후속 연구

ERPNext Bin과 OFBiz InventoryItem 비교는 구획 한 행의 단위와 원장 연결을 질문으로 남긴다. 대화형 WMS 화면은 먼저 재고 조회 요청에 기준시각·위치별 수량 그리드를 반환하는 범위로 실험한다. 변경 요청은 별도 권한과 확인 절차를 설계한다. 두 주제의 비교 원문과 별도 UI 사양은 미수록이다.

[[00-Start|홈]]
