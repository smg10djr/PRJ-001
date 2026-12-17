---
status: review
date: 2026-12-17
---
# AUTH-04 F · 승인 반영 및 인계 점검

main 5b001f2와 auth-04 9054833을 대조했다. [검토서](PRJ-001-AUTH-04-policy-review.md)의 질문 1~4는 각각 D16~19에, 질문 5는 D20과 D21에 대응한다. [ADR-DEV-015](../30-decisions/ADR-DEV-015-AUTH-04.md)에 승인 기록을 추가했다.

- [F 작업서](../40-tasks/PRJ-001-AUTH-04-F.md), [인수 기준](../40-tasks/PRJ-001-AUTH-04-F-tests.md), [Claude Code 인계](../40-tasks/PRJ-001-AUTH-04-F-prompt.md)를 작성하고 시작 페이지와 작업 일지를 갱신했다.
- GitHub 원본과 문서 정적 대조로 D16~D21 누락 여부, F01~F19 번호 중복 및 상대 경로를 확인했다. 기존 ADR-DEV-014와 A~E 작업서는 이력으로 유지한다. 우선 적용할 변경점은 ADR-DEV-015에 명시했다.
- 이번 단계는 승인 및 인계 문서 작성이다. DML 0건. 실제 구현과 ruby bin/check.rb, Python 검사, ERD 및 두 연결 시험은 F 구현 후 실행한다. 전역 관리자 설정의 실제 값과 운영 복구 절차는 이번에 지정하지 않았다.
