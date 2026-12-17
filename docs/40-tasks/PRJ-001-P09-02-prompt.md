---
project: PRJ-001
id: P09-02-PROMPT
status: ready
date: 2026-12-17
---
# P09-02 반입 업무 API · Claude Code 전달 문구

프로젝트 채팅에서 로컬 Claude Code에 붙여 넣도록 제공한 원문이다. 고치지 않고 보존한다. 목록은 [지시문 모음](PRJ-001-Prompt-Index.md)에 있다.

- 제공: 2026-12-17 23:49 KST
- 근거: [작업서](PRJ-001-P09-02.md), [시험표](PRJ-001-P09-02-tests.md), [API 계약](../20-spec/PRJ-001-P09-02-API.md)
- 함께 안내한 점: 계약 문서의 "제안" 3건(PLAN_REQUIRED, DOCUMENT_CONFLICT, SCOPE)을 계약대로 구현하게 했다. 사용자가 지시문을 보낸 것을 동의로 보고 "사용자 확인 후 구현"으로 정리했다.
- 결과: PR 17(p09-02), 독립 검토 후 [후속 수정](PRJ-001-P09-02-fix-prompt.md)을 거쳐 main 827c033 병합 · [결과서](../50-results/PRJ-001-P09-02-result.md)

```text
P09-02 반입 업무 API를 구현합니다. 최신 main은 50eeaf7(PR 16) 이후입니다.

1. 준비
- 현재 브랜치에 커밋 안 된 변경이 있으면 먼저 알려 주고 멈추세요. 없으면 main으로 전환해 git pull 한 뒤 새 브랜치 p09-02를 만드세요. 기존 auth-04, auth-04-fix 브랜치는 건드리지 마세요.
- 다음 문서를 먼저 직접 읽으세요.
  - 공통 지침: AGENTS.md, CLAUDE.md(E1~E6), docs/wiki/운영지침.md, docs/wiki/index.md
  - Wiki: docs/wiki/프로젝트관리/개발현황.md·로드맵.md·미결사항.md, docs/wiki/업무/반입.md·권한관리.md
  - P09-02: docs/40-tasks/PRJ-001-P09-02.md, PRJ-001-P09-02-tests.md, docs/20-spec/PRJ-001-P09-02-API.md, docs/50-results/PRJ-001-P09-02-design.md
  - P09·AUTH: docs/40-tasks/PRJ-001-P09.md, docs/50-results/PRJ-001-P09-01-result.md, docs/30-decisions/ADR-DEV-014-AUTH-04.md, ADR-DEV-015-AUTH-04.md, docs/50-results/PRJ-001-AUTH-04-F-result.md
- 작업서의 설계 기준은 5e5ce88입니다. 현재 main(특히 AUTH-04로 바뀐 app/wms)과의 차이를 먼저 확인해 결과서에 적으세요.

2. 범위 (작업서 그대로)
- POST 4개만 추가합니다: /api/v1/inbound-orders(INBOUND_REGISTER), /api/v1/arrivals(ARRIVAL_REGISTER), /api/v1/inbound-inspections(INSPECTION_REGISTER), /api/v1/custody-returns(CUSTODY_RETURN).
- 기존 /api/v1/receipts의 요청·응답 계약은 그대로 둡니다. 명령명은 서버가 경로별로 고정합니다. 동적 명령명이나 임의 Action 경로를 열지 마세요.
- 컨트롤러는 기존 BaseController의 인증, JSON 객체 파싱, 1 MiB 제한, 허용 필드 검사, 오류 구조를 그대로 씁니다.
- 계약 문서의 제안 사항(PLAN_REQUIRED 거절, DOCUMENT_CONFLICT 409, SCOPE 403)은 계약대로 구현하고, 결과서에 "사용자 확인 후 구현"이라고 적으세요.

3. 권한 연결 (AUTH-04 이후 기준)
- legacy 모드: AccessPolicy의 허용 코드에 4개를 명시합니다. 창고·화주 검사(WMS_ALLOWED_SCOPES)는 지금처럼 적용합니다.
- user 모드: EngineGateway가 요청마다 새 Wms::ExecutionPolicy를 만들어 authorize:로 넘깁니다(E6, Proc 금지). 역할 매핑은 roles.rb에 이미 있는 INBOUND(예정·도착·검수)와 RETURNER(반송)을 씁니다. 역할 표나 POLICY_VERSION 산식은 바꾸지 마세요.
- 문서형 명령에서 엔진이 다섯 훅(call, begin_attempt!, authorize_replay!, record_success!, record_replay!)을 실제로 부르는지, 감사 행이 doc_request_id에 연결되는지 먼저 확인하세요. 안 되면 엔진을 고치지 말고 멈춰서 보고하세요.
- 거절 기록은 D18~D21을 따릅니다. 권한 거절만 DENIED 1행입니다. 업무 실패는 business_rejection, 장애는 system_fault로 남깁니다. 같은 request_key는 최초 실행자 본인에게만 저장 결과를 주고, 타인·권한 상실은 403입니다.
- E1(서버가 만드는 값), E2(외부 트랜잭션 금지), E3(request_key 재사용), E4(BUSY만 제한 재시도)를 새 경로에도 그대로 지킵니다.

4. 제외 범위
- 엔진(app/prj001), DDL, 트리거, 기존 UK, 승인 YAML과 해시, CI, harness.yml의 기존 단계, 기존 시험의 기대값은 바꾸지 마세요.
- 적치, 출고, 실사, 증빙 HTTP API, 미예정 도착 승인 절차, 화면, 실제 인증기관, PostgreSQL은 범위 밖입니다.
- 범위 밖 문제나 문서와 코드가 충돌하는 곳을 찾으면 고치지 말고 결과서와 보고에 적으세요.

5. 시험
- 시험표 IN02-01~14를 app/wms/test/integration/api/v1와 test/lib/wms에 구현합니다. 기존 관례(use_transactional_tests = false, 시험 DB 초기화, 업무 데이터 직접 삽입 금지)를 따르고 시험 ID를 이름에 넣습니다.
- IN02-10(권한)은 legacy와 user 모드 둘 다 시험합니다. user 모드에서는 역할 없음, 다른 쌍, 권한 철회 뒤 같은 키 재전송, 타인의 같은 키를 확인하고 DENIED 행 수도 검사합니다.
- IN02-13은 실제 두 연결 시험과 대체 시험을 구분해 기록합니다.
- 마지막에 app/prj001에서 PRJ001_HOOK_TESTS=0 ruby bin/check.rb 10단계 통과를 확인하세요. tools/inbound.py check를 작업 전후로 돌리고, python3 tools/schema_erd.py --check도 실행하세요. 실패하면 멈추고 오류와 경로를 보고하세요.

6. 문서와 Wiki (운영지침 적용)
- docs/50-results/PRJ-001-P09-02-result.md를 새로 씁니다. 내용: 기준·완료 SHA, 변경 파일, 실행 명령, 시험 ID별 기대값과 실제값, 미실행 항목과 이유, 사용자 확인이 필요한 제안 사항.
- API 계약(draft)에는 실제 구현과 달라진 점, user 모드 권한·오류 응답만 반영합니다. 승인 상태는 바꾸지 마세요.
- Wiki: 반입·권한관리·개발현황·로드맵·미결사항 중 영향받은 페이지를 갱신하고, log.md 끝에 한 번 기록합니다. 새 페이지는 꼭 필요할 때만 만듭니다.
- 개발현황의 AUTH-04 행에 남은 "low 3건(L1~L3)은 다음 작업" 문구를 "PR 16에서 해결"로 고치세요.
- 작업 일지와 Prototype-Progress를 갱신하고, 결과서에 Wiki 참조·갱신 여부를 한 줄 남기세요.

7. 마무리
- p09-02 브랜치를 푸시하고 main 대상으로 PR을 올리세요. main 병합은 하지 마세요. 독립 검토 뒤 제가 결정합니다.
- 한국어로 보고하세요: PR 링크, 변경 파일, 시험 결과(건수·단언 수·실패), 미실행 항목, 사용자 확인이 필요한 제안, Wiki 참조·갱신 여부.
```
