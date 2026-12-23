---
project: PRJ-001
id: ADM-01-REVIEW-CLAUDE-001
status: review
date: 2026-12-24
baseline: dedcfdc
database: SQLite와 로컬 PostgreSQL 16
---
# ADM-01 독립 검토 (Claude)

[결과서](../../50-results/PRJ-001-ADM-01-result.md) · [결정](../../30-decisions/ADR-DEV-029-Admin-Recovery.md)

**판정: Critical 0건, High 1건, Medium 3건, Low 4건.** 별도 서브에이전트 `critical-reviewer`가 검토했고 구현 세션이 옮겨 적으며 조치 열을 붙였다. 조치한 코드는 재검토하지 않았다.

> 구현자와 같은 모델 계열의 검토다. ChatGPT 교차 검토는 하지 않았다.

서비스 호출만으로 ACTIVE 전역 관리자가 0명이 되는 경로는 찾지 못했다. 잠금을 빼면 R06과 R07이 실패해 두 시험이 잠금을 실제로 확인한다.

|번호|등급|내용|조치|
|---|---|---|---|
|1|High|PostgreSQL에서 권한 부여와 계정 중지가 겹치면 중지된 계정에 권한이 남고(D11 위반, 이전 main에도 있던 결함), 복구하면 그 권한이 살아난다|부여도 계정 행을 잠근다. 복구와 재활성화는 남은 권한을 회수한다. R02, R08, R11 추가|
|2|Medium|"0명" 판정은 서버가 아니라 명령을 실행한 셸의 설정을 따른다|ADR과 README에 보안 경계가 아님을 적고 서버 설정과 대조하는 단계를 추가|
|3|Medium|이미 ACTIVE인 사용자를 설정만으로 지정하면 감사 행이 없다|ADR과 README에 제한으로 기록|
|4|Medium|2명 미만이 되어도 스스로 알리지 않는다|중지 뒤 2명 미만이면 경보. R09 추가. 부팅 때 경고는 넣지 않음|
|5|Low|복구와 사용자 생성이 겹치면 번호 충돌로 스택 추적이 나온다|최대 3회 재시도, 실패하면 오류 클래스만 출력. R12 추가|
|6|Low|debug 로그와 셸 기록에 신원 값이 남는다|복구 명령의 로그 수준을 info 이상으로 고정. 셸 기록은 ADR에 기록|
|7|Low|`agent_id`의 뜻과 조회 방법이 적혀 있지 않다|ADR에 기록|
|8|Low|검토한 커밋에 ADR이 없다|같은 PR에 추가|
