---
project: PRJ-001
id: MVP-UX-01
date: 2026-12-24
status: implemented
---
# MVP-UX-01 · 브라우저 확인에서 나온 화면 불편 4건

[결과](../50-results/PRJ-001-MVP-UX-01-result.md) · [실행 안내](PRJ-001-MVP-Demo-Guide.md)

2026-12-23 브라우저 확인에서 나온 4건을 사용자가 "차례대로 수정"하라고 지시했다.

| 번호 | 요구 | 시험 |
|---|---|---|
| UX-1 | 예약 완료 안내의 영문 항목명(`reserved_qty`, `short_qty`)을 한글과 소수 3자리로 표시 | 브라우저 확인 |
| UX-2 | 반입확정 안내를 다른 단계처럼 구분점으로 표시하고 항상 1인 순번은 뺌 | `inbound_screen_test`, `known_limits_screen_test` L-05 |
| UX-3 | 권한이 없으면 실사 증빙·감사 이벤트 메뉴를 숨기고, 명령 양식의 등록 버튼을 비활성화 | `read_screens_test`(홈), `inbound_screen_test` S1-06 |
| UX-4 | 재고 화면은 보유·할당·열린 보류가 모두 0인 구획을 기본으로 숨기고 선택하면 표시 | `read_screens_test` U01 |

범위 밖: API·MCP 응답, `app/prj001`, DDL, 권한 판정 규칙. 직접 주소로 연 화면의 403과 감사 기록은 그대로다.
