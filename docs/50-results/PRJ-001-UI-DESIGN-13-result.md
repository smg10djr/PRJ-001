---
project: PRJ-001
id: UI-DESIGN-13
status: draft
date: 2026-12-28
---
# 시스템관리 하위 메뉴 이동

[UI-DESIGN-12](PRJ-001-UI-DESIGN-12-result.md)의 비활성 항목 때문에 일반 계정에서 메뉴가 열리지 않았다. 사용자 요청에 따라 14개를 모두 링크로 변경했다. 일반 사용자의 관리 권한을 추가하지 않았다.

- UserBarComponent와 Ui::SearchController는 Ui::BaseController의 계정별 경로를 쓴다. 기존 관리자 화면과 POST는 전역 계정 관리자만 접근한다.
- config/routes.rb의 GET /ui/system/:page/mine은 Ui::SystemController#mine과 mine.html.erb에서 개인 정보를 조회한다. 사용자 번호는 세션으로 결정한다. 공통코드는 활성 항목, 공지는 게시된 항목만 표시한다. 개인 활동 기록은 서버의 최근 1,000건 중 본인 기록만, 계정·권한 변경은 최근 50건만 보여준다.

## 시험

app/wms에서 `ruby bin/rails tailwindcss:build`와 `ruby bin/rails test test/integration/ui/system_admin_test.rb test/system/board_empty_test.rb test/system/system_admin_browser_test.rb`를 실행했다. 15건, 744개 검증이 통과했다. Chrome에서 작업자 계정으로 하위 메뉴 14개를 연속 클릭했다. 사용자관리·최종 권한 화면은 390px와 1400px에서 폭을 확인하고 두 테마를 캡처했다. 실제 휴대폰은 미확인이다.

시연 서버에서 네 계정의 56개 링크가 모두 200으로 응답했다. 관리자 전용 사용자관리 주소는 일반 계정에 403을 반환했다. DB 구조나 역할을 변경하지 않았다. 독립 검토는 별도다.

## CI 후속 (2026-12-28)

첫 PR 검사의 SQLite 작업이 두 건으로 실패했다. read_screens_test의 메뉴 링크 수는 개인 조회 링크 14개가 늘어난 것이어서, 업무 메뉴 수와 개인 조회 링크 14개를 나누어 확인하도록 고쳤다(로컬 23건 통과). UAT-02-3 동시 클릭 시험은 주문 번호 단계에서 두 쪽이 모두 성공으로 판정됐다. 로컬에서 6번 반복해 모두 통과했고 이번 변경은 출고 코드를 고치지 않았다. CI에서 실패한 원인은 확정하지 못했다.

[위키 지침](../wiki/운영지침.md)과 [지도](../wiki/index.md)를 확인하고 [공통 디자인](../20-spec/디자인.md), 권한관리·개발현황·변경 기록에 반영했다.
