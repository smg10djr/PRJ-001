# GIT-001 · PRJ-001 최초 로컬 등록

등록 대상은 .gitignore, AGENTS.md, CLAUDE.md, README.md, docs 및 tools다. 루트 .obsidian은 개인 설정이므로 .gitignore에 추가했다. PRJ-001-Inbound-v1.2와 PRJ-001-Obsidian-Review는 별도 배포본이므로 작업 폴더에 보존하고 스테이징에서 제외했다.

|검사 ID|명령|기대값|실제값|
|---|---|---|---|
|GIT-001-T1|`git status --short --branch`, `git remote -v`|등록 전 상태 확인|master에 커밋과 원격 연결 없음|
|GIT-001-T2|`py -3 tools/inbound.py check`|ADR-002 및 REQ-002 V1.2 입력과 ERD 일치|11개 원본, 8개 엔터티 PASS|
|GIT-001-T3|`python tools/test_inbound.py -v`|변경 차단 3건 통과|3건 통과|

등록 명령은 `git add -- .gitignore AGENTS.md CLAUDE.md README.md docs tools`와 `git commit -m "PRJ-001 설계 문서와 반입 V1.2 ERD 검증 도구 등록"`이다. 커밋 내역은 `git log -1 --oneline`으로 확인한다. 원격 등록은 미정이며 재고 변경이 없어 중복 요청, 롤백, 동시성 시험은 제외했다.
