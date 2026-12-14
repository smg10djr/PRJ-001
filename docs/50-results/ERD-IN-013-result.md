# ERD-IN-013 · 반입 V1.2 검사기 도입

2026-12-14 · [[ADR-002]] · [[REQ-002]] IN-01~08 · [[INBOUND-ERD-v1.2]]

[[ERD-IN-012-result]]에서 누락됐던 검사기를 다운로드 폴더의 PRJ-001-ERD-Lab-v1.2.zip에서 가져왔다. ZIP의 원본 11개와 현재 문서는 줄바꿈과 BOM을 정규화한 뒤 일치했다. 기존 설계와 과거 결과는 유지했다.

## 변경 파일

- AGENTS.md, README.md, docs/00-Start.md에 승인 절차와 실행 방법, 검토본 링크를 반영했다.
- tools/inbound.py를 원본 그대로 복사하고 tools/test_inbound.py를 추가했다.
- docs/40-tasks/TASK-IN-검수-초안.md에 ZIP의 IN-05 예시와 테스트 ID를 정리했다.
- docs/50-results/INBOUND-ERD-check-v1.2.md와 docs/50-results/ERD-IN-013-result.md를 생성했다.

## 검증 결과

Windows PowerShell · Python 3.14.2 · 프로젝트 루트에서 실행

|테스트 ID|실행 명령 또는 검사|기대값|실제값|
|---|---|---|---|
|ERD-IN-013-T01|`py -3 tools/inbound.py build`|검토본 생성|종료 0, PASS|
|ERD-IN-013-T02|`py -3 tools/inbound.py check`|입력 11개와 생성본 일치|종료 0, PASS, 구현 미승인 표시|
|ERD-IN-013-T03|Get-Content와 Select-String으로 생성본 집계|엔터티 8, 속성 68, 관계 11, 규칙 8, 해시 11|모두 일치|
|ERD-IN-013-T04|`python tools/test_inbound.py -v` test_draft|draft 차단|BLOCK 확인|
|ERD-IN-013-T05|같은 명령의 test_unapproved_column|RECEIPT.INBOUND_ID 추가 차단|BLOCK 확인|
|ERD-IN-013-T06|같은 명령의 test_preserve_modified_output|편집된 생성본 보존|check와 build 모두 BLOCK, 바이트 유지|

차단 테스트는 매번 임시 복사본을 사용했다. Obsidian 화면은 확인하지 않았다. 구현과 재고 변경은 범위 밖이므로 검수 함수, 중복 요청, 롤백 및 DB 동시성 테스트는 실행하지 않았다. [[ADR-001]]의 기술 선택과 물리 설계, [[Decision]]의 예외 인수·면제 정책은 미결이다.
