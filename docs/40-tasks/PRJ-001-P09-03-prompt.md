---
project: PRJ-001
id: P09-03-PROMPT
status: ready
date: 2026-12-18
---
# P09-03 구현 · Claude Code 전달 문구

프로젝트 채팅에서 로컬 Claude Code에 붙여 넣도록 제공한 원문이다. 고치지 않고 보존한다. 목록은 [지시문 모음](PRJ-001-Prompt-Index.md)에 있다.

- 제공: 2026-12-18 08:43 KST. 채팅 코드 블록과 함께 첨부 파일 `P09-03-implement.md`로 제공했다. 아래는 첨부 파일 원문이다. 채팅 코드 블록은 명령의 백틱과 6절 보고 항목의 줄바꿈만 다르고 내용은 같다.
- 근거: [ADR-DEV-017](../30-decisions/ADR-DEV-017-P09-03-Evidence-API.md)(Q1~Q12 추천안 승인), [API 계약](../20-spec/PRJ-001-P09-03-API.md), [작업서](PRJ-001-P09-03.md), [시험표](PRJ-001-P09-03-tests.md)
- 결과: 로컬 Claude Code가 브랜치 `p09-03`에서 구현 예정. 2026-12-18 기준 원격 브랜치는 아직 없다.

````text
P09-03 실사 증빙 HTTP API·감사 조회를 구현해 주세요. 설계와 결정은 승인됐습니다(ADR-DEV-017, Q1~Q12 추천안).

## 0. 준비
1. `git switch main && git pull` 후 main에 ADR-DEV-017이 있는지 확인합니다. 미커밋 변경이 있으면 멈추고 알려 주세요.
2. 새 브랜치 `p09-03`을 만듭니다. 기존 브랜치(auth-04, auth-04-fix, p09-02, p09-03-design)는 건드리거나 지우지 않습니다.
3. 시작 전 기준을 확인합니다.
   - `app/prj001`에서 `ruby bin/check.rb`가 10단계 PASS인지 확인합니다. 기준선은 rails 172건 1716단언, auth 13건입니다.
   - 저장소 루트에서 `py -3 tools/inbound.py check`를 실행합니다.

## 1. 먼저 읽을 문서
- AGENTS.md, CLAUDE.md(E1~E6), docs/wiki/운영지침.md, docs/wiki/index.md
- docs/30-decisions/ADR-DEV-017-P09-03-Evidence-API.md, ADR-DEV-015(D18~D21), ADR-DEV-016
- docs/20-spec/PRJ-001-P09-03-API.md (계약 전체. 특히 2절 BUSY 재시도, 6절 감사 조회와 거절 행 기록, 7절 오류 매핑, 8.1절 404/403 규칙)
- docs/40-tasks/PRJ-001-P09-03.md (구현 순서·허용 파일·제외 범위·완료 기준)
- docs/40-tasks/PRJ-001-P09-03-tests.md (IN03-01~45)
- 코드: app/wms/lib/wms/evidence_service.rb, error_mapper.rb, engine_gateway.rb(with_busy_retry), grants.rb, audit.rb, app/wms/app/controllers/api/base_controller.rb, P09-02의 DocumentsController

## 2. 구현 (작업서 단계 1~6 순서)
- 경로 4개만 추가합니다: POST /api/v1/count-evidences, POST /api/v1/count-evidences/:id/approve, POST /api/v1/count-evidences/:id/cancel, GET /api/v1/audit-events
- user 모드에서만 엽니다. legacy 모드는 네 경로 모두 403 FORBIDDEN입니다.
- 서버 전용 값(행위자, 승인자, grant_id, 업무일, 쌍)은 요청에서 받지 않고 UNKNOWN_PARAM으로 거절합니다.
- 404/403 규칙(8.1절)
  - 등록: 대상 쌍을 먼저 읽고, 대상이 없으면 서비스를 부르지 않고 404를 줍니다.
  - 승인·취소: 서비스 호출 전 사전 검사를 두지 않습니다.
  - NO_GRANT가 나면 DENIED 1행은 그대로 남깁니다. 그 쌍에 역할이 없으면 404, 있으면 403으로 바꿉니다.
  - 해제된 보류에 대한 등록은 같은 쌍 COUNTER에게 422 NOT_OPEN_SHORTAGE입니다(Q12).
