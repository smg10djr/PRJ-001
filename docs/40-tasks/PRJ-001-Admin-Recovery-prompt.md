---
project: PRJ-001
id: ADMIN-RECOVERY-PROMPT
status: ready
date: 2026-12-18
---
# 전역 관리자 복구 절차 설계 초안 · Claude Code 전달 문구

프로젝트 채팅에서 로컬 Claude Code에 붙여 넣도록 제공한 원문이다. 고치지 않고 보존한다. 목록은 [지시문 모음](PRJ-001-Prompt-Index.md)에 있다.

- 제공: 2026-12-18 08:35 KST. P09-03 설계 수정이 다른 곳에서 진행되는 동안 PC에서 병렬로 할 문서 작업으로 제안했다(별도 worktree `../PRJ-001-ops`, 브랜치 `ops-admin-recovery`).
- 근거: [미결사항](../wiki/프로젝트관리/미결사항.md)의 운영 결정(전역 관리자 복구 절차), [ADR-DEV-014](../30-decisions/ADR-DEV-014-AUTH-04.md)·[015](../30-decisions/ADR-DEV-015-AUTH-04.md)·[016](../30-decisions/ADR-DEV-016-Evidence-Source-Scope.md)
- 결과: 2026-12-18 기준 결과 PR을 확인하지 못했다.

```text
전역 관리자 계정이 DISABLED 됐을 때의 복구 절차 설계 초안을 작성합니다. 문서만 씁니다. 코드, DDL, 트리거, 승인 YAML, CI는 바꾸지 않습니다.

1. 준비
- p09-03-design 브랜치는 다른 곳에서 수정 중이니 절대 건드리지 마세요. 커밋 안 된 변경이 있으면 알려 주고 멈추세요.
- git fetch origin 후 별도 작업 폴더를 만드세요: git worktree add ../PRJ-001-ops -b ops-admin-recovery origin/main
- 그 폴더에서 AGENTS.md, CLAUDE.md, docs/wiki/운영지침.md, docs/wiki/index.md, docs/wiki/프로젝트관리/미결사항.md, docs/wiki/업무/권한관리.md, ADR-DEV-014·015·016, docs/40-tasks/PRJ-001-AUTH-04.md를 먼저 읽으세요.

2. 조사 (코드는 읽기만)
- bin/wms_bootstrap, uq_bootstrap, user_admin.rb, global_authority.rb, 사용자 중지 시 권한 전체 회수(D12) 동작을 확인하세요.
- 유일한 전역 관리자가 DISABLED 되면 지금 무엇이 막히는지, 다시 bootstrap 할 수 있는지를 사실로 정리하세요.

3. 작성
- docs/50-results/PRJ-001-Admin-Recovery-design.md (draft): 현황 사실, 위험, 복구 방안 2~3개(예: 운영자 콘솔 명령, 두 번째 관리자 상시 유지, bootstrap 재실행 조건), 각 방안의 감사 기록 방식, 추천안, 사용자 질문 목록.
- 결정이 필요한 것은 질문과 추천안으로만 남기고, ADR은 쓰지 마세요.

4. Wiki 운영지침에 따라 미결사항·권한관리 페이지에 초안 링크를 넣고 log.md를 갱신하세요.
5. app/prj001에서 PRJ001_HOOK_TESTS=0 ruby bin/check.rb 통과를 확인하세요.
6. 푸시하고 PR을 올린 뒤(gh가 없으면 PR 생성 주소만 알려 주세요) 변경 파일, 질문 목록, Wiki 참조·갱신 여부를 보고하세요. 병합은 하지 마세요.
```
