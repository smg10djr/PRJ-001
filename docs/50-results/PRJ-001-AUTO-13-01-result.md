# AUTO-13-01 · 초과 예약 회귀시험 자동 실행

사용자 승인 범위는 기존 PILOT-01 시험을 공통 검사에 등록하는 것이다. [harness.yml](../../harness.yml)에 pilot01을 추가했다. SQLite 전체 검사와 PR CI에서 [회귀시험](../../app/prj001/test/auto_cases/pilot_01_reservation_test.rb)을 실행한다. PostgreSQL 전용 검사와 빠른 검사에는 추가하지 않았다.

app/prj001에서 Ruby 3.3으로 `ruby bin/check.rb --only pilot01`을 실행했다. 기대한 대로 1건, 검증 53개, 실패·오류·건너뜀 각 0건이었다. CI 전체 결과는 해당 PR의 check 로그에서 pilot01을 확인한다. 업무 코드, DB 구조 및 동시성 정책 변경은 없다.

[위키 운영지침](../wiki/운영지침.md)과 [지도](../wiki/index.md)를 확인하고 [개발현황](../wiki/프로젝트관리/개발현황.md)에 연결했다.
