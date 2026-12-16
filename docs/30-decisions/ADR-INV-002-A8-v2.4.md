---
project: PRJ-001
id: ADR-INV-002-A8-v2.4
status: accepted-design-direction
version: '2.4'
---
# ADR — A8 사건 중심 모델 V2.4 채택

사용자 요청에 따라 V2.4를 설계 기준으로 채택한다. 기존 [[ADR-DB-001-A8]]의 8개 저장 아키텍처 및 물리 원장 분리를 유지하며 사건 관리 범위만 확대한다.

| 결정 | 반영 내용 | 상태 |
|---|---|---|
| D24-01 | 모든 확정 재고 상태 변경 업무의 WORK_EVENT 생성 | 채택 |
| D24-02 | 원장 0..N, 수불 유형만 원장 필수 | 채택 |
| D24-03 | 확보 이력 EVENT_ID 필수 | 채택 |
| D24-04 | 확보 이력 COMMAND_ID 제거, UK(EVENT_ID,SEQ_NO) | 이번 개정의 상세 설계 선택 |
| D24-05 | HOLD/RELEASE_HOLD 사건 기록 | 채택 |
| D24-06 | WORK_EVENT에 HOLD_ID, HOLD_QTY_DELTA | 이번 개정의 상세 설계 선택 |
| D24-07 | 별도 STOCK_HOLD_TXN 미도입, 보류 전량 해제 정책 | 초기 범위 |
| D24-08 | A8 8개 테이블 유지 | 채택 |

STOCK_HOLD의 기존 등록/해제 명령 FK는 호환성을 위해 보존하고 사건과의 일치를 검증한다. SEQ_NO는 기존 실제 DDL 이름을 유지한다. 기존 사건 ID E01~E07을 유지하여 EX-007 정답과 대조하기 쉽게 E08~E11을 추가한다. ID는 발생 순서가 아니다. 이러한 상세 선택은 사용자에게 명시하며 운영 구현 전 검토한다.

현행 기준: [[PRJ-001-Inventory-Engine-v2.4]], [[PRJ-001-Integrated-ERD-v2.1]], [[PRJ-001-EX-007-Full-Data-Simulation-v2.1]]. 반입 V1.2 승인 유지, 반출 V1.4 및 공통작업 제안 유지. 실제 Oracle 19c/Rails 8, 동시성·성능, 부분 보류 해제 및 역분개 미검증. 이전 문서는 역사본으로 보존한다.
