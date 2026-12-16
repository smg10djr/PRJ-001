# ADR-INV-003 — A7 V2.6 통합원장

상태: 사용자 통합 요청에 따른 설계 채택, Oracle/Rails 물리 구현 검증 전. 기존 A8 V2.5 보존.

- STOCK_LEDGER 및 STOCK_COMMITMENT_TXN을 STOCK_LEDGER 1개로 통합. ON_HAND_DELTA와 COMMITMENT_DELTA는 서로 독립적인 차원. 이벤트 헤더 및 현재량/동시성 구조 유지.
- 확보 사유 및 기록 시각 보존, 이전 TXN_ID 참조는 전환 대응표. 단독·복합 FK와 NULL-safe 규칙 필요.
- A7 V2.6, 통합 ERD V2.3(28개), EX-007 V2.3(78행). 기존 Oracle DDL은 역사본; 새 DDL은 빈 테스트 스키마용 초안.
- 추가 축소 후보(단일 물류작업, 반출상세 VIEW, 보류 사건화 등)는 별도 승인 전 미적용. [[PRJ-001-DM-005-Minimal-Entity-Review-v1.0]] 참조.
