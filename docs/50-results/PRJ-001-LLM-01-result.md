---
project: PRJ-001
id: LLM-01-RESULT
status: implemented
date: 2026-12-22
scope: LLM-01 도착 등록(ARRIVAL_REGISTER) 제안의 발행·조회·확정·취소 서버. SQLite, 합성 데이터 시연 전용
---
# LLM-01 도착 등록 제안 서버 결과

[ADR-DEV-025](../30-decisions/ADR-DEV-025-LLM-Proposal.md) · [작업서](../40-tasks/PRJ-001-LLM-Plan.md) · [지시문](../40-tasks/PRJ-001-LLM-01-prompt.md) · [독립 검토](../70-review/claude/PRJ-001-LLM-01-Review-001.md) · [LLM-00 결과](PRJ-001-LLM-00-result.md)

**판정: LLM-01 범위의 시험 T01~T07·T11~T15(도착 경로)와 SQLite 전체 검사 22단계가 통과했다.** MCP 토큰은 제안만 만들고, 도착 등록은 제안자 본인이 로그인한 브라우저에서 확정할 때 기존 엔진 명령으로 한 번 실행된다. 화면(LLM-02)과 MCP 서버(LLM-03·04)는 아직 없다.

## 1. 기준과 승인

|항목|값|
|---|---|
|기준 커밋|main `551dc83`, LLM-00 `7ced6f4`|
|구현 커밋|`817bacc`(구현), `5ee2e95`(검토 지적 반영)|
|승인|2026-12-22 사용자가 ADR-DEV-025 A1~A9, DDL 1개 파일의 추가와 새 DB·기존 시연 DB 적용, LLM-01 구현을 승인|
|환경|Linux, Ruby 3.3.6, SQLite|

## 2. 변경

|구분|파일|
|---|---|
|DDL|`app/prj001/db/17_llm_proposal.sql`. ADR 원문 그대로이며 표 1개, 인덱스 3개, 트리거 0개|
|발행·확정·취소|`app/wms/lib/wms/`의 `proposals`, `arrival_input`, `arrival_preview`, `proposal_execution_policy`, `proposal_error`|
|스위치·인증|`llm_propose`, `demo_token_verifier`, `strict_json`, `principal`, `authenticator`, `dev_login`, `auth/` 2개, `api/base_controller`|
|경로|`POST /api/v1/mcp/proposals/arrivals`, `GET /api/v1/mcp/proposals/:id`, `POST /ui/proposals/:id/confirm`, `POST /ui/proposals/:id/cancel`|
|연결|`engine_gateway`, `error_mapper`, `engine_schema`, `config/initializers/wms.rb`, `routes.rb`|
|설치|`llm_schema_install`, `wms:llm:install`, `wms:llm:token`|
|기존 시험 수정|`authenticator_test`(자격 필드 1개), `inbound_documents_lib_test`와 `ui_stack_test`(승인된 경로 2개). 정확한 목록 비교는 그대로다|

LLM-00에서 정한 허용 파일과 다른 점은 `config/initializers/filter_parameter_logging.rb` 1개다. 검토 2번 지적에 따라 제안 입력을 요청 로그에서 가렸다. 엔진 소스 `app/prj001/lib`, DDL 01~16번, `roles.rb`, `harness.yml`은 바꾸지 않았다.

## 3. 시험

`app/wms`에서 `ruby bin/rails test`. 새 시험은 59건 394단언이다.

|번호|기대|실제|파일(`app/wms/test/`)|
|---|---|---|---|
|T01|대기 1건만 생기고 업무 표는 그대로. 잘못된 입력 18종, 서버 값 5종, 중복 JSON 키 거절. `call`은 제안을 읽지 않음|통과|`mcp_arrival_proposals_test`, `proposal_execution_policy_test`|
|T02|Bearer 단독·세션과 혼합 모두 403. legacy, 다른 자격, 다른 제안 문맥은 엔진 호출 전에 중단|통과|`proposal_confirm_test`, `proposal_execution_policy_test`|
|T03|만료 1ms 전 실행, 정각부터 거절. 실행 중 만료되면 전체 롤백. 폼의 추가 값은 무시|통과|같음|
|T04|타인 404, 권한 회수 뒤 조회·확정·취소·재현 모두 403과 거절 감사|통과|같음|
|T05|같은 발행은 기존 제안을 돌려주고 만료를 늘리지 않음. 다른 내용은 409|통과|같음|
|T06|제안과 최초 감사 1:1, 행위자는 UI 사용자, 재현 감사는 따로. 로그에 키·토큰·입력 없음|통과|`proposal_confirm_test`|
|T07|21번째 대기 409, 타 화주·한도 초과·마감일 거절, 끄면 전부 404, 다시 켜도 옛 제안은 되살아나지 않음|통과|`mcp_arrival_proposals_test`, `proposal_config_test`|
|T11|BUSY 시도마다 새 정책과 같은 키. 소진하면 503이고 제안은 대기 유지. 외부 트랜잭션 거절|통과|`proposal_execution_policy_test`|
|T12|MCP 토큰은 다른 API 경로 전부에서 403. 자격 누락·위조는 401. 위험 설정은 기동 거부|통과|`credential_kind_test`, `proposal_config_test`|
|T13|대기 19건에서 두 발행은 1건만 성공. 이중 클릭은 1회 실행. 확정과 취소는 먼저 잠근 쪽만 성공|통과|`proposal_concurrency_test`|
|T14|갱신 0건과 감사 실패 때 도착·제안·감사 모두 롤백. 응답 유실 뒤 같은 결과. 잘못된 결과 참조 거절|통과(문서 경로)|`proposal_execution_policy_test`|
|T15|누계가 바뀌면 30도 70도 거절. BUSY 사이와 대기 중의 변경도 거절|통과|`proposal_execution_policy_test`, `proposal_concurrency_test`|
|표·설치|상태별 제약 17종 거절, 기존 DB에 한 번만 추가, 실패 때 원상 유지|통과|`proposal_schema_test`|

