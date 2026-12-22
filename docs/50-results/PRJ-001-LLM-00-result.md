---
project: PRJ-001
id: LLM-00-RESULT
status: draft
date: 2026-12-22
scope: LLM-00 착수 검토 (문서만, 코드·업무 DB 변경 없음)
---
# LLM-00 착수 검토 결과

[ADR-DEV-025 초안](../30-decisions/ADR-DEV-025-LLM-Proposal.md) · [작업서](../40-tasks/PRJ-001-LLM-Plan.md) · [지시문](../40-tasks/PRJ-001-LLM-01-prompt.md) · [결정 001](../30-decisions/PRJ-001-LLM-Input-Decision-001.md)

**판정: 엔진 소스를 고치지 않고 LLM-01을 구현할 수 있다. ADR-DEV-025와 DDL 적용은 사용자 승인 대기이며, 승인 전에는 구현을 시작하지 않는다.**

## 1. 기준과 환경

|항목|값|
|---|---|
|기준 커밋|main `551dc83`. 일원화 커밋 `f7ddeb6` 이후다|
|브랜치|`claude/project-thread-oeg6ig`. 지시문의 `llm-01` 대신 이 작업 환경에 지정된 브랜치를 썼다|
|환경|Linux, Ruby 3.3.6, SQLite. 지시문은 Windows PC 기준이다|
|재개 근거|2026-12-22 사용자가 Q12를 바꿔 LLM-01까지 재개했고, 같은 날 검토 내역 확인 뒤 개발을 시작하라고 요청했다|

|명령|기대|실제|
|---|---|---|
|`ruby bin/check.rb` (`app/prj001`)|SQLite 단계 모두 통과|22단계 PASS. rails 352건 8,606단언, a7 166건 2,202단언, EX-007 28표 78행, 불변식 통과. 시간을 줄이려고 `--only`로 3묶음을 병렬 실행했다|
|PostgreSQL 5단계|이번 범위 아님|미실행(`DATABASE_URL` 없음)|
|`python3 tools/inbound.py check`|일치|PASS, 11개 소스, 8개 엔터티|

## 2. 교차 검토 반영 확인

|지적|ADR 반영|
|---|---|
|R13 성공 훅이 기존 감사를 보존|A6, 확정 절의 `record_success!`|
|R14 신규와 재현 분리|`begin_attempt!`·`authorize_replay!`의 상태 분기|
|R15 예외 분류|`ProposalError`를 엔진 오류 계열로 등록|
|R16 Bearer로 세션 자격을 만들지 못하게|A3·A4·A5|
|R17 트랜잭션 안 재비교, 변경 뒤 재사용 금지|`begin_attempt!` 비교, `BASIS_CHANGED` 취소|
|R18 도착 조회 거절 감사|LLM-03 범위라 이번 ADR에서 제외. 발행 거절은 기존 `DENIED` 경로를 쓴다|
|R19 결과 연결과 보존|결과 ID 2열과 유일 인덱스, 보존 규칙|
|R20 시험 전제 교체|작업서 T01~T18에 이미 반영됨|
|R21·N1 legacy와 일반 정책 차단|게이트웨이가 엔진 호출 전에 중단|
|R22·N2 `call`은 권한만|훅 표에 명시|

## 3. 문서와 코드 대조

작업서 §2.1의 사실은 현재 코드와 같다. 아래는 확인하면서 새로 알았거나 문서와 다른 점이다.

|항목|확인 결과|위치|영향|
|---|---|---|---|
|SQLite 트랜잭션 방식|검토서 003과 작업서는 미확인으로 적었다. 실제 값은 `immediate`다|`app/wms/config/database.yml:26`|읽기 뒤 쓰기 승격 실패는 생기지 않는다. T15는 BUSY가 트랜잭션 시작에서 나는 경우로 작성한다|
|도크 이름|`location`에는 이름 열이 없고 유형과 번호만 있다|`app/prj001/db/01_schema.sql:5`, `12_ex007.sql:8`|결정 5의 도크명은 "입고장 1"처럼 유형과 번호로 표시한다|
|단위 환산|환산표가 없고 `product.base_uom`만 있다|`app/prj001/db/12_ex007.sql:5`|기준단위 수량만 받는다|
|Principal 생성 지점|운영 코드 2곳, 시험 보조 1곳|`authenticator.rb:30`, `dev_login.rb:67`, `test/support/auth_support.rb:27`|자격 종류를 필수로 바꿔도 수정 범위가 작다|
|`TestVerifier`|클레임에 자격 종류가 없다|`app/wms/lib/wms/auth/test_verifier.rb`|기존 시험은 `API`, 신규 시험은 `MCP`를 발급하도록 확장한다|
|개발 로그|개발 환경은 로그 수준을 낮추지 않아 SQL에 값이 그대로 남는다|`app/wms/config/environments/development.rb`, `lib/wms/sql.rb:12`|T06의 "키 원문 없음"을 지키려면 A9가 필요하다|
|제안 화면|LLM-01에는 `/ui/proposals/:id`가 없다|`app/wms/config/routes.rb`|성공 시 `/ui/inbound`로 이동한다. 발행 응답의 `view_path`는 LLM-02 전까지 404다|
|작업서의 `environment_id`·`client_label`|ADR에서 뺐다|작업서 §4.1|이유는 ADR의 스키마 절에 적었다|

