# PRJ-001 A7 V2.6 통합 실행본

**현재 개발 DB는 SQLite이며 프로토타입 이후 PostgreSQL로 전환한다.** [DB 결정](../../docs/30-decisions/ADR-DEV-002-SQLite-PostgreSQL.md)이 이전 배포 문서의 DB 지시보다 우선한다. 원본을 보존할 수 있도록 별도 폴더에서 실행한다. Obsidian에서는 압축을 해제한 폴더를 열면 설계와 결과를 함께 볼 수 있다.

## P05 반출과 보류

[호출 계약](../../docs/40-tasks/PRJ-001-P05.md) · [검증 결과](../../docs/50-results/PRJ-001-P05-result.md) · 독립 시험은 `bundle exec ruby test/outbound_policy_test.rb --seed 1234`로 실행한다. 기본 시험에도 포함된다. 소수 취소 경계 검증은 [ADR-DEV-006](../../docs/30-decisions/ADR-DEV-006-SQLite-Cancellation.md)을 반영한 신규 SQLite 실습 DB 기준이다.

## P04 다건 반입확정

[입력과 재처리 예시](../../docs/40-tasks/PRJ-001-P04.md) · [시험 결과](../../docs/50-results/PRJ-001-P04-result.md)

RECEIPT_CONFIRM의 call은 기존 단건과 lines 배열을 모두 지원한다. 이 시나리오의 batch는 실패한 전표 이후에도 계속 처리하므로 반환 배열에서 전표별 status를 확인한다. 독립 시험은 `bundle exec ruby test/receipt_document_test.rb --seed 1234`로 실행한다. 기본 a7_test.rb에도 포함된다.

## 독립 실행

Ruby 3.3, Bundler와 Gemfile의 의존성이 필요하다. Windows에서는 run.cmd를 사용한다. 잠금 파일은 Linux에서 생성했다. Windows의 Bundler가 플랫폼을 찾지 못하면 해당 PC에서 아래 명령으로 현재 플랫폼을 추가한 후 설치한다.

```powershell
bundle lock --add-platform (ruby -e "puts Gem::Platform.local")
```

```sh
bundle install
bundle exec ruby test/sqlite_check.rb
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

## SQLite 실행 기준

test/sqlite_check.rb는 메모리 DB에서 EX-007, 외래키, 무결성 및 진단 SQL을 검사한다. 파일을 덮어쓰지 않고 실행 환경을 점검할 때 이 명령을 사용한다. Ruby와 Active Record 기반 실습이며 완성된 Rails 웹 앱은 아니다.

통합 실습은 test/full_setup.rb가 db 폴더의 SQLite 전용 SQL을 01_schema → 02_lab → 03_masters → 07_documents → 10_shipping → 12_ex007 순으로 실행한다. 03_seed와 bridge 파일은 별도 단계 시험용이므로 모든 SQL을 일괄 실행하지 않는다. 메모리 DB는 프로세스 종료 시 사라진다.

PostgreSQL 이식 시 키 발급, 수량 정밀도, 제약조건, 업무일 및 행 잠금을 재검증한다. 현재 PostgreSQL 연결이나 데이터 이관은 제공하지 않는다. db003, test/oracle_*.rb 및 배포 당시 설계·결과서는 과거 자료다. 현재 실행 절차에서 제외한다. 실습용 권한 검사를 실제 서비스에 재사용하지 않는다.

## SQLite 인덱스

[ADR-DEV-004](../../docs/30-decisions/ADR-DEV-004-SQLite-Indexes.md)의 부분 인덱스 세 개는 db/01_schema.sql에 포함된다. 신규 DB에 별도 설치하지 않는다. [이관·검증 결과](../../docs/50-results/PRJ-001-P03-01-A.md)를 확인한다.
