# PRJ-001 · Windows 개발 PC에서 `bin/check.rb` 통과 결과

2026-12-17 · 기준 커밋 e70845e에 이 작업의 변경을 더한 상태 · [검증 명령](../../app/prj001/bin/check.rb) · [하네스 규칙](../../CLAUDE.md)

Windows 11, Ruby 3.4.8 (x64-mingw-ucrt), Bundler 4.0.3, Active Record 8.0.2, sqlite3 gem 2.10.2, SQLite 3.54.1에서 `app/prj001` 기준 `ruby bin/check.rb`를 실행했다. 8단계 모두 통과했고 종료코드는 0이다. 시험 151건(115+5+7+9+7+8)은 기존 하네스 결과와 같은 수다. 시드는 check.rb가 고정한 1234 하나만 실행했고 다른 시드는 돌리지 않았다.

## 범위

- 목표: Windows에서 `bin/check.rb`가 통과하도록 환경 문제와 시험 정리 코드 문제를 고친다.
- 제외: 업무 소스(`lib/`), DDL(`db/*.sql`), 기대값, 검증 조건, 허용 오차, EX-007 행 수. 이번 작업에서 바꾸지 않았다.

## 재현 명령

```powershell
cd app\prj001
bundle install        # Gemfile.lock에 x64-mingw-ucrt 플랫폼이 있어야 한다
ruby bin/check.rb
```

여러 파일을 고치는 중이면 훅을 끄려고 `PRJ001_HOOK_TESTS=0`을 설정했다. 훅은 `app/prj001` 편집 후 자동 실행되는 보조 검사이고 `bin/check.rb`와 별개다.

## 결과

|테스트 ID|초기값(수정 전)|기대값|실제값(수정 후)|판정과 근거|
|---|---|---|---|---|
|ex007|실행 불가(Bundler)|28개 테이블, 78행, 무결성, FK|통과|`sqlite_check.rb`|
|invariants|실행 불가(Bundler)|EX-007 STEP 00~20 불변식|통과|`invariant_check.rb`|
|a7|실행 불가(Bundler)|0 failures, 0 errors|115 runs, 1294 assertions|`a7_test.rb`|
|precision|실행 불가(Bundler)|0 failures, 0 errors|5 runs, 184 assertions|ADR-DEV-005|
|reservation|7 runs 중 2 errors|0 failures, 0 errors|7 runs, 62 assertions|BE-007, `race` 두 건이 teardown에서 `EACCES`였다|
|daily|실행 불가(Bundler)|0 failures, 0 errors|9 runs, 35 assertions|P03-04|
|recheck|실행 불가(Bundler)|0 failures, 0 errors|7 runs, 83 assertions|P05 정책 회귀|
|p06|8 runs 중 2 errors|0 failures, 0 errors|8 runs, 317 assertions|`collide` 두 건이 teardown에서 `EACCES`였다|

수정 전 reservation과 p06의 오류 4건은 모두 assertion 실패 없이 teardown에서 났다.

## 원인과 변경

세 겹으로 겹쳐 있었다. 앞의 문제를 고쳐야 뒤의 문제가 보였다.

1. **락 파일이 Linux 전용이었다.** `Gemfile.lock`의 PLATFORMS가 `x86_64-linux-gnu`뿐이어서 Windows용 gem을 쓸 수 없었다. `x64-mingw-ucrt` 플랫폼을 추가했다.
2. **sqlite3 2.7.3의 Windows 사전 빌드 바이너리가 Ruby 3.4.8에서 로드되지 않았다.** `LoadError: 127 지정된 프로시저를 찾을 수 없습니다`. `~> 2.7` 조건 안에서 `sqlite3`만 2.10.2로 올렸다(`bundle update sqlite3 --conservative`). Linux gem도 같은 2.10.2로 잠겼다. 이 PC에서 2.9.2의 로드는 임시 Gemfile로 확인했고, 2.10.2가 잠긴 것은 네트워크 해석 결과다.
3. **teardown에서 DB 파일을 지우지 못했다.** 경합 시험에서 메인 연결이 `SQLite3::BusyException`을 겪은 뒤 `connection_pool.disconnect!`가 연결을 풀에서만 빼고 SQLite 핸들을 닫지 못했다. Active Record의 SQLite 어댑터는 닫기 실패를 삼키므로 핸들이 열린 채 남았고, Windows는 열린 파일 삭제를 거부해 `Errno::EACCES`가 났다. 진단에서 누수된 객체가 메인 스레드의 raw 연결이고 풀에는 0개가 남았음을 확인했다. 이 핸들을 직접 닫으면 오류가 사라졌다. Linux는 열린 파일도 지울 수 있어 드러나지 않았다.

## 변경 파일

|파일|내용|
|---|---|
|[app/labs/be007/reservation_test.rb](../../app/labs/be007/reservation_test.rb)|teardown에서 `disconnect!` 전에 raw 연결을 잡아 두고 이후에도 열려 있으면 닫는다(2줄)|
|[app/prj001/test/p06_test.rb](../../app/prj001/test/p06_test.rb)|같은 정리 코드(2줄)|
|[app/prj001/Gemfile.lock](../../app/prj001/Gemfile.lock)|`x64-mingw-ucrt` 플랫폼 추가, sqlite3 2.7.3에서 2.10.2로 변경(두 플랫폼 모두)|

`Gemfile.lock`의 `BUNDLED WITH`는 Windows의 Bundler가 4.0.3으로 바꿔 쓴 것을 원래 2.5.22로 되돌렸다.

## 미실행·미검증

- PostgreSQL 행 잠금과 동시성은 검증하지 않았다. SQLite 통과는 PostgreSQL 통과가 아니다.
- Linux에서 sqlite3 2.10.2로 `bundle install`과 `bin/check.rb`를 돌려 보지 않았다. 락 파일이 Linux gem도 2.10.2로 가리키므로 그쪽 확인이 남았다.
- 시드 1234 외의 시드는 실행하지 않았다.
- Claude Code 훅의 Windows 실제 동작은 이번에도 확인하지 않았다. 훅 없이 `bin/check.rb`만 실행했다.
- `bin/a7.rb`, `bin/crosswalk.rb`는 커밋된 `results/`를 덮어쓰므로 실행하지 않았다.

## 남은 결정

- sqlite3 2.10.2를 팀 전체 기준 버전으로 둘지는 승인한 적이 없다. Linux 쪽 확인 후 확정한다.
