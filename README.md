# PRJ-001 A7 V2.6 Obsidian 설계 개정 패키지

기존 A8 V2.5의 원장 두 개를 하나로 통합. 전체 29→28, 엔진 8→7. 기존 폴더/파일을 삭제하지 말고 PRJ-001 프로젝트 루트에 압축 해제. 다음 링크를 현재 기준으로 연결한다.

- [[PRJ-001-Inventory-Engine-v2.6]]
- [[PRJ-001-Integrated-ERD-v2.3]]
- [[PRJ-001-EX-007-Full-Data-Simulation-v2.3]]
- [[ADR-INV-003-A7-v2.6]]
- [[PRJ-001-DM-005-Minimal-Entity-Review-v1.0]]
- [[PRJ-001-A7-v2.6-Check]]

원장 통합 외의 후보는 제안이며 기존 검수/작업/보류 구조를 유지했다. 기존 DB-002 SQL/ERD/PDF는 역사본. db003 DDL은 빈 테스트 스키마 후보, 운영 DB에 실행하지 말 것. Oracle/Rails 실행 미검증. Python 검증은 `python docs/50-results/verify_a7_v26.py`와 `python docs/50-results/verify_candidates.py`.
