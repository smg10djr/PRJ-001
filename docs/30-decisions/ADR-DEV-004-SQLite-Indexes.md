---
id: ADR-DEV-004
project: PRJ-001
status: approved
date: 2026-12-17
---
# P03-01-A · 부분 인덱스 3개 채택, 후보 트리거 28개 기각

사용자는 2026-12-17 인덱스 3개를 승인하고 트리거 28개를 거절했다. 906c341의 실험 결과와 실제 적용 결과를 구분한다. A7의 논리 엔터티, PK, FK, 컬럼과 기존 인덱스는 유지한다.

|이름|대상 키|대상 조건|목적|
|---|---|---|---|
|p03_no_lot|STOCK_SLICE(warehouse_id, owner_id, product_id, location_id, stock_status)|lot_id IS NULL|LOT 없는 동일 구획 중복 방지, UNIQUE|
|p03_pool|STOCK_COMMITMENT(outbound_line_id)|slice_id IS NULL|지시 상세별 미할당 확보 한 행, UNIQUE. 잔량 0행도 포함|
|p03_active_hold|STOCK_HOLD(slice_id)|released_at IS NULL|활성 보류 조회용 일반 인덱스. 여러 보류 허용|

[SQLite 초기 스키마](../../app/prj001/db/01_schema.sql)와 [이전 스키마용 설치 SQL](../../app/labs/p03_01/integrity.sql)에 동일하게 반영한다. 새 DB에 다시 설치하지 않는다. 기존 실험본에 포함됐던 트리거는 설치하지 않는다. 기존 회귀 테스트에서 장애를 주입하는 일시적인 장치는 업무 스키마에 배포되지 않는다.

## 이관 및 복구

1. 기존 DB는 사본을 확보하고 신규 쓰기를 멈춘 상태에서 작업한다. 저장소 변경으로 외부 DB가 자동 변경되지는 않는다.
2. [사전 검사](../../app/labs/p03_01/preflight.sql)와 PRAGMA foreign_key_check를 실행한다. 중복 행은 자동 삭제하지 않는다. 구획과 확보의 참조 관계 및 원장·잔액 대사를 거쳐 별도 정리한다.
3. 이전 SQLite 사본에서만 [설치기](../../app/labs/p03_01/install.rb)의 Integrity.install로 한 트랜잭션에서 적용한다. 기존 P03 실험 객체가 남았거나 정의가 충돌하면 중단하고 원본 사본을 확인한다.
4. 설치가 성공한 사본에서만 [원복 SQL](../../app/labs/p03_01/down.sql)을 한 트랜잭션에서 실행한다. 원복하면 두 중복 방지 제약도 사라진다.

## 남은 책임

원장 수정·삭제 및 사건 유형, 수량·취소 규칙은 이번 인덱스만으로 강제되지 않는다. 서비스 입력 검증과 대사, PostgreSQL 전환 시 권한·선언적 제약을 구분해 검토한다. 같은 지시 상세에 별도 LOT별 미할당 행을 도입하기 전 p03_pool의 업무키를 재검토한다. [검증 결과](../50-results/PRJ-001-P03-01-A.md)
