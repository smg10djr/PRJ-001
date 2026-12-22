---
project: PRJ-001
id: LLM-01-PROMPT
status: ready
date: 2026-12-22
---
# LLM-00·LLM-01 착수 검토와 도착 등록 제안 서버 · Claude Code 전달 문구

다른 세션의 로컬 Claude Code에 붙여 넣는 지시문이다. 원문은 고치지 않고 보존한다. 목록은 [지시문 모음](PRJ-001-Prompt-Index.md)에 있다.

- 제공: 2026-12-22. 설계·작업서 일원화([f7ddeb6](https://github.com/smg10djr/PRJ-001/commit/f7ddeb669b3d40ff27a9c0e6a4a3708cd03d643d)) 뒤 사용자가 "다른 세션에서 개발할 작업 지시서"를 요청했다.
- 사용자 결정(2026-12-22): **Q12 변경 — MVP S2 적치보다 먼저 LLM 개발을 재개한다. 이번 범위는 LLM-01까지다.** LLM-00의 ADR은 사용자 승인을 받은 뒤에만 LLM-01 구현과 DDL 적용을 시작한다. MVP S2~S5 보류는 그대로다.
- 근거: [설계서 §9](../20-spec/PRJ-001-LLM-Input-Plan.md), [작업서](PRJ-001-LLM-Plan.md) §0~§5·§9, [결정 001](../30-decisions/PRJ-001-LLM-Input-Decision-001.md), [교차 검토 종합](../70-review/chatgpt/PRJ-001-LLM-Input-Review-Final.md)
- 결과: 다른 세션이 브랜치 `llm-01`에서 진행할 예정.

````text
PRJ-001의 LLM 대화형 입력 LLM-00(착수 검토·ADR)과 LLM-01(도착 등록 제안 서버)을 진행해 주세요. 2026-12-22 사용자가 Q12를 바꿔 MVP S2보다 먼저 LLM 개발을 재개했고 범위는 LLM-01까지입니다. 진행은 두 단계이며 A단계가 끝나면 반드시 멈추고 사용자 승인을 받아야 합니다.

## 0. 준비
1. `git switch main && git pull` 후 f7ddeb6(LLM 설계·작업서 일원화) 이후의 main인지 확인합니다. 추적 파일에 미커밋 변경이 있으면 멈추고 알려 주세요. 미추적 파일 `docs/40-tasks/PRJ-001-AUTO-18-EVID-01.md`, `docs/40-tasks/auto18-drafts/`는 다른 작업이므로 건드리지 않고 커밋에 넣지 않습니다.
2. 새 브랜치 `llm-01`을 만듭니다. 기존 브랜치는 건드리거나 지우지 않습니다.
3. 시작 전 기준을 확인해 결과서에 적습니다.
   - `app/prj001`에서 `ruby bin/check.rb` PASS (단계 수와 rails 시험 건수 기록)
   - 저장소 루트에서 `py -3 tools/inbound.py check`
   실패하면 멈추고 오류와 경로를 보고합니다.

## 1. 먼저 읽을 문서
- AGENTS.md, CLAUDE.md, app/wms/CLAUDE.md(E1~E6), docs/wiki/운영지침.md, docs/wiki/index.md
- docs/00-Development-Guide.md, docs/00-Start.md, docs/40-tasks/PRJ-001-Prototype-Progress.md, docs/40-tasks/PRJ-001-PM-03.md
- **docs/20-spec/PRJ-001-LLM-Input-Plan.md (§9 승인 결정이 유일한 기준)**
- **docs/40-tasks/PRJ-001-LLM-Plan.md (§0~§5 상세, §9 시험 T01~T18)**
- docs/30-decisions/PRJ-001-LLM-Input-Decision-001.md, docs/70-review/chatgpt/PRJ-001-LLM-Input-Review-002.md(R13~R20)·003(R21·R22)·Final, docs/70-review/claude/PRJ-001-LLM-Input-Review-002-Response.md(N1·N2)
- docs/20-spec/PRJ-001-SQL-Principles.md(SQL-01~12), docs/20-spec/PRJ-001-P09-02-API.md(도착 등록 계약), ADR-DEV-002·005·020·024
- 코드(읽기): 작업서 §2 표의 파일 전부. 특히 app/wms/lib/wms/{authenticator,principal,dev_login,engine_gateway,execution_policy,busy,error_mapper,read_access,read_refusal,engine_schema}.rb, app/wms/config/initializers/wms.rb, app/wms/app/controllers/api/base_controller.rb, ui/base_controller.rb, app/prj001/lib/{business_engine,documents,execution_policy}.rb, app/prj001/db/16_auth.sql, app/wms/test/support/*

승인된 설계 결정 5건(UI 세션 전용 확정·취소, 제안 테이블 1개와 정책 훅 소비, 제안 행↔결과 ID 감사 연결, 도착 보조 조회 ARRIVAL_REGISTER, 확정 화면 표시 확대)은 다시 묻지 않습니다.

## 2. A단계 · LLM-00 착수 검토와 ADR 초안 (코드·DB 변경 금지)
1. 작업서 §2.1의 "코드에서 확인한 사실"을 현재 코드와 다시 대조합니다. 달라진 점은 파일:줄로 적습니다.
2. ADR 초안 `docs/30-decisions/ADR-DEV-025-LLM-Proposal.md`(status: draft)를 write-adr 스킬 형식으로 작성합니다. 담을 내용:
   - 제안 테이블: 이름, 위치(엔진 SQL `app/prj001/db/17_*.sql`로 둘지 WMS 쪽으로 둘지와 근거), 열·자료형·NOT NULL·CHECK(상태별 처리 시각/처리자, 결과 ID 정확히 하나)·FK·UNIQUE·인덱스, 실행용 DDL 원문
   - 적용 방법: `Wms::EngineSchema` 로드 순서, 새 DB·기존 시연 DB·테스트 DB 각각의 적용과 중복 적용 방지, 되돌리기 방법. 데이터가 있는 DB에 전체 초기화 파일을 재실행하지 않음
   - 상태 전이(PENDING/CONFIRMED/CANCELLED/EXPIRED), 30분 만료, 사용자당 대기 20건, submission_id와 서버 request_key, 환경·인스턴스 식별
   - 시연 검증기: 활성 조건(환경변수 이름), production 기동 거부, `urn:wms:dev` 발급자·subject 매핑, 토큰 저장·폐기
   - 자격 종류(kind): Principal에 넣는 방법, 일반 쓰기 API에서 MCP 자격 거절을 공통 처리하는 위치
   - ProposalExecutionPolicy: begin_attempt!에서 검토값 재비교, record_success!에서 조건부 갱신 1건 + 상위 호출, legacy 모드 거절(N1), call은 권한만(N2)
   - 오류: 신규 엔진 오류 계열 클래스와 ErrorMapper 코드·HTTP 상태(작업서 §5 표 기준)
   - 엔진 소스를 고치지 않는다는 확인, 고쳐야 한다면 그 근거와 회귀 범위
   - 기각 대안(서명 토큰, agent_id 사용, 새 감사 kind)과 이유
3. 결과서 `docs/50-results/PRJ-001-LLM-00-result.md`: 기준 커밋, 기준 검사 결과, 문서·코드 차이표, LLM-01 허용 파일 목록 초안, 시험 파일 목록과 T번호 대응, 사용자 질문.
4. A단계 산출물만 커밋하고 푸시합니다(`docs: LLM-00 착수 검토와 ADR-DEV-025 초안`).
5. **여기서 멈춥니다.** 사용자에게 (a) ADR-DEV-025 승인 여부 (b) DDL 적용과 `app/prj001/db/` 수정 승인 (c) 남은 질문을 각각 추천안과 함께 묻습니다. 명시적 승인 전에는 B단계를 시작하지 않습니다. 승인 내용은 ADR status와 결과서에 그대로 기록합니다.

## 3. B단계 · LLM-01 도착 등록 제안 서버 (A단계 승인 뒤)
범위는 **도착 등록(ARRIVAL_REGISTER) 한 Action**입니다.

포함:
- 승인된 DDL 적용과 EngineSchema 연결
- 시연 검증기와 자격 종류 구분, 기존 일반 쓰기 API의 MCP 자격 거절
- `WMS_LLM_PROPOSE=1` 끄기 스위치(끄면 발행·실행 차단, 대기 건 무효화)
- 제안 발행 서비스와 `POST /api/v1/mcp/proposals/arrivals`, `GET /api/v1/mcp/proposals/:id` (MCP 자격 전용)
- 확정·취소 서비스와 `POST /ui/proposals/:id/confirm`, `POST /ui/proposals/:id/cancel` (본인 UI 세션 + CSRF만, 응답은 최소 결과 표시 또는 303)
- ProposalExecutionPolicy, 오류 분류·ErrorMapper, 감사 연결(제안 행 ↔ COMMAND_COMMITTED)

제외: 목록·상세 화면과 메뉴(LLM-02), MCP 어댑터·조회 도구·도착 후보 API(LLM-03), 예정·검수·입고 확정 제안(LLM-04), PostgreSQL 동시성 판정, 엔진 소스 변경(필요하면 멈추고 보고).

순서:
1. **시험을 먼저 씁니다.** 작업서 §9의 T01~T07, T11~T15를 도착 경로로 작성합니다(test-writer 서브에이전트 사용 가능). 경합(T13·T15)은 독립된 두 SQLite 연결로 시점을 명시적으로 동기화하고 sleep에 의존하지 않습니다. 엔진 시험은 WmsTestDatabase로 외부 테스트 트랜잭션을 끕니다. T16(CSRF)은 LLM-02 범위지만 확정·취소 POST가 CSRF 없이 거절되는지 한 건은 이 단계에서 해당 시험에서만 CSRF를 켜고 확인합니다.
2. 구현합니다. 엔진은 외부 transaction·with_lock으로 감싸지 않고(E2), 요청키는 서버가 발급하며(E3), 시도마다 정책을 새로 만듭니다(E6). 갱신 0건을 성공으로 보지 않습니다. 기존 시험 기대값·검산을 완화하지 않습니다.
3. 여러 파일을 고칠 때는 `PRJ001_HOOK_TESTS=0`으로 훅 시험을 끄고 마지막에 전체 검사를 실행합니다. DDL 폴더 수정 시 훅이 확인을 물으면 승인된 ADR 범위인지 확인하고 진행합니다.
4. 검증:
   - `app/wms`에서 `ruby bin/rails test` (새 시험은 harness.yml의 rails 묶음에 포함됨)
   - `app/prj001`에서 `ruby bin/check.rb` PASS
   - 루트에서 `py -3 tools/inbound.py check`, `git diff --check`
   - 개발 로그인(WMS_DEV_LOGIN=1)과 시연 시드로 실제 서버를 띄워 발행 → 확정 → 재제출 → 취소를 한 번 수동 확인(curl과 브라우저). 못 하면 미검증으로 적습니다.
5. 독립 검토: critical-reviewer 서브에이전트로 변경분을 검토하고 보고서를 `docs/70-review/claude/PRJ-001-LLM-01-Review-001.md`에 둡니다. Critical·High는 고친 뒤 재검토합니다. 자체 평가만으로 완료를 선언하지 않습니다(DP-12).

## 4. 결과 기록과 제출
- 결과서 `docs/50-results/PRJ-001-LLM-01-result.md`: 기준 커밋, 변경 파일과 ADR 허용 범위 차이, 시험별 T번호·명령·기대값·실제값·통과/실패/미실행 사유, 정합성 전후 건수(도착 문서·누계·재고·원장·최초 감사·재현 감사·제안 행), 경합·롤백·응답 유실 결과, SQL-01~12 적용 내역(호출당 조회 범위, 측정 또는 미측정 사유), 남은 위험과 LLM-02 이후 승인 범위.
- SQLite 결과를 PostgreSQL 잠금·성능 판정으로 쓰지 않습니다(미검증 명시).
- 위키: 인증권한, 개발현황(LLM 입력 행), 미결사항, log.md를 갱신하고 작업 일지에 요약합니다(PM-03).
- 커밋 후 `llm-01` 브랜치를 푸시하고 PR을 만듭니다. CI(SQLite·PostgreSQL 16)가 통과해야 병합 후보입니다. 병합은 사용자 지시를 받은 뒤에 합니다.

## 5. 멈춤 조건 (멈추고 원인·영향·제안을 보고)
- 기준 검사 실패, 또는 작업 중 `bin/check.rb`·inbound check 실패를 원인 확인 없이 넘겨야 하는 경우
- 엔진 소스(app/prj001/lib) 변경이 필요해진 경우
- ADR에 없는 영구 테이블·컬럼·인덱스·제약, 트리거, 기존 DDL 수정이 필요해진 경우
- 정책 훅으로 업무·제안 소비·성공 감사의 원자성을 증명하지 못한 경우(T14 실패) — 해당 경로를 열지 않습니다
- 승인 결정 5건과 코드가 충돌하는 경우

최종 보고는 한국어로, 완료한 것·시험 결과·미검증 항목·다음 승인 요청을 구분해 주세요.
````
