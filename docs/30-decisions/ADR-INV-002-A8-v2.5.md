---
project: PRJ-001
id: ADR-INV-002-A8-v2.5
status: revised-design-pending-physical-validation
---
# ADR — A8 V2.5 컬럼 중복 제거
기존 [[ADR-INV-002-A8-v2.4]] 사건 중심 A8을 유지한다. 사용자의 전체 중복 제거 요청에 따른 설계 개정. 제거 대상 5개 및 보존 사유는 [[PRJ-001-Column-Redundancy-Review-v1.0]]에 정의한다. 세부 선택(원천키 정규화, 상세 유형 제거, 보류 명령 경로, 캐시 유지)은 이번 개정안의 설계 판단이며 실제 DB 반영은 검증 이후 수행한다.

- WAREHOUSE_TASK_LINE.PRODUCT_ID 삭제: 필수 FROM_SLICE_ID로 조회.
- WORK_EVENT.SOURCE_SYSTEM 삭제: 명령의 발신 시스템 JOIN, SOURCE_KEY 전역 정규 키 UK로 사건 멱등성을 별도 보존.
- STOCK_HOLD.COMMAND_ID, RELEASE_COMMAND_ID 삭제: WORK_EVENT 경유.
- STOCK_COMMITMENT_TXN.TXN_TYPE 삭제: WORK_EVENT.EVENT_TYPE 경유, 사건 유형 혼합 금지.
- 복합 FK 및 실시간 집계 캐시를 위해 필요한 의도적 중복은 유지한다.
- 엔진 8개, 전체 기본 범위 29개, 관계 사전 68개. EX-007 수량·84행 유지. 통합 ERD v2.2와 엔진 v2.5, EX-007 v2.2로 개정. 반입 승인 및 반출/작업 제안 경계 유지.
- Oracle 19c 신규 스키마 DDL 및 조회 VIEW 개정. 실제 Oracle/Rails 검증 전, 운영 DB 마이그레이션 아님.
