---
status: study
version: "1.0"
---
# PRJ-001 · 물류관리 지식 저장소 V1.0

**[WMS 지식 지도에서 시작](wiki/index.md)** · [문서 작성 규칙](wiki/운영지침.md) · [브랜치별 개발현황](wiki/프로젝트관리/개발현황.md)

현재 DB 기준은 [[ADR-DEV-002-SQLite-PostgreSQL]]을 따른다. SQLite로 개발하고 PostgreSQL 전환 시 검증을 반복한다. [[PRJ-001-DB-SWITCH-001]]

승인 정책 [[ADR-DEV-003-WMS-Policies]] · 설계 영향 [[PRJ-001-A7-Policy-ERD]] · 예외 시험 [[PRJ-001-EX-008]]

## 현재 개발 기준 (2026-12-17)

[[ADR-DEV-015-AUTH-04|D16~D21 승인]] · [[PRJ-001-AUTH-04-F|F 후속 구현]] · [[PRJ-001-AUTH-04-F-tests|F 인수 시험]] · [[PRJ-001-AUTH-04-F-prompt|F 인계]]

[[ADR-DEV-014-AUTH-04|D6~D15 승인]] · [[PRJ-001-AUTH-04|AUTH-04 구현 작업서]] · [[PRJ-001-AUTH-04-prompt|Claude Code 전달 문구]]

[[PRJ-001-Prompt-Index|Claude Code 지시문 모음]] · [[PRJ-001-P09-02-prompt|P09-02]] · [[PRJ-001-P09-03-design-prompt|P09-03 설계]] · [[PRJ-001-P09-03-prompt|P09-03 구현]] · [[PRJ-001-Admin-Recovery-prompt|관리자 복구 초안]]

[[PRJ-001-AUTH-03|인증과 엔진 권한 검증]] · [[PRJ-001-AUTH-03-tests|서비스 인수 기준]] · [[PRJ-001-AUTH-03-result|전표 연결·권한 회수 실험]]

[[PRJ-001-Integrated-ERD-v2.5|권한 포함 32개]] · [[ADR-DEV-013-AUTH-Policy|D1~D5 승인]] · [[PRJ-001-AUTH-02|권한 물리 설계]] · [[PRJ-001-AUTH-02-result|격리 검증]]

[[PRJ-001-Integrated-ERD-v2.4|증빙 포함 29개]] · [[ADR-DEV-011-Count-Required|승인 범위]] · [[PRJ-001-P06-B-02-SC|후속 구현]] · [[ADR-DEV-012-AUTH-01|권한 검토안]] · [[PRJ-001-AUTH-01-Model|권한 엔터티 도출과 검증]]

> [!important] Prototype V1.0 우선
> [[00-Development-Guide|최상위 개발 가이드]] · [[PRJ-001-Prototype-Progress|진행 현황 및 다음 작업]] · [[ADR-DEV-001-Prototype-First|개발 전략 결정]]
> 기본 WMS 구현/검증을 먼저 완료한다. 자동화 물류 및 ERP 확장은 후속 단계로 분리한다.

| 구분 | 현행 기준 |
|---|---|
| 목표 스택 | Rails 8 + Hotwire (프로토타입 SQLite → 이후 PostgreSQL) |
| 모델 | [[PRJ-001-Inventory-Engine-v2.6]] · [[PRJ-001-Integrated-ERD-v2.3|EX-007 기준 V2.3]] |
| 테스트 기준 | [[PRJ-001-EX-007-Full-Data-Simulation-v2.3]] · [[PRJ-001-A7-v2.6-Check]] |
| 실제 구현 현황 | [[PRJ-001-Prototype-Progress]] · [A7 실행본](../app/prj001/README.md) · [[PRJ-001-REVIEW-003]] · [[PRJ-001-BE-007]] |
| 검토 | [[PRJ-001-Design-Review-A7-v2.6]] |
| 확장 | [[PRJ-001-Extension-Backlog]] |

아래의 반입 승인 및 초기 학습 경로는 기존 추적 자료로 유지한다.

> [!success] 반입 업무 ERD V1.2 승인 · 2026-12-14
> [[INBOUND-ERD-v1.2|반입 ERD와 8개 엔터티]] · [[ADR-002|승인 기록]] · [[DOC-IN-012|수정 내역]]
> 반입 업무는 이 설계를 기준으로 읽는다. 기존 7쪽 ERD의 4쪽과 6쪽 반입 경로는 비교 자료다. 구현과 운영 정책은 [[Decision]]에서 구분한다.

**처음 15분**  [[Trace]] → [[INT-002]] → [[INBOUND-ERD-v1.2]] → [[REQ-002]] → [[RECEIPT_LINE]] → [[INV-001]] → [[TASK-001]]

|목적|진입점|
|---|---|
|반입 V1.2 자동 검증|[[INBOUND-ERD-check-v1.2\|생성 검토본]] · [[ERD-IN-013-result\|검증 기록]]|
|업무 8개와 테스트 찾기|[[Trace]]|
|설계 공부|[[Study]] · [[Model]] · [7쪽 ERD](90-reference/PRJ-001-Inventory-ERD.pdf)|
|설계 쟁점 검토|[[Decision]] · [[Scale]] · [[ADR-001]]|
|개발 이관|[[Engines]] · [[TASK-002]] · [[Result]]|
|공부 내용 추가|[[Guide]] · [[Template]]|

## 첫 Codex 요청

> AGENTS.md와 docs/00-Start.md를 읽고 docs/40-tasks/TASK-001.md의 분석만 수행해 주세요. REQ-002의 동시 확정과 TASK-002의 재전송 테스트가 서로 다른 책임인지 설명하고, 결과를 docs/50-results/TASK-001-review.md에만 저장해 주세요.

## 자료 범위

V1.0은 문서 묶음의 버전이다. 초기 [편집용 논리 ERD](90-reference/PRJ-001_Logical_ERD_v0.1.drawio)는 60개 엔터티를 다루며 [V1.1 ERD](90-reference/PRJ-001-Inventory.drawio)는 상세 속성 상자 33종을 카드로 정리했다. 두 범위는 다르다. 원본은 90-reference에 보관한다. 초기 자료의 업무 규칙 번호는 001~371까지 범위로만 확인했다. 인터뷰 요약과 신규 테스트 제안은 원문 전체가 아니다. 실제 앱 구현은 별도다. 승인 이력은 [[Decision]]에서 확인한다.

[[00-Start|홈]]