## 4. 사전 확인 실험

승인 전에 ADR의 핵심 전제가 성립하는지 확인했다. 저장소 밖 임시 스크립트가 ADR의 DDL 원문을 임시 SQLite 파일에 적용하고 시제품 정책을 실제 엔진에 연결했다. 스크립트와 DB는 저장소에 넣지 않았으며 LLM-01의 정식 시험을 대신하지 않는다.

|확인|기대|실제|
|---|---|---|
|제안 갱신 0건, 갱신 뒤 감사 쓰기 실패|업무·제안·감사 전체 롤백|두 경우 모두 번호표를 뺀 전 표가 이전과 같음|
|확정 1회와 같은 키 재실행|도착 30 한 번, 최초 감사 1건, 재현 감사 1건|일치. 보유 재고 증분 0, 불변식 뷰 0행|
|다른 제안이 40을 먼저 저장한 뒤 30 확정|상한 100 이내여도 거절|`PROPOSAL_CHANGED`, 누계 40, 대기 유지|
|비교 뒤 커밋 전에 다른 연결이 쓰기 시도|끼어들지 못함|다른 연결이 BUSY, 확정 성공|
|상태별 제약|잘못된 행 거절|정상 5종 저장, 잘못된 20종 거절, 외래키 위반 0|
|대기 건수 조회|사용자·상태·만료로 범위 한정|`ix_llm_proposal_pending` 인덱스 검색|

4건 40단언 통과. 두 연결의 동시 발행·취소 경합(T13)과 BUSY 재시도(T11)는 확인하지 않았다.

## 5. LLM-01 허용 파일 초안

|구분|파일|
|---|---|
|DDL (신규, 승인 필요)|`app/prj001/db/17_llm_proposal.sql`|
|신규 코드|`app/wms/lib/wms/` 아래 제안 설정·시연 검증기·발행·검토값 계산·확정과 취소·`proposal_execution_policy.rb`·`proposal_error.rb`, MCP 컨트롤러와 `Ui::ProposalsController`|
|수정 코드|`principal`, `authenticator`, `dev_login`, `engine_gateway`, `error_mapper`, `engine_schema`, `auth/test_verifier`, `api/base_controller`, `config/initializers/wms.rb`, `config/routes.rb`, `lib/tasks/wms.rake`|
|주석만|`app/prj001/db_pg/loader.rb`의 표 구성 설명|
|시험|아래 표의 파일, `test/support/auth_support.rb`, 자격 종류로 영향받는 기존 시험|
|문서|LLM-01 결과서, 이 ADR의 승인 상태, 위키와 일지|
|제외|`app/prj001/lib`, DDL 01~16번, `roles.rb`, `harness.yml`(기존 rails 묶음에 포함됨), 화면·메뉴·MCP 어댑터|

|시험 파일 후보 (`app/wms/test/`)|시험|
|---|---|
|`integration/api/v1/mcp_arrival_proposals_test.rb`|T01, T05, T07, 발행 T04|
|`integration/ui/proposal_confirm_test.rb`|T02, T03, T04, T06, CSRF 1건|
|`lib/wms/proposal_execution_policy_test.rb`|T01의 N2, T02의 N1, T11, T14|
|`lib/wms/proposal_concurrency_test.rb`|T13, T15 (독립된 두 연결)|
|`lib/wms/proposal_config_test.rb`|T07, T12의 기동 거부|
|`integration/api/v1/credential_kind_test.rb`|T12의 기존 API 우회 거절|
|`lib/wms/proposal_schema_test.rb`|제약, 기존 DB 적용과 중복 적용 방지|

## 6. SQL 원칙 점검

발행과 재비교는 제안 1건, 해당 예정행(1~100개), 도크, 상품, LOT만 키로 읽는다(SQL-01·08). 누계는 예정행별 `arrival_line` 합계이며 `ix_al_plan`을 쓴다. 원장을 다시 합산하지 않고 기존 엔진 검산도 바꾸지 않는다(SQL-04). 호출당 SQL 수와 읽기량은 구현 전이라 미측정이다.

## 7. 사용자 질문

|번호|질문|추천|
|---|---|---|
|1|ADR-DEV-025의 A1~A9를 승인하는가. 재기동 시 대기 제안 무효(A2)를 포함한다|승인|
|2|DDL 1개 파일을 `app/prj001/db/`에 추가하고 새 DB와 기존 시연 DB에 적용하는 것을 승인하는가|승인|

그 밖에 LLM-01을 막는 질문은 없다.

## 8. 미검증

- LLM-01 시험 T01~T07·T11~T15는 미작성·미실행이다.
- PostgreSQL, 실제 브라우저 확인, MCP SDK와 Claude Desktop 설정 형식은 확인하지 않았다.
- ADR 초안의 독립 검토는 받지 않았다. 작성자 본인의 사전 확인만 있다.

위키 참조: 운영지침·지식 지도·인증권한·미결사항 / 갱신: 인증권한·미결사항·개발현황·log, 결정 대장, 작업 일지.
