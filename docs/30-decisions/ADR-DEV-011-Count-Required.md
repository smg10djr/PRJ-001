---
status: approved
date: 2026-12-17
scope: integrated-model-delta-and-shortage-count
---
# ADR-DEV-011 · 실사 확정과 통합 모델

프로젝트 책임자가 다음 세 항목을 승인했다.

1. [통합 ERD V2.4](../25-model/PRJ-001-Integrated-ERD-v2.4.md)에 COUNT_EVIDENCE를 추가해 29개로 한다. A7 V2.6은 7개 유지, EX-007 V2.3은 28개·78행 유지.
2. 신규 SHORTAGE_COUNT 성공에는 등록·승인된 영속 증빙이 필수다. 공급자 미연결, 미등록 번호, 임의 승인만으로 성공하는 경로를 닫고 기존 성공 시험도 변경한다. 차이 0도 부모 사건에 1회 소비한다. [실행 작업서](../40-tasks/PRJ-001-P06-B-02-SC.md)를 따른다.
3. P09-02 전에 [AUTH-01 설계](ADR-DEV-012-AUTH-01.md)를 시작한다. 세부 정책·테이블·마이그레이션·서비스 구현은 별도 검토한다.

[ADR-DEV-008](ADR-DEV-008-Count-Out-Of-Range.md)의 범위 거절, [009](ADR-DEV-009-Count-And-Missing.md)의 적치 차단·감모 검증, [010](ADR-DEV-010-Count-Evidence.md)의 전량 소비와 권한 검사를 유지한다. 과거 성공을 소급 변경하거나 가상 승인 증빙을 만들지 않는다. 이번 결정은 기존 반출·공통작업 제안 전체를 승인하지 않는다.