T13·T15의 경합은 실제 SQLite 연결 두 개로 했고, SQLite가 대기를 알린 시점에 앞선 연결을 풀어 순서를 정했다. T14의 명령 경로(`RECEIPT_CONFIRM`)와 T15의 다른 Action은 LLM-04 범위라 실행하지 않았다.

|전체 검사|결과|
|---|---|
|`ruby bin/check.rb` SQLite 22단계(두 묶음으로 나눠 `--only` 실행)|PASS. rails 411건 9,005단언, a7 166건 2,202단언, EX-007 28표 78행, 불변식|
|`python3 tools/inbound.py check`|PASS (11소스 8엔터티)|
|`git diff --check`|이상 없음|
|PostgreSQL 5단계|이 환경에서 미실행. CI의 PostgreSQL 작업 결과는 PR에서 확인한다|

검사 도중 경로 수와 자격 필드를 정확히 비교하는 기존 시험 3건이 실패했다. 원인이 승인된 추가임을 확인하고 기대 목록에 그 항목만 더했다.

## 4. 정합성 전후

예정 100인 예정행에 30을 제안하고 확정한 뒤 다시 제출한 실제 서버 결과다(`5ee2e95`, 개발 로그인, CSRF 켜짐).

|항목|제안 뒤|확정 뒤|재제출 뒤|
|---|---:|---:|---:|
|도착 문서|0|1|1|
|도착 누계|0|30|30|
|최초 감사(도착)|0|1|1|
|재현 감사|0|0|1|
|제안 상태|PENDING|CONFIRMED|CONFIRMED|

재고와 원장이 도착 확정으로 늘지 않는 것은 T06에서 0으로 확인했다. 같은 서버에서 취소한 제안의 확정은 409였다. 재기동하자 남은 대기 제안은 `INSTANCE_ENDED`로 끝났고 이미 확정한 제안은 같은 결과로 재현됐다. 화면이 없어 curl로 브라우저 요청을 흉내 냈으며, 실제 브라우저로는 확인하지 않았다.

## 5. SQL 원칙

|항목|내용|
|---|---|
|범위(SQL-01·02·08)|제안 1건과 입력에 든 예정행·상품·LOT·도크만 번호로 읽는다. 줄마다 조회하지 않는다|
|반복 조회(SQL-03)|확정의 검토값 재계산은 엔진 잠금 안에서 변경을 찾기 위한 의도된 재조회다|
|원장(SQL-04·11)|원장을 다시 합산하지 않는다. 기존 엔진 검산과 차단 시점은 그대로다|
|누계|`arrival_line`을 `ix_al_plan`으로 읽는다. 대기 건수는 `ix_llm_proposal_pending`을 쓴다(실행계획 확인)|
|호출당 SQL|발행은 줄 수와 관계없이 16건. 확정은 일반 도착 등록보다 9건 많다(1줄 41건 대 32건, 100줄 1,328건 대 1,319건)|
|미측정(SQL-10·12)|데이터량을 늘린 읽기량과 지연시간, PostgreSQL 실행계획. 시연 전용 SQLite 기능이라 P08 부하 범위에 넣지 않았다|

SQL 수는 `817bacc`에서 작은 시험 DB로 셌으며 성능 판정이 아니다.

## 6. 켜는 방법

1. 기존 시연 DB라면 먼저 `ruby bin/rails wms:llm:install`을 실행한다. 표를 추가하지 않고 켜면 제안 요청이 500으로 실패한다. 새 시연 DB는 `wms:demo:setup`이 표까지 만든다.
2. `ruby bin/rails "wms:llm:token[demo-operator]"`로 토큰과 해시를 만든다. 원문은 저장되지 않는다.
3. 개발 로그인 설정에 `WMS_LLM_PROPOSE=1`과 출력된 `WMS_LLM_TOKENS`를 더해 서버를 띄운다.

되돌릴 때는 `WMS_LLM_PROPOSE`를 끄고 재기동한다. 표는 남겨 둔다.

## 7. 미검증과 남은 위험

- PostgreSQL 잠금과 동시성. 제안 기능은 SQLite가 아니면 기동을 거부한다.
- 실제 브라우저, Windows PC, 사용자의 기존 시연 DB에 대한 설치.
- 조치 커밋 `5ee2e95`의 독립 재검토. Critical·High가 없어 지시문의 재검토 조건에는 해당하지 않는다.
- 서버는 유효하지만 틀린 상품·LOT 선택을 알아낼 수 없다. LLM-02의 확정 화면에서 사람이 원문과 대조해야 한다.
- 여러 프로세스로 서버를 띄우면 인스턴스가 달라 확정이 거절된다. 단일 프로세스를 전제로 한다.

## 8. 다음 승인

PR 병합과 LLM-02(제안 목록·상세·확정 화면) 재개 여부는 사용자 결정이다. LLM-02 이후는 재개 지시가 없다.

위키 참조: 운영지침·지식 지도·인증권한·개발현황·미결사항 / 갱신: 인증권한·개발현황·미결사항·로드맵·log, 결정 대장, 통합 ERD V2.5, 진행표, 작업 일지.
