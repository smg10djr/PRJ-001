# PRJ-001 A8 V2.5 개정 패키지
`D:\Development\PRJ-001`에 압축을 해제한다. 새 버전 파일만 제공하므로 기존 파일을 삭제하지 않는다. 시작 문서 `docs/25-model/PRJ-001-A8-v2.5-Current-Baseline.md`를 열어 사용한다. 전체 ERD는 SVG/PNG/DOT, 공통 엔진 별도 ERD도 포함한다. 이전 EX-007 PDF의 수량은 그대로지만 이벤트 표는 이번 Markdown으로 대체한다. Python 표 재생 검사: `python docs/50-results/verify_a8_v25.py`. Oracle 19c에서 아직 실행되지 않은 신규 빈 스키마용 DDL은 `db002/A8-v2.5`에 있으며 기존 DB에는 실행하지 않는다.

V2.5 중복 검토서와 ADR 추가. 삭제 컬럼 5개, 관계 68개, 엔진 8/전체 29개, EX-007 84행 유지. `03_integrated_task_checks.sql`은 전체 업무 스키마 구현 후 사용(엔진 단독 실습 스키마에서는 실행하지 않음). 기존 V2.4 문서를 변경하거나 삭제하지 않는다. 실제 Oracle 검증 전.
