# ERD-IN-014 · 반입 논리 ERD V1.2

2026-12-14 승인 · [[ADR-002]] · [[REQ-002]] IN-01~08 · [[INBOUND-ERD-v1.2]]

![반입 논리 ERD](INBOUND-LOGICAL-v1.2.svg)

[SVG 원본 확대](INBOUND-LOGICAL-v1.2.svg) · [속성별 업무 의미와 승인 해시](INBOUND-ERD-check-v1.2.md)

반입확정상세에서 도착상세를 따라가면 실제 받은 물량을 확인할 수 있다. 검수 필수 건은 동일 도착상세의 유효 판정이 필요하다. 면제 시 면제 근거를 확인한다. 반영 완료 시 이벤트 연결은 필수다. 반입확정상세에서 아래로 내려가 왼쪽으로 꺾이는 점선은 인수 전환의 근거를 실물 이동에 연결한다.

## 검증 기록

신규 파일은 이 문서와 같은 폴더의 INBOUND-LOGICAL-v1.2.svg 두 개다. 기존 검토본과 승인 문서는 유지했다.

|ID|실행 명령 및 방법|기대값|실제값|
|---|---|---|---|
|ERD-IN-014-T1|`py -3 tools/inbound.py check`, `py -3 tools/inbound.py build`|승인 원본 11개와 기존 검토본 일치|PASS|
|ERD-IN-014-T2|`python -`으로 PINS 원본을 읽어 SVG 생성 후 XML 파싱|반입 8종, 속성 68개 및 역할 일치|모두 일치, 외부 참조 2종은 속성 제외|
|ERD-IN-014-T3|`python -`으로 SVG, 승인 Mermaid, 기존 draw.io 대조|관계 11건|승인 관계와 다중성 일치, draw.io 연결 쌍과 속성 순서 일치, 선 양 끝이 대상 경계에 위치|
|ERD-IN-014-T4|`python tools/test_inbound.py -v`|변경 차단 3건|모두 통과|

build는 표준 Markdown 검토본을 관리한다. SVG는 별도 일회성 생성 결과다. 화면 렌더링은 XML 정적 검사 범위에서 제외했다. 물리 설계와 운영 정책은 미결이며 재고 변경이 없어 중복 요청·롤백·동시성 실행 시험은 제외했다.