- 승인·취소 재전송(Q6-B): EVIDENCE_STATE 직후 "같은 사용자·같은 결과(취소는 같은 사유)"일 때만 200으로 재현합니다. 이때 쓰기는 하지 않습니다.
- 오류 매핑: ErrorMapper와 rescue_from에 ServiceError 분기를 추가합니다. 기존 경로의 응답은 바뀌면 안 됩니다.
- BUSY: 서비스 호출 단위로 with_busy_retry와 같은 규칙을 씁니다. 최대 3회, BUSY만 재시도합니다.
- 감사 조회: 읽기 전용 조회 객체에서 허용 목록 16개 필드만 SELECT합니다. 범위는 쌍별이고, 기본 50건·최대 200건, 기간 31일, before_id 커서입니다.
  - 거절 시 컨트롤러가 새 트랜잭션에서 Wms::Audit.write!로 DENIED 1행을 씁니다. 실패하면 경보만 남깁니다.
  - 성공 조회는 기록하지 않습니다.
- 시험: IN03-01~45를 app/wms/test에 씁니다. use_transactional_tests = false로 두고, 업무 행은 엔진 호출로 만듭니다.

## 3. 금지
- 엔진(app/prj001/lib), DDL(app/prj001/db/*.sql), 트리거, 마이그레이션, 승인 YAML·해시, harness.yml, CI, bin/check.rb 단계는 바꾸지 않습니다.
- roles.rb, evidence_service.rb, execution_policy.rb, engine_gateway.rb의 동작, Wms::Audit도 바꾸지 않습니다.
- 인덱스는 추가하지 않습니다. 쌍별 감사 인덱스는 P08 미결입니다.
- 시험 기대값이나 검증 조건을 완화하지 않습니다. EX-007 행 수가 바뀌면 멈추고 보고합니다.
- 증빙 목록 조회, 소비 경로 HTTP화, 화면, 전역 감사 조회는 이번 범위가 아닙니다.
- 계약과 코드가 충돌하면 임의로 정하지 말고 멈춰서 보고합니다.

## 4. 확인
- 실행할 명령
  - `py -3 tools/inbound.py check`
  - `app/wms`에서 `ruby bin/rails test`
  - `app/prj001`에서 `ruby bin/check.rb`
  - 마지막에 `py -3 tools/inbound.py check`
  - 모두 통과해야 합니다.
- 되돌림 확인: 시험표 끝의 "되돌림 확인" 목록대로 핵심 수정을 하나씩 되돌려 관련 시험이 실패하는지 보이고 원복합니다.
- 미검증 항목(PostgreSQL 잠금·두 연결 경합, 실제 인증기관, 운영 알림)은 결과서에 미검증으로 적습니다.

## 5. 문서·Wiki
- docs/50-results/PRJ-001-P09-03-result.md를 씁니다. 변경 파일, 실행 명령, 시험 ID별 기대값과 실제값, 되돌림 결과, 미검증 항목을 넣습니다.
- app/wms/README.md, 작업 일지, 진행표를 갱신합니다.
- Wiki 운영지침대로 재고실사·권한관리·개발현황·로드맵·미결사항·log.md를 갱신하고, 결과서에 Wiki 참조·갱신 여부를 한 줄로 적습니다.

## 6. 보고
- 작업 단위로 커밋하고 `p09-03` 브랜치를 푸시합니다. main에는 병합하지 않습니다.
- gh가 없으면 PR 생성 주소(https://github.com/smg10djr/PRJ-001/pull/new/p09-03)를 알려 주세요.
- 보고에 넣을 내용
  - 커밋 해시
  - 시험 건수(rails·check.rb 단계별)
  - 되돌림 결과
  - 계약과 달라진 점
  - 미검증 항목
  - Wiki 갱신 여부
- 개발한 쪽의 평가만으로 완료라고 하지 않습니다. 독립 검토 뒤 사용자가 병합을 결정합니다.
````
