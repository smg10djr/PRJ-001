---
project: PRJ-001
id: AUTH-04-FIX-PROMPT
status: ready
date: 2026-12-17
---
# AUTH-04 후속 L1~L3 수정 · Claude Code 전달 문구

프로젝트 채팅에서 로컬 Claude Code에 붙여 넣도록 제공한 원문이다. 고치지 않고 보존한다. 목록은 [지시문 모음](PRJ-001-Prompt-Index.md)에 있다.

- 제공: 2026-12-17 23:31 KST, 같은 문구를 23:41 KST에 다시 제공
- 근거: PR 14(AUTH-04 F) 독립 검토 low L1~L3, [ADR-DEV-016](../30-decisions/ADR-DEV-016-Evidence-Source-Scope.md)
- 결과: 붙여 넣기 전에 같은 수정이 PR 16(9ff2629, main 50eeaf7)으로 이미 병합돼 있어 Claude Code는 추가 작업 없이 종료했다. PR 16 사후 검토 통과. [AUTH-04-F 결과서 15절](../50-results/PRJ-001-AUTH-04-F-result.md)

```text
PR 14(AUTH-04 F)와 PR 15(ADR-DEV-016)가 main에 병합됐습니다.
1. auth-04 브랜치의 커밋 안 된 변경이 있으면 먼저 알려 주고, 없으면 main으로 전환해 git pull로 최신(64c70c5 이후)을 받은 뒤 새 브랜치 auth-04-fix를 만드세요.
2. 작업 전에 AGENTS.md, CLAUDE.md, docs/wiki/운영지침.md, docs/wiki/index.md, docs/wiki의 미결사항 페이지를 읽으세요.
3. 독립 검토에서 나온 low 3건만 고칩니다.
   - L1 app/wms의 user_admin.rb(67, 96, 117행 부근): user_id가 Integer가 아니면 SELF_ADMIN 검사 전에 ID 오류로 거절합니다. 증빙 서비스의 id 검사 방식과 맞추고, 문자열 id("5") 시험을 추가합니다.
   - L2 concurrency_test.rb 146행: 항상 참인 refute_equal 단언을 지우거나 의미 있는 단언으로 바꿉니다.
   - L3 engine_gateway.rb 40행 부근: 엔진의 ActiveRecord::RecordNotFound를 system_fault가 아니라 business_rejection으로 분류하고 시험을 추가합니다.
4. DDL, 트리거, 승인 YAML, CI, 기존 시험의 기대값은 바꾸지 마세요. 범위 밖 문제를 발견하면 고치지 말고 보고해 주세요.
5. app/prj001에서 PRJ001_HOOK_TESTS=0으로 ruby bin/check.rb 10단계 통과를 확인하세요.
6. Wiki 운영지침에 따라 미결사항 페이지에서 L1~L3를 해결로 옮기고 log.md와 작업 일지를 갱신하세요.
7. 브랜치를 푸시하고 PR을 올린 뒤, PR 링크, 변경 파일, 시험 결과, Wiki 참조·갱신 여부를 한국어로 보고해 주세요. main 병합은 제가 확인한 뒤에 합니다.
```
