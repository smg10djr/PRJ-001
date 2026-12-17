---
project: PRJ-001
id: P09-03-DESIGN-PROMPT
status: ready
date: 2026-12-18
---
# P09-03 설계 초안 · Claude Code 전달 문구

프로젝트 채팅에서 로컬 Claude Code에 붙여 넣도록 제공한 원문이다. 고치지 않고 보존한다. 목록은 [지시문 모음](PRJ-001-Prompt-Index.md)에 있다.

- 제공: 2026-12-18 00:40 KST
- 근거: [다음 작업 계획](PRJ-001-Next-Plan.md) 6행, [P09 작업 문서](PRJ-001-P09.md), PR 17 검토의 문서 low L6~L8
- 함께 안내한 점: 이번에는 설계 초안만 쓰고 구현하지 않는다. "부족 보류 구획 적치 차단"과 "MISSING 처분 근거 확인"이 미결이라던 이전 안내를 정정했다(ADR-DEV-009로 승인, P06-A·B로 구현됨).
- 결과: b775df3(p09-03-design), PR 18 → 검토 반영 PR 19 → main ce9bf42, 결정 [ADR-DEV-017](../30-decisions/ADR-DEV-017-P09-03-Evidence-API.md)

```text
P09-03 실사 증빙 HTTP API와 감사 조회의 설계 초안을 작성합니다. 이번에는 문서만 씁니다. 구현은 하지 않습니다. 최신 main은 827c033(PR 17) 이후입니다.

1. 준비
- 현재 브랜치에 커밋 안 된 변경이 있으면 먼저 알려 주고 멈추세요. 없으면 main으로 전환해 git pull 한 뒤 새 브랜치 p09-03-design을 만드세요. 기존 브랜치(auth-04, auth-04-fix, p09-02)는 건드리지 마세요.
- 다음 문서를 먼저 직접 읽으세요.
  - 공통 지침: AGENTS.md, CLAUDE.md(E1~E6), docs/00-Development-Guide.md, docs/wiki/운영지침.md, docs/wiki/index.md
  - Wiki: docs/wiki/프로젝트관리/개발현황.md·로드맵.md·미결사항.md, docs/wiki/업무/재고실사.md·권한관리.md, docs/wiki/아키텍처/인증권한.md
  - 계획: docs/40-tasks/PRJ-001-Next-Plan.md(6행), docs/40-tasks/PRJ-001-P09.md
  - 형식 참고: docs/40-tasks/PRJ-001-P09-02.md·P09-02-tests.md, docs/20-spec/PRJ-001-P09-02-API.md
  - 결정: ADR-DEV-009, 010, 011, 014, 015, 016
  - 결과서: docs/50-results/PRJ-001-P06-B-02-result.md, PRJ-001-AUTH-04-F-result.md, PRJ-001-P09-02-result.md
- 실제 코드를 읽어 현재 동작을 확인하세요.
  - app/wms/lib/wms/evidence_service.rb, execution_policy.rb, engine_gateway.rb, error_mapper.rb, roles.rb, ops.rb
  - app/wms/app/controllers/api
  - app/prj001/lib/count_evidence.rb, restrictions.rb

2. 작성할 문서 (모두 status: draft)
- docs/20-spec/PRJ-001-P09-03-API.md: 증빙 등록·승인·취소 POST 경로와 감사 조회 GET 경로 계약. 각 경로마다 다음을 적습니다.
  - 요청·응답 예시, 허용 필드, 필요 역할
  - 오류 코드와 HTTP 상태
  - 같은 키 재전송 규칙
- docs/40-tasks/PRJ-001-P09-03.md: 작업서. 구현 순서, 변경 허용 파일, 제외 범위, 완료 기준.
- docs/40-tasks/PRJ-001-P09-03-tests.md: 시험표 IN03-xx. 정상, 권한 거절, 재전송, 롤백, 정보 노출 시험을 기대값과 함께 적습니다.

3. 설계에 반드시 반영할 기존 규칙
- EvidenceService(register/approve/cancel)를 그대로 호출합니다. 서비스와 엔진 규칙은 바꾸지 않는 설계로 씁니다.
  - 외부 트랜잭션 거부(OUTER_TRANSACTION)
  - 거절 감사 1행(D19)
  - 자기 승인 금지
  - 정수 id 검사
  - 전역 유일 원천(ADR-DEV-016, EVIDENCE_SOURCE_CONFLICT)
- 권한은 user 모드 기준으로 적습니다. 역할 표(roles.rb)를 바꾸지 않는 설계여야 합니다.
  - COUNTER: 등록, SUPERVISOR: 승인, CANCELLER: 취소, AUDITOR: 감사 조회
  - legacy 모드에서 이 경로를 열지 막을지는 질문으로 남기세요.
- E1~E6을 지킵니다. 서버 전용 값(행위자, 승인자, 업무일, counted_by)은 요청에서 받지 않습니다. 감사 조회 응답에는 토큰, 신원 원문(issuer/subject), 예외 메시지를 넣지 않습니다.
- P09-02 독립 검토에서 나온 노출 문제를 설계 단계에서 다룹니다. 다른 범위 ID의 존재가 403 대 404 차이로 드러나는 문제(L1 유형)와, 전역 유일키로 "사용 중"이 드러나는 문제(L2 유형)가 새 경로에서 어떻게 되는지 적으세요.
- 결정이 필요한 것은 "사용자 질문" 절에 선택지와 추천안으로 적으세요. 예: 감사 조회 범위(쌍별 또는 전역, 기간·건수 제한), 등록 시 issuer를 호출자가 정할지, legacy 모드 개방 여부.

4. 제외 범위
- 코드, 시험, 엔진, DDL, 트리거, 승인 YAML과 해시, CI, harness.yml, roles.rb는 바꾸지 마세요.
- 화면, 실제 인증기관(AUTH-05), PostgreSQL은 범위 밖입니다.
- 기존 승인 문서의 상태는 바꾸지 마세요. 문서와 코드가 충돌하는 곳은 고치지 말고 보고하세요.

5. 문서 정리 (이전 검토의 L6~L8과 Wiki 정정)
- L6: docs/70-review/claude/PRJ-001-P09-02-Followup-Review-001.md는 수정한 쪽이 쓴 자체 검토입니다. 파일을 지우거나 옮기지 말고, 제목과 첫 줄에 "자체 검토(독립 검토 아님)"를 분명히 적으세요.
- L7: Wiki 개발현황의 P09-02 행을 "main 827c033(PR 17) 병합, Claude 독립 검토 2회 완료(medium M1은 616fcb9에서 해결)"로 고치세요. 로드맵 2번과 미결사항의 "병합 전" 문구도 맞추세요.
- L8: app/wms/lib/wms/engine_gateway.rb의 plan_required! 주석 중 "최초 요청의 존재와 내용이 드러난다"를 "거절 감사가 빠지고 재현 정책보다 앞서 응답한다"로 고치세요. 주석만 바꾸고 코드는 바꾸지 마세요.
- 정정: Wiki 미결사항 "운영 결정"의 "부족 보류 구획 적치 차단, MISSING 처분의 서버 측 실사 근거 확인은 아직 결정하지 않았다"는 틀린 문장입니다. 두 정책은 ADR-DEV-009로 승인됐고 P06-A·P06-B로 main에 구현돼 있습니다. 해당 ADR과 결과서를 확인한 뒤, 남은 미결인 전역 관리자 복구 절차만 남도록 고치세요.

6. 확인
- 주석만 바꾸므로 app/prj001에서 PRJ001_HOOK_TESTS=0 ruby bin/check.rb 10단계 통과를 한 번 확인하세요.
- 새 문서와 고친 문서의 상대 링크가 실제 파일을 가리키는지 확인하세요.

7. Wiki와 마무리
- 운영지침에 따라 영향받은 Wiki 페이지(재고실사, 권한관리, 로드맵, 미결사항, 개발현황)를 갱신하고 log.md 끝에 한 번 기록하세요. 새 Wiki 페이지는 만들지 않습니다.
- 작업 일지를 갱신하고, 결과 보고에 Wiki 참조·갱신 여부를 한 줄 남기세요.
- p09-03-design 브랜치를 푸시하고 main 대상으로 PR을 올리세요. main 병합은 하지 마세요. 독립 검토 뒤 제가 결정합니다.
- 한국어로 보고하세요: PR 링크, 작성·변경 파일, 사용자 질문 목록과 추천안, check 결과, Wiki 참조·갱신 여부.
```
