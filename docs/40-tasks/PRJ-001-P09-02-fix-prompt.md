---
project: PRJ-001
id: P09-02-FIX-PROMPT
status: ready
date: 2026-12-18
---
# P09-02 PR 17 후속 수정 · Claude Code 전달 문구

프로젝트 채팅에서 로컬 Claude Code에 붙여 넣도록 제공한 원문이다. 고치지 않고 보존한다. 목록은 [지시문 모음](PRJ-001-Prompt-Index.md)에 있다.

- 제공: 2026-12-18 00:24 KST
- 근거: PR 17 독립 검토(medium M1, low L1~L5). 바로 고칠 것은 M1·L4·L5이고, L1~L3는 정책·DDL 문제라 미결사항에 기록만 하게 했다.
- 결과: ce8f470, 재검토 병합 가능 판정 후 main 827c033 병합 · [결과서 12절](../50-results/PRJ-001-P09-02-result.md)

```text
PR 17(p09-02) 독립 검토 결과를 반영합니다. 같은 브랜치 p09-02에서 작업하고 PR 17에 커밋을 추가하세요.

1. 준비
- 커밋 안 된 변경이 있으면 먼저 알려 주고 멈추세요. 없으면 p09-02를 최신으로 받으세요(git pull).
- 작업 전에 AGENTS.md, CLAUDE.md, docs/wiki/운영지침.md, docs/wiki/index.md를 읽으세요.

2. 반드시 고칠 것: medium M1 (app/wms/lib/wms/engine_gateway.rb:33, :66-76)
- 문제: plan_required! 선검사가 엔진의 같은 request_key 재현 정책(BeDocRequest 조회)보다 먼저 실행됩니다. 그래서 alice가 도착 A1을 성공시킨 뒤 같은 키로 예정 연결을 null로 바꿔 보내면, bob은 403 DENIED(NOT_OWNER) 대신 422 PLAN_REQUIRED를 받고 DENIED 행이 남지 않습니다. alice는 409 REQUEST_CONFLICT 대신 422를 받습니다.
- 수정: BeDocRequest에 (WMS, request_key)가 이미 있으면 PLAN_REQUIRED 선검사를 건너뛰고 엔진의 재현 정책에 맡기세요. 키가 없을 때의 기존 동작(권한 선확인 후 PLAN_REQUIRED)은 바꾸지 마세요.
- 시험 2건을 추가하세요.
  (a) 타인 bob이 같은 키, 예정 연결 null로 보냄 → 403 NOT_OWNER, DENIED 1행
  (b) 최초 실행자 alice가 같은 키, 예정 연결 null로 보냄 → 409 REQUEST_CONFLICT
- 수정을 되돌리면 두 시험이 실패하는지 확인하고 결과서에 적으세요.

3. 함께 고칠 것
- L4: 제안 3건(PLAN_REQUIRED, DOCUMENT_CONFLICT, SCOPE)은 사용자가 동의했습니다. Wiki 개발현황·미결사항·로드맵·log.md의 "사용자 확인 대기"를 "사용자 확인 후 구현"으로 맞추세요.
- L5: inbound_documents_test.rb:243, inbound_documents_auth_test.rb:120의 항상 참인 assert_not_equal을 지우거나 실제로 실패할 수 있는 단언으로 바꾸세요.

4. 고치지 말고 기록만 할 것 (Wiki 미결사항에 정책 질문으로 추가)
- L1: 다른 화주 예정 상세 ID를 넣으면 403 SCOPE, 없는 ID는 404라 존재 여부가 드러남. 현행 유지 또는 user 모드에서 404로 합치기 중 결정 필요.
- L2: 도착 문서번호 유일키 unique(warehouse_id,doc_no)에 화주가 없어 다른 화주의 번호 사용 여부가 409로 드러남. DDL 변경이라 별도 승인 필요.
- L3: ErrorMapper의 "SCOPE" => 403이 전역 매핑이라, 엔진 restrictions.rb:82, :93의 내부 정합성 SCOPE가 나중에 API로 열리면 403으로 보임. 해당 명령을 열 때 재검토.

5. 제외 범위
- 엔진(app/prj001), DDL, 트리거, 승인 YAML과 해시, CI, harness.yml, roles.rb, 기존 시험 기대값은 바꾸지 마세요.

6. 확인
- app/wms에서 ruby bin/rails test, app/prj001에서 PRJ001_HOOK_TESTS=0 ruby bin/check.rb 10단계 통과를 확인하세요.

7. 문서와 보고
- 결과서(PRJ-001-P09-02-result.md)에 후속 수정 절을 추가하세요: 검토 지적별 처리(수정/기록), 변경 파일, 시험 결과, 변이 확인.
- 작업 일지와 Wiki log.md를 갱신하세요.
- 푸시한 뒤 한국어로 보고하세요: 커밋 SHA, 변경 파일, 시험 결과(건수·단언 수), Wiki 참조·갱신 여부. main 병합은 하지 마세요.
```
