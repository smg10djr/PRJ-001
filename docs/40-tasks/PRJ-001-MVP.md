---
project: PRJ-001
id: MVP
status: ready
date: 2026-12-22
decision: ADR-DEV-024
---
# MVP 작업서 · 브라우저로 EX-007 흐름 처리

[ADR-DEV-024](../30-decisions/ADR-DEV-024-MVP-Scope.md) · [최종 진척현황](../50-results/PRJ-001-Status-2026-12-22.md) · [화면 표준 ADR-DEV-020](../30-decisions/ADR-DEV-020-UI-Stack.md) · [엔진 연결 규칙](../../app/wms/CLAUDE.md)

**목표:** 창고 1·화주 1에서 EX-007 흐름을 브라우저만으로 끝까지 처리하고 재고 화면에서 결과를 확인한다.

**공통 규칙:** E1~E6, 엔진·DDL 불변, 기존 검산 유지. 조각마다 `app/prj001`에서 `ruby bin/check.rb` 통과. 새 시험은 기존 `rails` 단계에 넣는다. 독립 검토는 S5 뒤 한 번(M4).

## 작업 조각

|조각|내용|완료 확인|시험 ID|
|---|---|---|---|
|S0 시연 환경|`WMS_BUSINESS_DAY`(M1), 시연 시드 `wms:demo:setup`(M3 묶음), 실행 안내서|안내서대로 서버 실행 → 로그인 → 재고 조회|MVP-S0-01~08|
|S1 반입 화면|예정·도착·검수·확정·반송 폼. 기존 반입 서비스 재사용, 요청키 발급·재전송, 사유 표시|화면으로 처리해 보유 90, 반송 10|MVP-S1-*|
|S2 적치|작업지시와 분할 적치 (새 동작 코드·역할)|60 + 30|MVP-S2-*|
|S3 출고|출고지시·예약·할당·피킹·검수·확정|최종 보유 10|MVP-S3-*|
|S4 보류|보류·해제|가용량 변화|MVP-S4-*|
|S5 인수 시험|EX-007을 브라우저 자동 시험(Rails system test)으로 재생, `bin/check.rb` 등록|28표 78행 일치|MVP-S5-*|

S1 이후 조각의 세부 시험은 해당 조각을 시작할 때 이 문서에 추가한다.

## S0 시험

> 2026-12-23: S0-01~04는 [ADR-DEV-026](../30-decisions/ADR-DEV-026-Business-Day.md)로 `WMS_BUSINESS_DAY`가 없어져 삭제했다. [DAY-01 시험](../50-results/PRJ-001-DAY-01-result.md)이 대신한다.

|ID|시험|기대|
|---|---|---|
|MVP-S0-01|시연 모드 + `WMS_BUSINESS_DAY=2026-12-15`|업무일 공급자가 `2026-12-15`를 돌려줌|
|MVP-S0-02|값 없음|기존 공급자(오늘 날짜) 유지|
|MVP-S0-03|시연 모드가 아닌데 값이 있음|부팅 거부|
|MVP-S0-04|형식 오류(`2026-13-01`, `20261215`, 앞뒤 공백 포함 잘못된 값)|부팅 거부|
|MVP-S0-05|빈 DB에서 `wms:demo:setup`|엔진 표 생성, 관리자·작업자·관리자·조회 사용자, 묶음별 권한, 감사 행|
|MVP-S0-06|시드 뒤 묶음 권한|작업자: 반입 동작·재고 조회 허용, 감사 조회 거절 / 관리자: 감사 조회 허용 / 조회: 재고 조회만|
|MVP-S0-07|비어 있지 않은 DB, 운영·시험 환경|시드 거부, 변경 없음|
|MVP-S0-08|시드 사용자로 개발 로그인 → `/ui/stock`|200, 조회 화면|

## S1 시험

