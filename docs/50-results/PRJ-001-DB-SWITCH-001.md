---
project: PRJ-001
id: DB-SWITCH-001
status: verified-sqlite
---
# DB 기준 변경 및 SQLite 회귀 검증

[ADR-DEV-002](../30-decisions/ADR-DEV-002-SQLite-PostgreSQL.md) · [실행 안내](../../app/prj001/README.md)

프로토타입은 SQLite로 진행한다. 이후 PostgreSQL로 전환한다. 기존 A7 테이블과 시나리오의 업무 의미는 유지했다. 이번 작업에서는 서버 DB를 설치하거나 기존 데이터를 이관하지 않았다.

## 변경 범위

- 루트 README, AGENTS, CLAUDE, 개발 가이드, 시작 페이지, 진행표, BE-007과 DB 결정 기록에 전환 순서를 반영했다.
- app/prj001/db의 실행용 SQL을 SQLite에서 직접 실행하게 정리했다. test/lab_schema.rb의 런타임 문법 변환을 제거했다.
- lib/business_engine.rb와 lib/documents.rb는 지원 대상이 아닌 연결을 거절한다. 두 경로가 SQLite의 lab_seq로 명령 ID를 발급한다. 전환 시 PostgreSQL 키 발급과 어댑터가 필요하다.
- app/prj001/README.md, bin/ex001.rb 안내를 갱신하고 test/sqlite_check.rb를 추가했다. 원본 비교 기준은 79bdb31이다.

## 실제 확인

Ruby 3.3, Active Record 8.0.2, SQLite에서 실행했다. 아래 명령은 app/prj001 기준이다. 결과 파일을 쓰는 실행기는 임시 복사본에서 실행했다.

|ID|실행|기대 및 결과|
|---|---|---|
|DB-01|ruby3.3 test/sqlite_check.rb|외래키 적용, 위반 0건, 무결성 ok, 진단 SQL 실행 성공|
|DB-02|ruby3.3 test/a7_test.rb --seed 1234|74건, 검증 514개, 실패·오류·건너뜀 0|
|DB-03|ruby3.3 bin/a7.rb|20단계, 21시점 × 19개 수량, 28개 표 78행 일치|
|DB-04|ruby3.3 test/replay.rb|문서 재생 28개 표 78행 일치|
|DB-05|ruby3.3 bin/crosswalk.rb|수불 11행과 확보 9행 → 통합 14행, 이전 식별자 9개 매핑|
|DB-06|별도 BE-007-01 실습본에서 ruby3.3 reservation_test.rb --seed 1234|중복 요청·재시도·실패 롤백 포함 7건, 검증 62개 통과. 별도 실습 파일은 이 커밋에 포함하지 않았다.|

다음 작업은 SQLite 기반 기능 검증이다. PostgreSQL 이관 시점, 버전, 접속 환경과 운영 성능은 미확정이다. SQLite의 쓰기 경합 확인은 PostgreSQL 다중 세션 시험을 대체하지 않는다.
