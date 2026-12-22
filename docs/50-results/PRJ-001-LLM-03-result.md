---
project: PRJ-001
id: LLM-03-RESULT
status: implemented
date: 2026-12-22
scope: LLM-03 제한 조회 API 5개와 stdio MCP 서버(조회 도구 6개). SQLite, 합성 데이터 시연 전용
---
# LLM-03 제한 조회와 MCP 서버 결과

[작업서 §7](../40-tasks/PRJ-001-LLM-Plan.md) · [연결 안내](../40-tasks/PRJ-001-LLM-Demo-Guide.md) · [ADR-DEV-025](../30-decisions/ADR-DEV-025-LLM-Proposal.md) · [독립 검토](../70-review/claude/PRJ-001-LLM-03-Review-001.md) · [LLM-02 결과](PRJ-001-LLM-02-result.md)

**판정: 시험 T09·T17과 SQLite 전체 검사 22단계가 통과했고, 공식 SDK의 클라이언트로 실제 서버에 연결했다.** Claude는 재고, 감사, 도착 후보를 조회할 수 있다. 제안을 만드는 도구는 LLM-04 범위라 아직 없으며, Windows와 실제 Claude Desktop에서는 확인하지 않았다.

## 1. 기준과 승인

|항목|값|
|---|---|
|기준 커밋|main `60e1d1a` ([PR #98](https://github.com/smg10djr/PRJ-001/pull/98) 병합)|
|구현 커밋|`7a933be` (검토 지적 반영 포함)|
|승인|2026-12-22 사용자가 PR #98 병합과 LLM-03 시작을 지시|
|환경|Linux, Ruby 3.3.6, SQLite|

### 공식 자료로 확인한 것

|항목|확인|
|---|---|
|SDK|공식 Ruby SDK `mcp` 1.14.0, Apache-2.0(일부 MIT). stdio 지원. 함께 설치되는 gem은 `json_schemer`, `hana`, `regexp_parser`, `simpleidn` 4개이고 기존 gem 버전은 그대로다|
|Claude Desktop|Windows 설정은 `%APPDATA%\Claude\claude_desktop_config.json`, `command`·`args`·`env` 형식, 절대 경로 필요, 저장 뒤 재시작([MCP 문서](https://modelcontextprotocol.io/docs/develop/connect-local-servers))|

## 2. 변경 (`app/wms`)

|도구|경로 `/api/v1/mcp/`|권한|반환|
|---|---|---|---|
|`stock_slices`|`stock-slices`|STOCK_READ|구획의 보유·할당·보류 수량|
|`stock_availability`|`stock-availability`|STOCK_READ|상품 1개의 가용 수량|
|`audit_events`|`audit-events`|AUDIT_READ|기간(최대 31일)의 감사 이벤트, 열 8개|
|`arrival_candidates`|`arrival-candidates`|ARRIVAL_REGISTER|예정 문서 1개의 미완료 행, LOT, 도크, 잔량|
|`proposal_status`|`proposals/:id`(기존)|본인과 ARRIVAL_REGISTER|제안 상태와 요약|
|`find_menu`|`menus`|화면별 권한|접근 가능한 화면 이름과 주소|

|구분|파일|
|---|---|
|MCP 서버|`bin/wms_mcp`, `lib/wms_mcp/client.rb`, `lib/wms_mcp/server.rb`, `Gemfile`(`require: false`)|
|조회|`lib/wms/arrival_candidates.rb`, `menu_finder.rb`, `read_params.rb`, `read_refusal.rb`|
|경로|`app/controllers/api/v1/mcp/`의 `base`·`reads`·`proposals`, `config/routes.rb`|
|설정|`config/application.rb`(MCP 폴더를 Rails 로딩에서 제외), `filter_parameter_logging.rb`(문서·LOT·상품코드를 요청 로그에서 가림)|
|기존 시험 수정|`inbound_documents_lib_test`, `ui_stack_test`. 새 조회 경로 5개를 정확한 목록에 더했다|

DDL, 엔진 소스, `roles.rb`, `harness.yml`은 바꾸지 않았다.

### 정한 것

- MCP 서버는 Rails와 다른 프로세스이며 DB에 접속하지 않는다. 주소는 `localhost`로 고정하고 포트만 설정한다. 리다이렉트를 따르지 않고 자동 재전송도 끈다.
- 한 번에 최대 20행, 글자는 항목당 120자다. 상한을 넘겨 요청하면 거절하고 조건을 좁히게 한다.
- 거절 감사의 동작명은 `ARRIVAL_CANDIDATES`를 새로 쓴다. 채널은 기존 `API`를 재사용한다.
- 다른 화주의 예정 문서는 없는 문서와 같은 404다. LLM-01 때 남긴 질문의 답이며, 제안 발행의 403 `SCOPE` 계약은 바꾸지 않았다.
- LOT 표에는 화주가 없다. 목록에는 이 창고·화주가 쓴 LOT만 보이고, 처음 쓰는 LOT는 번호를 정확히 넣어야 찾는다.
- 화면 주소에는 조회 조건을 넣지 않는다. 제안 번호만 예외다.

## 3. 시험

|번호|기대|실제|
|---|---|---|
|T09|허용한 열만, 20행과 120자 경계, 41행이 20·20·1로 누락 없이 나뉨, 주소에 값 없음, 표 변화 없음|통과|
|T17|VIEWER는 재고만, INBOUND는 도착 후보만, AUDITOR는 감사만, RECEIVER는 없음. 거절 1회에 `DENIED` 1건, 알람 0건. 다른 화주와 다른 창고가 섞이지 않음|통과|
|MCP 프로세스|도구는 정확히 6개. 목록 밖 인자와 경로 변경 시도는 서버에 닿지 않음. stdout은 프로토콜만, 토큰이 출력에 없음. 응답이 끊겨도 요청은 1건|통과|

|전체 검사|결과|
|---|---|
|`ruby bin/check.rb` SQLite 22단계(rails와 나머지 21단계로 나눠 `--only` 실행)|PASS. rails 454건 9,415단언, a7 166건 2,202단언|
|`python3 tools/inbound.py check`|PASS (11소스 8엔터티)|
|실제 개발 서버|SDK 클라이언트로 연결해 도구 4개를 호출. 권한 없는 감사 조회는 `DENIED`|
|PostgreSQL 5단계|이 환경에서 미실행. CI 결과는 PR에서 확인한다. 제안 기능은 PostgreSQL에서 켤 수 없다|

지적을 반영한 뒤 변이 4종(자동 재전송, 문서·LOT·도크의 창고 조건 제거)을 넣어 시험이 각각 1건씩 실패하는 것을 확인했다.

## 4. SQL 원칙

|항목|내용|
|---|---|
|SQL-01·02|창고·화주를 필수로 받고 열과 행 수를 고정한다. 감사는 기간도 필수다|
|SQL-06·08|도착 후보는 줄 수와 관계없이 SELECT 4건이다|
|호출당 SQL(인증·권한 포함)|구획 4건, 가용량 3건, 감사 3건, 도착 후보 6건, 메뉴 9건|
|실행계획(SQLite)|예정 문서와 행은 유일키, 누계는 `ix_al_plan`, 사용한 LOT는 재고 유일키를 쓴다. LOT 번호 검색은 `lot`을, 감사 조회는 `auth_audit`를 훑는다. 인덱스 추가는 승인 대상이라 하지 않았다|
|원장(SQL-04)|읽거나 재합산하지 않는다. 가용량은 기존 뷰를 그대로 쓴다|
|미측정(SQL-10·12)|데이터량을 늘린 읽기량과 지연시간, PostgreSQL 실행계획. 시연 전용 기능이라 P08 부하 범위에 넣지 않았다|

## 5. 미검증과 남은 위험

- Windows PC와 실제 Claude Desktop 연결. [연결 안내](../40-tasks/PRJ-001-LLM-Demo-Guide.md)대로 확인이 필요하다.
- 지적을 반영한 최종 코드의 독립 재검토.
- LOT 번호를 정확히 넣으면 다른 화주만 쓰는 LOT의 존재가 드러난다. 자기 문서의 미완료 상품으로 한정되며, 기존 반입 화면의 번호 안내도 LOT를 화주 구분 없이 보여 준다.
- 상품코드로 상품 번호를 찾는 도구가 없다. 미완료 예정 문서 밖의 상품은 사용자가 번호를 알려 줘야 한다.
- 도구 설명은 모델에 대한 안내일 뿐이며, 권한과 확정은 서버와 사람이 막는다. 메일 속 지시에 대한 관찰은 T18에서 한다.

## 6. 다음 승인

PR 병합과 LLM-04(도착 제안 도구부터) 재개 여부는 사용자 결정이다. LLM-04 이후는 재개 지시가 없다.

위키 참조: 운영지침·지식 지도·인증권한·개발현황·미결사항 / 갱신: 인증권한·개발현황·미결사항·로드맵·log, 작업서, 진행표, 작업 일지.
