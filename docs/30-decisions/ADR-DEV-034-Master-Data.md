---
id: ADR-DEV-034
project: PRJ-001
status: approved
date: 2026-12-27
---
# 기준정보를 화면에서 등록·수정하고 상품·거래처·위치에 열 6개와 유일 인덱스 4개를 더한다

2026-12-27 사용자가 [설계안 V0.1](../20-spec/PRJ-001-MST-01.md)로 개발을 진행하라고 지시하고, 남은 선택은 묻지 말고 개발자가 결정하도록 맡겼다. 그래서 설계안 7절의 Q1~Q4는 적어 둔 추천안대로 확정한다. 각 질문을 사용자가 하나씩 고른 것은 아니다.

채택하지 않은 대안: 전체에서 하나뿐인 상품코드(다른 화주가 쓰는 코드가 드러난다), 전역 관리자만 등록, 도착 등록 때 LOT를 바로 만들기(도착 명령을 바꿔야 한다), 삭제 기능(지난 기록이 가리키는 행이 사라진다).

## 결정

1. 상품코드와 거래처코드는 화주 안에서, 위치코드는 창고 안에서, LOT 번호는 상품 안에서 겹치지 않는다. 최종 판단은 유일 인덱스가 한다.
2. 새 역할 `MASTER_MANAGER`(동작 `MASTER_WRITE`)가 등록·수정·사용중지를 한다. 창고·화주 쌍마다 부여한다. 조회는 `STOCK_READ` 그대로다. 시연 묶음 `demo-manager`에 넣는다.
3. LOT 번호는 상품 화면에서 미리 등록한다.
4. `app/prj001/db/18_master_data.sql`을 추가한다. `product.owner_id·active`, `party.owner_id·active`, `location.location_code·active`와 `uk_product_code·uk_party_code·uk_location_code·uk_lot_no`다. 기존 DDL 파일은 고치지 않았고 새 표와 트리거는 없다.
5. 새 상품의 가용재고 제어행은 엔진의 `BusinessEngine::StockControl.open!`만 연다. 없을 때 0으로 넣는 일만 하고 수량을 바꾸지 않는다.
6. 사용중지한 상품·거래처·위치는 새 예정·출고 지시·작업지시와 도착 도크에서 거절한다(`PRODUCT_STOPPED`, `PARTY_STOPPED`, `LOCATION_STOPPED`). `EngineGateway.execute` 한 곳에서 확인하므로 화면, API, AI 제안에 똑같이 적용된다. 엔진 명령과 계획서는 바꾸지 않는다.

## 영향

| 대상 | 영향 |
|---|---|
| 엔진과 EX-007 | 엔진 시험이 읽는 DDL은 그대로다. 18번 파일은 WMS만 읽는다 |
| 기존 시연 DB | 서버를 끄고 `ruby bin/rails wms:masters:install`을 한 번 실행한다. 백업 뒤 열만 더하고 행은 지우지 않는다. 실행 전에는 화면이 이 안내만 보여 준다 |
| 권한 정책 버전 | 역할 표가 바뀌어 `POLICY_VERSION`이 자동으로 바뀐다 |
| [통합 ERD V2.3](../25-model/PRJ-001-Integrated-ERD-v2.3.md) | "미정"이던 코드의 유일 범위를 1번으로 정한다. ERD 원본은 고치지 않았다 |

## 경계 / 알려진 결과

- 도착의 상품은 예정에서 이미 정해졌으므로 상품을 중지해도 도착과 입고 확정은 계속된다. 고르는 값인 도크만 확인한다.
- 중지 확인은 엔진 트랜잭션 직전에 한다. 확인과 실행 사이에 중지된 항목은 시작한 업무로 본다. 재고 정합성에는 영향이 없다.
- 창고·화주 추가는 제외한다. 새 쌍이 생기면 그 쌍의 권한이 없는 업무일 담당자가 마감하지 못한다.
- PostgreSQL에는 `db_pg/18_master_data.sql`로 같은 열과 인덱스를 둔다. 조회와 사용중지 거절은 PostgreSQL에서도 시험한다. 등록·수정 화면은 운영 이벤트(`sys_event`)와 단위 목록(`sys_code`)이 SQLite 전용이라 아직 PostgreSQL에서 쓸 수 없다.
