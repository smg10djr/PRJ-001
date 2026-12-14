# GIT-002 · GitHub 원격 연결

변경 대상은 로컬 Git 설정과 브랜치 이름, 이 기록이다. 커밋 33a578b는 유지했다.

|검사 ID|명령|기대값|실제값|
|---|---|---|---|
|GIT-002-T1|`git ls-remote --symref https://github.com/smg10djr/PRJ-001.git`|원격 조회 성공|종료 0, 원격 참조 없음|
|GIT-002-T2|`git remote add origin https://github.com/smg10djr/PRJ-001.git`, `git remote -v`|주소 일치|fetch와 push 모두 일치|
|GIT-002-T3|`git branch -m main`, `git branch -vv`|커밋 유지|main 33a578b|
|GIT-002-T4|`py -3 tools/inbound.py check`|승인본 일치|PASS|

사용자가 2번을 선택해 Public 유지 및 Push를 승인했다. 재고 변경이 없어 재고 테스트는 제외했다.

|검사 ID|명령|기대값|실제값|
|---|---|---|---|
|GIT-002-T5|`python tools/test_inbound.py -v`|차단 3건|모두 통과|
|GIT-002-T6|`git push -u origin main` 후 `git -c credential.username=smg10djr push -u origin main`|원격 main 생성|최초 계정 권한 오류 403, 소유자 계정 재시도 성공|
|GIT-002-T7|`git ls-remote --symref https://github.com/smg10djr/PRJ-001.git`, `git rev-parse HEAD`, `git branch -vv`|원격과 로컬 일치|양쪽 33a578bfec7f73890ed333cf6e074cf9d5b0e8ca, origin/main 추적 확인|

114개 파일을 공개했다. 이 기록과 별도 배포본 두 폴더는 커밋에 포함되지 않았다. 미결정 사항은 없다.
