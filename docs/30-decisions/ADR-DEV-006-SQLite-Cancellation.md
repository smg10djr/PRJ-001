---
id: ADR-DEV-006
project: PRJ-001
status: approved
date: 2026-12-17
---
# SQLite 신규 실습 DB의 취소 수량 비교

사용자가 반출지시와 작업 상세의 취소 관련 CHECK 두 비교식 변경을 승인했다. [ADR-DEV-005](ADR-DEV-005-Quantity-Rounding.md)의 소수 셋째 자리 비교 기준을 적용한다. 기존 SQLite 파일 및 PostgreSQL에는 적용하지 않는다.

|신규 DB 생성 파일|대상|변경한 상한 비교|
|---|---|---|
|app/prj001/db/01_schema.sql|outbound_line|ROUND(issued_qty + cancelled_qty - request_qty, 3) <= 0|
|app/prj001/db/02_lab.sql|warehouse_task_line|ROUND(completed_qty + cancelled_qty - request_qty, 3) <= 0|

0.3 중 0.1 처리 후 0.2 취소 시 SQLite REAL 계산 오차로 기존 검사가 실패했다. 변경 후 정상 저장되며 동일 조건에서 취소 0.201은 두 테이블 모두 직접 SQL로도 거절된다. 음수 금지와 엔진 입력 정밀도는 유지한다. 비교식은 입력 소수 자릿수 제한을 대신하지 않는다. [검증 결과](../50-results/PRJ-001-P05-result.md)
