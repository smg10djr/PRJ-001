---
project: PRJ-001
id: OPEN-01-REVIEW-CLAUDE-001
status: review
date: 2026-12-23
baseline: 1e9fec8 (app 범위)
database: SQLite만. PostgreSQL과 실제 브라우저는 미실행
---
# OPEN-01 독립 검토 (Claude)

[결과서](../../50-results/PRJ-001-OPEN-01-result.md) · [ADR-DEV-025](../../30-decisions/ADR-DEV-025-LLM-Proposal.md)

**판정: Critical 0, High 0, Medium 3, Low 6. 병합을 막을 결함은 없다.** 별도 서브에이전트 `critical-reviewer`가 복사본에서 시험 140건(2,051단언)과 재현, 변이 3종을 실행했다. 구현 세션이 옮겨 적고 조치 열을 붙였다. 조치 뒤 재검토는 하지 않았다.

> 구현자와 같은 모델 계열의 검토다. ChatGPT 교차 검토는 하지 않았다.

|번호|등급|내용|조치|
|---|---|---|---|
|1|Medium(기존 동작)|입고 확정과 보류는 권한 없는 화주의 번호 403 DENIED와 없는 번호 404를 구별해 준다|이번 결정의 범위 밖. 미결사항에 결정 대기로 기록|
|2|Medium(기존 동작)|도착 문서 번호와 입고 전표 번호의 409로 다른 화주의 사용 여부가 드러난다|알려진 한계로 기록, 코드 주석의 범위를 좁힘|
|3|Medium(기존 결함)|`ConnectionNotEstablished` 등은 API가 처리하지 않아 500 HTML이고 메시지가 로그에 남는다|별도 작업으로 기록|
|4|Low|홈·로그인 등 UI에도 메시지가 남는 경로가 있다|후속으로 기록|
|5|Low|변경 전 null 제안을 같은 제출 번호로 다시 보내면 409|결과서에 기록|
|6|Low|`no_unit`의 멱등과 직접 입력 거절 시험이 없다|시험 추가|
|7|Low|404 시험이 입고 확정의 차이를 다루지 않는다|1번 결정 때 함께 처리|
|8|Low|P09-02·P09-03 명세와 시험표가 옛 응답을 설명한다|문서 수정|
|9|Low|엔진 내부 점검의 SCOPE도 user 모드에서 404가 된다|도달하기 어렵고 이벤트에 SCOPE가 남아 그대로 둠|

문제가 없던 것: 확정·재확정·지문·엔진 입력 대조에서 `no_unit` 처리, 도착·검수·반송의 404 본문과 `line_no`, 엔진·DDL·`harness.yml` 무변경. 확인하지 못한 것: 전체 검사, PostgreSQL, 실제 브라우저, 응답 시간 차이, 적치·출고 명령의 1번 재현.
