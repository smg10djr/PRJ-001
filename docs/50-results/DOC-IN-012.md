---
status: reviewed
version: "1.2"
project: PRJ-001
date: 2026-12-14
---
# DOC-IN-012 · 반입 V1.2 설계서 수정 결과

[[00-Start|홈]] · [[ADR-002]] · [[INBOUND-ERD-v1.2]] · [[Trace]] · [[JOB-002]]

**작업 범위**  사용자가 승인한 반입 논리 ERD를 문서에 반영했다. 문서 26개를 수정하고 신규 파일 6개를 추가한 배포본이다. 원본 보관함은 쓰기 권한이 없어 직접 변경하지 않았다. 기존 90-reference와 [[ADR-001]]은 변경 대상에서 제외했다.

## 검증 기록

배포본 생성과 검증에는 작업 환경에서 `python -X utf8 verify12.py`를 실행했다. 보관함 문서 위에 배포본을 겹친 경로 목록에서 정적 검증했다. 생성 도구는 문서 묶음에 포함하지 않았다.

|대상|기대값|확인 결과|
|---|---|---|
|ERD|반입 8종과 참조 2종|검토표와 카드의 속성명·순서 일치. SVG와 draw.io XML 파싱 성공. Mermaid와 draw.io 관계 11건 일치|
|문서|수정본의 내부 링크가 가리키는 파일 존재|파일 경로 및 노트 이름 확인. 앱 화면에서의 렌더링은 미검증|
|INV-001|IN01~06의 잔량과 보유 수량, 실사 4개 시점의 합계|모든 행의 수량 등식 일치. 회수 후 실물 95개, 보유 80개, 미인수 15개|
|JOB-002|TC-002와 추가 A~H, TASK-002의 T1~T6 유지|문서의 사례 ID를 확인. 동시 요청의 전량 처리 기대 잔량 5개|
|압축본|변경 경로만 포함하고 기존 파일을 별도 보관|압축 무결성, 파일명과 내용 대조. 변경 전 파일과 백업 일치|

기존 폴더에 병합한 뒤 [[INBOUND-ERD-v1.2]]와 [[CUSTODY_MOVEMENT]]의 표시를 확인한다. 반영 전 파일로 되돌릴 때는 별도 백업에서 수정한 문서를 복원하고 아래 신규 경로만 따로 분리한다.

## 실행하지 않은 검증

이번 승인은 논리 설계에 한정된다. DB 구현, 중복 요청·롤백·독립 세션 동시성 테스트, Oracle 19c DDL과 성능 실측은 수행하지 않았다. [[Decision]]의 인수 예외·소유권·허용량·면제 기준과 [[ADR-001]]의 기술 선택은 미결이다.

## 변경 파일

|구분|경로|
|---|---|
|수정|`docs/00-Start.md`|
|수정|`docs/10-study/INT-002.md`|
|수정|`docs/10-study/PRJ-001-Inbound-Entities.md`|
|수정|`docs/10-study/PRJ-001-Inbound-Review-v1.2.md`|
|수정|`docs/10-study/Study.md`|
|수정|`docs/10-study/복습 02 분할 반입.md`|
|수정|`docs/10-study/복습 07 설계에서 구현까지.md`|
|수정|`docs/20-spec/INV-001.md`|
|수정|`docs/20-spec/REQ-002.md`|
|수정|`docs/20-spec/Trace.md`|
|수정|`docs/25-model/ARRIVAL.md`|
|수정|`docs/25-model/ARRIVAL_LINE.md`|
|신규|`docs/25-model/CUSTODY_MOVEMENT.md`|
|신규|`docs/25-model/INBOUND-ERD-v1.2.md`|
|수정|`docs/25-model/INBOUND_CHANGE.md`|
|수정|`docs/25-model/INBOUND_LINE.md`|
|수정|`docs/25-model/INBOUND_ORDER.md`|
|수정|`docs/25-model/INSPECTION.md`|
|신규|`docs/25-model/Inbound-v1.2.drawio`|
|신규|`docs/25-model/Inbound-v1.2.svg`|
|수정|`docs/25-model/Model.md`|
|수정|`docs/25-model/PURCHASE_LINE.md`|
|수정|`docs/25-model/PURCHASE_ORDER.md`|
|수정|`docs/25-model/PUTAWAY_MOVE.md`|
|수정|`docs/25-model/RECEIPT.md`|
|수정|`docs/25-model/RECEIPT_LINE.md`|
|신규|`docs/30-decisions/ADR-002.md`|
|수정|`docs/30-decisions/Decision.md`|
|수정|`docs/40-tasks/JOB-002.md`|
|수정|`docs/40-tasks/TASK-001.md`|
|수정|`docs/40-tasks/TASK-002.md`|
|신규|`docs/50-results/DOC-IN-012.md`|