|ID|시험|기대|
|---|---|---|
|MVP-S1-01|화면|폼 5개, 서로 다른 요청키, 확정 적용일 = 업무일|
|MVP-S1-02|EX-007 STEP 01~05|확정 뒤 보유 90, 반송 10, 번호 자동 채움, 불변식 뷰 0행|
|MVP-S1-03|같은 키·같은 내용 재전송|업무 표 무변경, REPLAY_ALLOWED 감사|
|MVP-S1-04|같은 키·다른 내용|409 REQUEST_CONFLICT, 키 유지, 무변경|
|MVP-S1-05|합격량 초과 확정|422 PASS_LIMIT, 입력값·키 유지, 무변경|
|MVP-S1-06|조회 사용자 등록|403 DENIED, 감사 1행(UI)|
|MVP-S1-07|서버 소유 키를 폼에 넣음|엔진에 전달 안 됨|
|MVP-S1-08|잘못된 번호|코드·문구, 서버 오류 아님|
|MVP-S1-09|로그인 없음|로그인으로 이동|
|MVP-S1-10|칸 옆 있는 번호 안내|마스터 번호·이름 표시|
|MVP-S1-11|반입 현황 표|예정·도착·확정·반송·미입고 수량|
|MVP-S1-12|현황 표 권한|STOCK_READ 없으면 표·조회·감사 없음|
|MVP-S1-C01~C02|명령 폼 컴포넌트|준비·오류 상태 렌더링|

## S2 시험

작업서 [MVP-S2](PRJ-001-MVP-S2.md)의 S2-01~09를 따른다. 시험 파일은 `app/wms/test/integration/ui/putaway_screen_test.rb`다. 수량 = 입고 대기 구획 / 저장 구획 / 가용 / 적치 완료.

|ID|조작|기대|
|---|---|---|
|S2-01|적치지시 90|재고 무변경, 작업 1건, 원장 행 증가 없음|
|S2-02|적치 실행 60|30 / 60 / 60 / 60|
|S2-03|적치 실행 30|0 / 90 / 90 / 90, 작업 완료|
|S2-04|90 초과 지시, 지시량 초과 실행|`RECEIPT_LIMIT`·`TASK_LIMIT`, 무변경, 입력·키 유지|
|S2-05|조회 사용자 실행|403 `DENIED`, 감사 채널 `UI`|
|S2-06|로그인 없음|로그인으로 이동|
|S2-07|같은 키 재전송 / 다른 내용|`REPLAY_ALLOWED` / 409 `REQUEST_CONFLICT`|
|S2-08|서버 소유 키를 폼에 넣음|엔진에 전달 안 됨|
|S2-09|시연 시드 묶음 권한|작업자·관리자에 `PUTAWAY`, 조회에 없음|

## S3 시험

작업서 [MVP-S3](PRJ-001-MVP-S3.md)의 S3-01~11을 따른다. 시험 파일은 `app/wms/test/integration/ui/outbound_screen_test.rb`다. EX-007 STEP 01~08을 화면으로 처리한 뒤(저장 구획 90) 지시 80을 처리한다. 수량 = 보유 / 할당 / 가용 / 저장 구획 보유 / 출고 대기 보유 / 출고 완료.

|ID|조작|기대|
|---|---|---|
|S3-01|출고 지시 80 → 예약 80 → 할당 80|90 / 80 / 10 / 90 / 0 / 0|
|S3-02|피킹지시 80 → 피킹 50|90 / 80 / 10 / 40 / 50 / 0|
|S3-03|검수 50 → 출고 확정 30|60 / 50 / 10 / 40 / 20 / 30|
|S3-04|피킹 30 → 검수 30 → 확정 50|10 / 0 / 10 / 10 / 0 / 80, 작업·지시 완료|
|S3-05|지시량 초과 예약, 검수 없는 확정, 지시량 초과 피킹|`ORDER_LIMIT`·`PASS_SHORTAGE`·`TASK_LIMIT`, 무변경, 입력·키 유지|
|S3-06|같은 지시번호·피킹지시 번호를 새 키로|409 `DOCUMENT_CONFLICT`, 무변경|
|S3-07|조회 사용자가 쓰기 명령 7종|403 `DENIED`, 감사 7건(채널 `UI`), 무변경|
|S3-08|로그인 없음|로그인으로 이동|
|S3-09|같은 키 재전송 / 다른 내용|`REPLAY_ALLOWED` / 409 `REQUEST_CONFLICT`|
|S3-10|서버 소유 키·불합격 수량을 폼에 넣음|엔진에 전달 안 됨, 불합격 0|
|S3-11|시연 시드 묶음 권한·메뉴|작업자·관리자에 `OUTBOUND`·`PICKER`·`SHIPPER`, 조회에 없음|

