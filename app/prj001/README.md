# PRJ-001 A7 V2.6 통합 실행본

먼저 [[PRJ-001-A7-v2.6-Final]]을 읽는다. 원본을 보존할 수 있도록 별도 폴더에서 실행한다. Obsidian에서는 압축을 해제한 폴더를 열면 설계와 결과를 함께 볼 수 있다.

## 독립 실행

Ruby 3.3, Bundler와 Gemfile의 의존성이 필요하다. Windows에서는 run.cmd를 사용한다. 잠금 파일은 Linux에서 생성했다. Windows의 Bundler가 플랫폼을 찾지 못하면 해당 PC에서 아래 명령으로 현재 플랫폼을 추가한 후 설치한다.

```powershell
bundle lock --add-platform (ruby -e "puts Gem::Platform.local")
```

```sh
bundle install
bundle exec ruby bin/a7.rb
bundle exec ruby test/a7_test.rb --seed 1234
bundle exec ruby test/replay.rb
bundle exec ruby bin/crosswalk.rb
```

1. bin/a7.rb가 메모리 DB를 초기화하고 EX-007 V2.3을 실행한다. results/audit.json과 결과 문서를 새로 쓴다.
2. test/a7_test.rb가 이전 단계의 테스트 및 A7 제약·실패 테스트를 함께 실행한다. 배포 시점의 로그는 results/test.log에 있다.
3. test/replay.rb는 설계 문서의 INSERT와 UPDATE 표만 따로 재생한다.
4. bin/crosswalk.rb는 첫 단계 결과와 구버전 예제의 대응표를 생성한다.

bin/ex001.rb와 bin/be005.rb는 복합 피킹과 분할 반출을 분리해서 보는 보조 예제다. 일부 단계에 준비 데이터를 사용한다. 전체 업무 검증 기준은 bin/a7.rb다. docs/50-results의 Python 검증은 설계 문서용이다.

## Oracle 19c 및 Rails 8 검증 순서

**비어 있는 독립 테스트 계정 PRJ001_BE_LAB에서만 사용한다.** 이 배포본은 Rails 애플리케이션에 연결하는 서비스 코드와 실습 실행기다. Rails 프로젝트와 Oracle 접속 정보, 어댑터는 포함하지 않는다. 테스트용 Rails 환경에서 Oracle 연결을 구성하고 압축을 푼 폴더를 프로젝트의 vendor/prj001 아래에 둔다.

SQL*Plus 또는 SQL Developer 스크립트 실행 시 배포본 루트에서 아래 순서로 실행한다. 중간에 실패하면 새 빈 실습 스키마에서 다시 시작한다. 03_seed와 04·06·08은 개별 예제용이라 이 경로에 섞지 않는다.

```sql
WHENEVER SQLERROR EXIT SQL.SQLCODE ROLLBACK
@db/01_schema.sql
@db/02_lab.sql
@db/03_masters.sql
@db/07_documents.sql
@db/10_shipping.sql
@db/12_ex007.sql
COMMIT;
SELECT object_name, object_type FROM user_objects WHERE status='INVALID';
```

INVALID가 0건일 때 Rails 루트에서 다음 명령을 한 번 실행한다. test/oracle_full.rb는 테스트 환경·계정·스키마와 요청 이력 유무를 검사한다.

```sh
bundle exec rails runner -e test vendor/prj001/test/oracle_full.rb
```

db/13_full_check.sql에서 오류 뷰 4개가 비어 있고 가용 10, 사건 11, 원장 14, 확보 변동 9, 명령 11, 일반 전표 요청 9인지 확인한다. db/14_event_checks.sql은 모두 0행이어야 한다. SQLite 실습은 Oracle DDL을 test/lab_schema.rb로 변환해 사용하므로 Oracle 문법, 행 잠금, 시간·소수점 정밀도를 별도로 확인한다. test 폴더의 권한 람다는 실습 전용이다. 실제 호출 시 로그인 사용자의 업무, 센터, 화주 권한 검사를 authorize 인자로 연결한다.
