# ERD-IN-012 · 반입 V1.2 ERD 생성 및 검증

2026-12-14 · 이번 검증의 기록용 ID로 ERD-IN-012를 사용했다. 승인 근거는 ADR-002와 REQ-002다.

## 변경 파일

- [생성한 Mermaid ERD](Inbound-v1.2-generated.md)
- 이 결과 기록 ERD-IN-012-result.md

원본 설계와 기존 도면은 읽기만 했다. 프로젝트에서 tools/inbound.py를 찾지 못했다.

|테스트 ID|실행 명령 또는 검사 방법|기대값|실제값|
|---|---|---|---|
|ERD-IN-012-T1|`py -3 tools/inbound.py build`|ERD 생성, 종료 0|종료 1, 스크립트 없음(Errno 2)|
|ERD-IN-012-T2|`py -3 tools/inbound.py check`|검사 통과, 종료 0|종료 1, 같은 오류로 검사 미실행|
|ERD-IN-012-T3|PowerShell Get-Content, Set-Content로 승인 카드와 INBOUND-ERD-v1.2.md의 관계를 읽어 별도 생성 후 재조회|반입 8종, 원문 속성 보존|8종, 속성 68개, 저장 전후 내용 일치|
|ERD-IN-012-T4|PowerShell XML SelectNodes로 Inbound-v1.2.drawio 대조|카드의 속성명·순서와 관계 11건의 양 끝과 부모 필수 여부 일치|모두 일치|

두 명령은 최초 py.exe 접근 실패 후 샌드박스 밖에서 다시 실행했다. T3과 T4는 독립 정적 검증이다. 공식 검사와 Mermaid 화면 렌더링은 확인하지 못했다.

속성 수는 INBOUND_ORDER 8, INBOUND_LINE 11, ARRIVAL 5, ARRIVAL_LINE 13, INSPECTION 9, RECEIPT 6, RECEIPT_LINE 8, CUSTODY_MOVEMENT 8이다. 참조 전용 STOCK_SLICE와 WORK_EVENT의 속성은 제외했다.

## 미결정 및 제외 범위

ADR-001의 기술·DB·구현 범위와 예외 인수, 소유권, 초과 허용률, 부분 확정, 검수 면제 등 운영 정책은 미결이다. 구매·적치·반출·재고 엔진 변경, 물리 DDL, 데이터 이전 및 배포는 승인 범위 밖이다. 논리 문서만 생성했고 재고 변경이 없어 중복 요청·실패 롤백·동시성 실행 테스트는 수행하지 않았다.
