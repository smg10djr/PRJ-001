# PM-02 · GitHub 개발현황 자동 집계

2026-12-19 · [업무 현황판](../wiki/index.md) · [갱신 실행 이력](https://github.com/smg10djr/PRJ-001/actions/workflows/pm02.yml)

## 운영

- main push의 check 종료 후와 매시 23분·53분에 갱신을 시도한다(한국 시간, 30분 간격). PR만 바뀌면 다음 정기 실행에서 반영한다. Actions에서 PM-02 dashboard의 Run workflow를 main으로 실행해도 된다.
- 기존 check.yml과 업무 코드에는 변경이 없다. 별도 워크플로는 main만 체크아웃하고 GitHub 기본 토큰으로 PR·Actions를 읽어 index.md의 PM-02 표식 안만 커밋한다. 토큰으로 올린 커밋은 추가 push 워크플로를 유발하지 않는다. 변화가 없으면 커밋하지 않는다.
- 충돌 시 강제 푸시하지 않는다. 다음 실행에서 최신 main으로 다시 계산한다. 표식 누락·중복·역순은 게시를 중단한다. 중단하려면 Actions에서 이 워크플로만 비활성화한다.
- CI는 최근 main push check 기준이다. PR은 main 대상 전체 열린 수와 최근 갱신 3건, 최근 갱신된 닫힌 PR 100개 중 병합 시간 순 2건을 표시한다. main 최근 30개 커밋에서 자동 갱신을 제외한 2건을 표시한다. 제목은 특수문자를 정리하고 58자로 제한한다.
- 실행 수는 각 작업의 PASS 요약 중 Minitest runs의 합계다. DB 간 중복 가능성이 있다. EX-007과 불변식 검사는 개별 건수에서 제외한다. 별도 SKIP 스위트는 개별 시험 생략 수에 들어가지 않는다. 실패·취소·로그 누락·형식 불일치 시 총계는 미확인이다. 승인, 성능 합격, 업무 완료 여부는 사람이 근거를 검토한다.

## 검증과 변경 범위

- PM02-T01 · python3 app/pm02/test_dashboard.py와 같은 디렉터리 구성으로 python test_dashboard.py 실행. 합산, 불완전 로그, 실패, 수동 영역 보존, 외부 제목 처리, 모의 API 집계 6건 통과. YAML을 읽고 check 연결을 확인했다.
- PM02-T02 · [#139](https://github.com/smg10djr/PRJ-001/actions/runs/50360513190)의 실제 PASS·SKIP·CHECK PASS 행을 재생했다. 기대와 실제 모두 SQLite 497 + PostgreSQL 66 = 563건. 초기 표는 이 실행을 기준으로 생성했다.
- PM02-T03 · GitHub 환경의 쓰기 권한과 최초 자동 커밋은 배포 뒤 실행 이력에서 확인한다. 로컬에서 업무 DB 시험은 재실행하지 않았다.
- 변경은 [.github/workflows/pm02.yml](../../.github/workflows/pm02.yml), [집계기](../../app/pm02/dashboard.py), [시험](../../app/pm02/test_dashboard.py), 위키 index·개발현황·log, 작업 일지와 이 결과서다. [운영지침](../wiki/운영지침.md)과 지식 지도를 대조하여 기존 주제에 통합했다.

## PM02-T04 · 첫 게시 후 보정

[첫 게시](https://github.com/smg10djr/PRJ-001/actions/runs/50361818269)는 위키 자동 구간만 갱신했지만 gh가 ANSI 제어 문자가 포함된 로그 출력을 거부해 총계를 미확인으로 표시했다. 로그 요청만 파이프로 캡처하고 색상 코드를 제거한다. 원문은 출력하지 않는다. 제어 문자 시험 포함 7건 통과. 다음 게시에서 두 DB의 건수를 대조한다.

## PM02-T05 · 수정 후 게시 검증

[수정 9b0fdf6](https://github.com/smg10djr/PRJ-001/commit/9b0fdf6234187dec6a77ce1e18622738f5b2c12d) → [CI #141](https://github.com/smg10djr/PRJ-001/actions/runs/50362096824) → [집계 성공](https://github.com/smg10djr/PRJ-001/actions/runs/50362545066) → [자동 커밋 348a9e2](https://github.com/smg10djr/PRJ-001/commit/348a9e274c0790938014ce5ce3efb56252a21411). SQLite 497건과 PostgreSQL 66건, 총 563건을 표시했다. 변경은 위키 첫 화면 자동 구간뿐이었다. 당시 3시간 정기 실행은 설정만 확인했다.

## PM02-T06 · 30분 주기

기존 23분을 유지하고 53분을 추가했다. 하루 48회, 자정을 포함한 간격 30분을 확인했다. main CI 종료와 수동 실행은 유지한다. [검증 및 일일 보고](PRJ-001-PM-04-result.md)
