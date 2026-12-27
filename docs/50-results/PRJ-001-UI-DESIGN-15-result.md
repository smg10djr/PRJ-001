---
project: PRJ-001
id: UI-DESIGN-15
status: draft
date: 2026-12-28
---
# 권한 화면의 창고·화주 이름 표시

사용자가 창고·화주 권한관리 화면에 창고와 화주가 모두 1로 나온다고 알리고, 테스트에 맞는 데이터로 바꾸도록 요청했다. 1은 재고·주문·권한 표가 함께 참조하는 내부 번호이므로 바꾸지 않았다.

- 시연 DB: 백업 `development-before-scope-names-20261228.sqlite3`을 만든 뒤 창고 코드를 W1에서 이천 1센터로, 화주 이름을 A사(화주)에서 샘플전자로 바꿨다. 두 값은 시험용으로 지은 이름이다. 다른 행과 DB 구조는 그대로다.
- 화면: 개인 조회의 그룹 배정·업무 권한·변경 이력, 관리자의 창고·화주별 역할과 사용자별 최종 권한 목록이 이름을 보여 준다. 이름이 없으면 화주 코드, 그것도 없으면 번호를 보여 준다.
- 남은 범위: 관리자 화면의 "창고번호 : 화주번호" 선택 상자와 다른 업무 화면의 번호 칸은 바꾸지 않았다.

## SQL

기존 조회 세 개에 창고·거래처를 기본키로 LEFT JOIN했다. 화면당 조회 횟수는 같고 반복 집계는 없다. 응답 시간은 측정하지 않았다.

## 시험

app/wms에서 실행했다.

- `ruby bin/rails test test/integration/ui/system_admin_test.rb test/integration/ui/read_screens_test.rb` · 36건, 1,341개 검증 통과. 이름, 화주 코드, 번호 순의 표시를 확인하는 UI-15 시험을 추가했다.
- `ruby bin/rails test test/system/system_admin_browser_test.rb test/system/board_empty_test.rb` · 3건, 194개 검증 통과.
- `ruby bin/rails test test/system/system_console_test.rb` · 2건, 70개 검증 통과.
- 시연 DB 사본으로 띄운 서버에 demo-manager로 접속해 그룹 배정·권한·이력의 이름과 390px·1400px의 폭을 확인했다.

로컬 `ruby bin/check.rb` 23단계가 통과했다(PostgreSQL 단계는 생략). [PR 142](https://github.com/smg10djr/PRJ-001/pull/142)의 CI에서 SQLite·PostgreSQL 16 작업이 통과했다. 두 결과는 UI-DESIGN-14를 합치기 전 커밋 7b92d1d 기준이다. 재고 처리는 바꾸지 않아 중복 요청·롤백·동시성 시험은 해당 없다. 독립 검토 전이다.

[위키 지침](../wiki/운영지침.md)과 [지도](../wiki/index.md)를 확인하고 권한관리·개발현황·변경 기록에 반영했다.