## S4 시험

작업서 [MVP-S4](PRJ-001-MVP-S4.md)의 S4-01~08을 따른다. 시험 파일은 `app/wms/test/integration/ui/holds_screen_test.rb`다. EX-007 STEP 01~15를 화면으로 처리한 뒤(저장 구획 보유 40, 할당 30, 가용 10) 실행한다. 수량 = 저장 구획 보유 / 할당 / 보류 / 가용 / 원장 행.

|ID|조작|기대|
|---|---|---|
|S4-01|저장 구획 보류 5|40 / 30 / 5 / 5 / 무증가|
|S4-02|보류 해제|40 / 30 / 0 / 10 / 무증가|
|S4-03|가용 초과·`PICK_SHORTAGE`·형식 틀린 사유·없는 구획·없는 보류 번호, 이중 해제|`FREE_QTY`·`RESERVED_REASON`·`HOLD_REASON`·404 `NOT_FOUND`·`ALREADY_RELEASED`, 무변경, 입력·키 유지|
|S4-04|조회 사용자가 두 명령 실행|403 `DENIED`, 감사 2건(채널 `UI`), 무변경|
|S4-05|로그인 없음|로그인으로 이동|
|S4-06|같은 키 재전송 / 다른 내용|`REPLAY_ALLOWED` / 409 `REQUEST_CONFLICT`|
|S4-07|서버 소유 키를 폼에 넣음|엔진에 전달 안 됨|
|S4-08|시연 시드 묶음 권한·메뉴|작업자·관리자에 `HOLDER`, 조회에 없음|

## S5 시험

작업서 [MVP-S5](PRJ-001-MVP-S5.md)의 S5-01·S5-02를 따른다. 시험 파일은 `app/wms/test/system/ex007_browser_test.rb`(headless Chrome, Capybara + Selenium)다. 실행: `ruby app/prj001/bin/check.rb --only mvp_system` 또는 `app/wms`에서 `ruby bin/rails test test/system`(`bin/rails test`만으로는 돌지 않는다). 첫 실행에 Selenium Manager가 브라우저 드라이버를 내려받으며 캐시 위치는 환경변수 `SE_CACHE_PATH`를 따른다.

|ID|조작|기대|
|---|---|---|
|S5-01|STEP 01~20을 화면으로 처리|단계마다(00~20) `compare_step` 수량 19개 일치|
|S5-02|STEP 20 뒤 `compare_tables`|28표 78행 일치, 사건 11, 원장 14|

## 허용 파일 (S0)

`app/wms/config/initializers/wms.rb`, `app/wms/lib/wms/demo.rb`(신규), `app/wms/lib/tasks/wms.rake`, `app/wms/test/lib/wms/demo_test.rb`·`app/wms/test/integration/ui/demo_login_test.rb`(신규), 이 작업서, [실행 안내서](PRJ-001-MVP-Demo-Guide.md), 결과서, 위키·일지.

## 진행

|조각|상태|근거|
|---|---|---|
|S0|구현·시험 완료 (2026-12-22)|[결과서](../50-results/PRJ-001-MVP-S0-result.md)|
|S1|구현·시험 완료, PR #86 병합 (2026-12-22)|[결과서](../50-results/PRJ-001-MVP-S1-result.md)|
|S2|구현·시험 완료, PR #105 (2026-12-23, 독립 검토 전)|[결과서](../50-results/PRJ-001-MVP-S2-result.md)|
|S3|구현·시험 완료, PR #105 (2026-12-23, 독립 검토 전)|[결과서](../50-results/PRJ-001-MVP-S3-result.md)|
|S4|구현·시험 완료, PR #105 (2026-12-23, 독립 검토 전)|[결과서](../50-results/PRJ-001-MVP-S4-result.md)|
|S5|구현·시험 완료, PR #105 (2026-12-23, 독립 검토 전)|[결과서](../50-results/PRJ-001-MVP-S5-result.md)|
