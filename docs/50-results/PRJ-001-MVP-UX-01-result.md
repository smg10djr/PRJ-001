# MVP-UX-01 결과: 화면 불편 4건 수정

[작업서](../40-tasks/PRJ-001-MVP-UX-01.md) · 2026-12-24 · 기준 `0f1e5e0`

## 바뀐 것

- 예약 완료 안내: `예약 수량 80.000 · 부족 수량 0.000`.
- 반입확정 안내: `반입 번호 · 반입 줄 · 사건`.
- 메뉴: 권한이 없으면 실사 증빙·감사 이벤트를 숨긴다. 현황을 보여 주는 화면과 업무일은 남긴다.
- 명령 양식: 해당 동작 권한이 어느 창고·화주에도 없으면 등록 버튼을 비활성화한다. 서버의 거절 검사는 그대로다.
- 재고 화면: 0 수량 구획을 기본으로 숨긴다. `수량 0 구획도 보기`를 켜면 전부 나온다. API·MCP는 전부 돌려준다.

## 시험 기대값 변경

화면 동작을 바꾼 만큼 기대값을 고쳤다. 조회 전용 사용자의 홈 메뉴 9개 → 7개(감사 담당 9개 확인을 추가), 재고 화면 시험 4건은 `show_empty=1`로 기존 3줄을 그대로 검증하고 기본 숨김 시험을 추가, 반입확정 안내 문구.

## SQL

재고 목록에 조건 하나를 더했다(창고·화주 범위, 기존 조회 한도 유지, `stock_hold` 존재 확인). 대량 데이터의 조회 시간은 측정하지 않았다.

## 검사

- `bin/rails test` 586 runs, 0 failures (SQLite).
- 브라우저(임시 시연 DB)에서 4건을 확인했다.
- `app/prj001`의 `ruby bin/check.rb`는 **FAIL**이다. `a7` 180 runs 중 1 error: `test_the_day_can_be_closed_from_midnight_in_the_server_zone`가 `TZInfo::DataSourceNotFound`. 이 작업은 `app/prj001`을 바꾸지 않았다. `app/prj001/Gemfile`에 Windows용 `tzinfo-data`가 없어 생기며, `app/wms` 번들로 `-rtzinfo/data`를 붙이면 그 파일 14 runs가 모두 통과한다.
- 그 밖의 SQLite 단계는 PASS(`rails` 586 runs, `mvp_system` 1 run). PostgreSQL 단계는 `DATABASE_URL`이 없어 SKIP(미검증).

## 남은 것

- 독립 검토를 하지 않았다.
- `a7`의 Windows 시간대 실패는 고치지 않았다(범위 밖).
