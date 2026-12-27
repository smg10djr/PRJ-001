---
project: PRJ-001
id: UI-DESIGN-12
status: draft
date: 2026-12-28
---
# 계정별 업무 화면 통일과 시스템관리 메뉴 표시

사용자가 demo-admin의 반입·적치 등을 일반 계정의 디자인으로 맞추고 모든 계정에 시스템관리 메뉴를 표시하도록 요청했다. [공통 디자인](../20-spec/디자인.md)과 [화면 개발 표준](../30-decisions/ADR-DEV-020-UI-Stack.md)을 적용했다.

- Ui::Board와 ui/board의 page, search, segments에서 반입·적치·출고·보류·예외 처리의 공통 틀을 유지한다. 조회 권한이 없으면 건수를 숨기고 조회 기능을 잠근다. 처리 권한이 있는 단계는 번호 입력을 유지한다.
- BaseController와 UserBarComponent가 모든 계정에 시스템관리 메뉴 14개를 표시한다. SearchController는 관리자에게만 이동 링크를 제공한다. 서버 권한 판정과 DB는 변경하지 않았다.

## 확인

app/wms에서 `ruby bin/rails tailwindcss:build` 후 `ruby bin/rails test test/system/board_empty_test.rb test/integration/ui/system_admin_test.rb test/integration/ui/inbound_screen_test.rb`를 실행했다. 36건 627개 검증이 통과했다. Chrome에서 390px·1400px 가로 넘침을 확인하고 밝고 어두운 테마를 캡처했다. 실제 휴대폰은 확인하지 않았다.

시연 서버에서 네 계정의 업무 화면 다섯 개와 시스템관리 14개 표시를 확인했다. 사용자관리 요청은 demo-admin만 200, 나머지 세 계정은 403으로 예상과 같았다. 업무 자료를 변경하지 않았다.

[위키 지침](../wiki/운영지침.md)과 [지도](../wiki/index.md)를 확인하고 권한관리·개발현황·변경 기록에 반영했다. 별도 독립 검토는 진행하지 않았다.
