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

## 허용 파일 (S0)

`app/wms/config/initializers/wms.rb`, `app/wms/lib/wms/demo.rb`(신규), `app/wms/lib/tasks/wms.rake`, `app/wms/test/lib/wms/demo_test.rb`·`app/wms/test/integration/ui/demo_login_test.rb`(신규), 이 작업서, [실행 안내서](PRJ-001-MVP-Demo-Guide.md), 결과서, 위키·일지.

## 진행

|조각|상태|근거|
|---|---|---|
|S0|구현·시험 완료 (2026-12-22)|[결과서](../50-results/PRJ-001-MVP-S0-result.md)|
|S1~S5|대기|—|
