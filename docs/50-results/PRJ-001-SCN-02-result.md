---
project: PRJ-001
id: SCN-02-RESULT
status: implemented
date: 2026-12-24
scope: 실행 화면이 없던 시나리오 7개의 화면
---
# SCN-02 시나리오 7개 실행 화면 결과

[결정](../30-decisions/ADR-DEV-030-Check-Disposal.md) · [독립 검토](../70-review/claude/PRJ-001-SCN-02-Review-001.md) · [시연 안내 3-9](../40-tasks/PRJ-001-MVP-Demo-Guide.md) · [앞 과제 SCN-01](PRJ-001-SCN-01-result.md)

**판정: 엔진의 시나리오 27개 모두 실행 화면이 있다. SQLite와 로컬 PostgreSQL 16 검사가 통과했다.** 엔진 소스, 시나리오 정의, DDL, 트리거, 기존 검산은 바꾸지 않았다. 대량 데이터의 조회 시간과 새 명령의 화면 경합은 미검증이다.

## 1. 바뀐 동작

|시나리오|화면|하는 사람(시연)|
|---|---|---|
|`TRANSFER_PLAN_REGISTER` 이동 반입예정 등록|반입|작업자, 관리자|
|`INBOUND_REVISE` 반입예정 수정|반입. 현황 표의 번호를 누른다|작업자, 관리자|
|`PICK_TASK_CANCEL` 피킹지시 취소|예외 처리|작업자, 관리자|
|`STOCK_DEALLOCATE` 할당 해제|예외 처리|작업자, 관리자|
|`STOCK_UNRESERVE` 예약 해제|예외 처리|작업자, 관리자|
|`CHECK_DISPOSE` 정상·파손·오피킹|예외 처리|관리자 한 명|
|`CHECK_DISPOSE` 분실|예외 처리|작업자 등록, 관리자 승인, 작업자 확정|
|`SHORTAGE_ASSIGN` 부족 담당자 지정|예외 처리|관리자|

- 출고 검수에 불합격 수량 칸이 생겼다.
- 예외 처리 화면에 불합격, 할당, 예약, 부족 건 표가 생겼다. 피킹 되돌림의 초기 수량은 불합격분을 뺀다.
- 권한이 없는 창고·화주의 검수 번호와 분실 실사 번호는 없는 번호와 같이 404다.
- HTTP API에는 새 명령을 열지 않았다.

## 2. 변경 파일 (`app/wms`)

- 화면: `ui/exceptions_controller.rb`, `ui/inbound_controller.rb`, `ui/outbound_controller.rb`, 해당 뷰, `command_form_component`(선택 칸), `routes.rb`.
- 조회와 연결: `exception_status_query.rb`, `inbound_status_query.rb`, `engine_gateway.rb`, `execution_policy.rb`, `hidden_target.rb`, `error_mapper.rb`, `roles.rb`, `demo.rb`, `menu_finder.rb`, `scenario_catalog.rb`.
- 시험: `exceptions_release_screen_test.rb`(R-01~09), `pg_rails_run.rb`(SCN-02)와 관련 기존 시험.

## 3. 검증

|시험|기대|실제|
|---|---|---|
|R-01 지시 취소 10, 할당 해제 10, 예약 해제 10|가용 10에서 20, 주문 80 유지|통과|
|R-02 불합격 5를 정상 처분|처분 전 출고·되돌림 거절, 처분 뒤 50 출고, 승인자는 처분한 관리자|통과|
|R-03 파손 2, 오피킹 3|파손 구획 2, 저장 구획 복귀 3, 부족 건 2개. 재예약 5로 해소|통과|
|R-04 불합격 5 중 2를 찾음|분실 3만 감소, 승인 전 확정 거절, 남은 불합격 2|통과|
|R-05 승인자의 확정, 실사 뒤 불합격 변동|`MANAGER_REQUIRED` / `EVIDENCE_QTY`와 "다시 세기 필요"|통과|
|R-06 부족 담당자 지정과 변경|역할 없는 번호 거절, 마지막 담당자 표시|통과|
|R-07 같은 요청 재전송, 같은 키로 다른 내용|변경 0건 / 409|통과. 반입의 두 명령은 반입 화면 시험에서 확인|
|R-08 역할 없는 화주의 검수·실사 번호|없는 번호와 같은 404|통과|
|R-09 저장 구획 둘에서 모은 재고|오피킹 `AMBIGUOUS_ORIGIN`, 정상 처분 뒤 되돌림 성공|통과|
|PostgreSQL 16 SCN-02 1건|새 조회와 명령 7개 실행, 불변식 유지|통과|

롤백은 화면이 트랜잭션을 열지 않으므로 엔진의 기존 시험이 확인한다.

`ruby bin/check.rb`를 단계별로 나눠 실행했고 모두 PASS다.

- 최종 코드 `7ee25ac`: SQLite rails 639건 13,937단언, `mvp_system` 1건 66단언.
- `545002d`: 엔진 21단계(a7 183건 2,468단언, EX-007 28표 78행, 불변식 포함), PostgreSQL 16(로컬) pg_engine 50건, pg_rails 30건 261단언, sv03_pg 8건, sv05_pg 3건, sv06_pg 28건. 그 뒤에는 안내 문구와 시험만 바뀌었다.
- `python3 tools/inbound.py check` PASS.
- 임시 시연 DB와 Chromium에서 7개 시나리오를 모두 눌러 확인했다. 브라우저 오류는 없었다.

**기대값이 바뀐 기존 시험**: 역할 수(18에서 19), 시연 사용자의 부여 수(27에서 29), 출고 검수의 불합격 입력, 화면 없는 시나리오 수(7에서 0). 검산이나 허용 오차는 완화하지 않았다.

**SQL 원칙**: 새 표 조회는 창고·화주로 한정하고 최대 20건이며 화면 한 번에 표마다 1회다(SQL-01, 02, 08). 원장 재합산은 추가하지 않았다(SQL-04). 부족 건 표는 엔진과 같은 `v_shortage_status` 뷰를 읽는데, 이 뷰가 부족 이력 전체를 묶으므로 이력이 늘면 읽는 양도 는다. 실행계획과 읽기량은 대량 자료가 없어 측정하지 않았다(SQL-10, 12, P08).

## 4. 남은 일

- 이미 만든 시연 DB의 사용자에게는 새 역할이 없다. 시연 DB를 다시 만들어야 한다.
- 화면 표는 창고 1, 화주 1만 보여 준다.
- 정할 것 두 가지: 분실 실사를 무효로 하는 기준, 예약을 다시 풀 때 부족 건을 다시 열지. [미결사항](../wiki/프로젝트관리/미결사항.md)

위키 참조: 운영지침·지식 지도·반입·반출·재고실사·권한관리·시나리오엔진·미결사항·개발현황 / 갱신: 같은 주제와 확정문서·log, 결정 색인, 시연 안내, 작업 일지.
