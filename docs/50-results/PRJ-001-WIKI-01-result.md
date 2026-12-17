# WIKI-01 · 보관함 조사 및 초기 구성

[운영지침](../wiki/운영지침.md)과 [지식 지도](../wiki/index.md)를 기준으로 최초 구성했다. 2026-12-17 기준 main 5f7b159 Git 트리 전체 경로 670개(디렉터리 포함), Markdown 286개 중 docs 258개를 조사했다. 개인 PC의 미추적 파일·Obsidian 설정은 제외했다. 경로와 Git blob 식별자는 전수 확인했고 본문은 핵심 근거 위주로 확인했다.

## 기존 자료 분류

|위치|Markdown 수|읽는 방법|
|---|---:|---|
|docs 직속|3|시작·개발 가이드 및 반출 안내|
|10-study / 90-reference|27 / 5|학습과 참고 자료|
|20-spec / 25-model|14 / 63|명세와 모델의 승인 범위 및 버전 확인|
|30-decisions|23|결정별 적용 범위와 후속 변경 대조|
|40-tasks / 50-results|39 / 66|요구한 시험과 실제 결과 분리|
|60-extension / 70-review|1 / 17|확장 후보와 독립 검토 기록|

## 중복과 대체 이력

같은 Git blob인 Markdown 9쌍이다. docs 쪽을 탐색 기준으로 삼는다. 별도 실행 묶음의 의존성을 조사하기 전에는 삭제하지 않는다.

|보관함 경로|별도 경로|
|---|---|
|`docs/10-study/PRJ-001-BE-001-v1.0.md`|`BusinessEngine/be/PRJ-001-BE-001-v1.0.md`|
|`docs/50-results/PRJ-001-EX-007-Full-Data-Simulation-v2.2.md`|`BusinessEngine/be/test/EX007.md`|
|`docs/25-model/PRJ-001-A7-v2.6-Final.md`|`app/prj001/PRJ-001-A7-v2.6-Final.md`|
|`docs/25-model/PRJ-001-DM-005-Minimal-Entity-Review-v1.0.md`|`app/prj001/docs/25-model/PRJ-001-DM-005-Minimal-Entity-Review-v1.0.md`|
|`docs/30-decisions/ADR-INV-003-A7-v2.6.md`|`app/prj001/docs/30-decisions/ADR-INV-003-A7-v2.6.md`|
|`docs/50-results/DML-comparison.md`|`app/prj001/docs/50-results/DML-comparison.md`|
|`docs/50-results/PRJ-001-A7-v2.6-Check.md`|`app/prj001/docs/50-results/PRJ-001-A7-v2.6-Check.md`|
|`docs/50-results/PRJ-001-EX-007-Full-Data-Simulation-v2.3.md`|`app/prj001/docs/50-results/PRJ-001-EX-007-Full-Data-Simulation-v2.3.md`|
|`docs/50-results/PRJ-001-A7-v2.6-result.md`|`app/prj001/results/PRJ-001-A7-v2.6-result.md`|

- A8과 과거 ERD는 이력으로 유지한다. [프로젝트개요](../wiki/프로젝트개요.md)에서 A7, EX-007 재현 기준, 증빙 및 권한 확장을 구별했다.
- 진행표의 필수화 대기 문구보다 SC 결과가 뒤의 상태다. AUTH-04 A~E 브랜치 결과와 main F 승인 범위도 [개발현황](../wiki/프로젝트관리/개발현황.md)에서 분리했다. 삭제 확정 자료는 없다.

## 변경과 검증

- docs/wiki 아래 지도·지침·로그·주제 17개를 구성했다. AGENTS.md, CLAUDE.md, 개발 가이드에 사전 참조 규칙을 넣고 README와 00-Start 및 작업 일지에 연결했다.
- WIKI-01-T1 Git Trees API 재귀 조회에서 truncated=false, docs 문서 합계 258개 확인. T2 JS로 신규 상대 링크의 경로를 기존 트리와 추가 파일에 대조하고 지도 등재, 주제 간 유입, 근거 유무를 검사했다. 기대 및 결과는 누락 0건이다.
- 승인 원본·DDL·소스·시험 변경 없음. 문서 변경만 대상으로 하여 ruby bin/check.rb, PostgreSQL 및 로컬 Obsidian 렌더링은 실행하지 않았다. 다음 점검은 F 결과가 들어올 때 관련 주제와 근거를 대조한다.
