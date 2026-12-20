---
project: PRJ-001
id: P09-04-tests
status: ready
date: 2026-12-20
baseline: 2c9fcf9
database: SQLite
---
# P09-04 · 시험표 IN04

[작업서](PRJ-001-P09-04.md) · [API 계약](../20-spec/PRJ-001-P09-04-API.md) · [ADR-DEV-023](../30-decisions/ADR-DEV-023-P09-04-Read-API-Screens.md) · [P09-03 시험표(형식 참고)](PRJ-001-P09-03-tests.md)

2026-12-20 · **구현 전이며 시험은 아직 없다.** 기대값은 [API 계약](../20-spec/PRJ-001-P09-04-API.md)이다(Q1-A~Q8-B 승인). 새 시험은 `app/wms/test` 아래에 두고 기존 `rails` 단계에서 돈다(Q8-B, `harness.yml` 불변). 1단계 PR은 IN04-S, 2단계 PR은 IN04-01~를 담당한다(Q3-A).

## 준비

- user 모드, 시험용 검증기, 격리된 시험 DB(기존 P09-03 방식). 창고 1, 화주 X=(1,1)·Y=(1,2), 기존 엔진 호출로 상품·구획·재고·보류·증빙을 만든다. `use_transactional_tests = false`.
- 사용자: `vera` X의 VIEWER, `alice` X의 COUNTER, `bob` X의 SUPERVISOR, `carl` X의 CANCELLER, `dina` X의 AUDITOR, `eve` 부여 없음, `gus` Y의 VIEWER·AUDITOR(쌍 격리 시험).
- **읽기 전용 공통 확인:** 요청 전후 6개 재고 표의 정렬된 원본 행과 `count_evidence`·`auth_audit`을 비교한다. 성공 조회는 모두 변화 0, 거절은 `auth_audit`에 DENIED 1행만 늘어난다.
- 응답은 허용 필드뿐인지, 토큰·신원 원문·`issuer`·`source_ref`·SQL·예외 메시지가 없는지 함께 본다.

## 1단계 · UI 스택 도입 (IN04-S)

|ID|기대|
|---|---|
|S01|`app/wms`의 기존 `ruby bin/rails test`가 도입 전과 같은 건수(225건, 6208단언)로 통과한다|
|S02|`app/prj001`의 `ruby bin/check.rb`가 통과한다. 기존 단계 수와 `ex007`(28표 78행)이 같고 `harness.yml`·CI가 바뀌지 않는다|
|S03|새 gem이 `bundle install`에서 해결되고 엔진이 핀한 gem 버전(`activerecord 8.0.2` 등)과 충돌하지 않는다. 충돌하면 영향을 보고하고 중단한다|
|S04|빈 레이아웃이 렌더되고 CSS·JS 자산이 응답한다(Windows에서 확인)|
|S05|예시 ViewComponent의 상태별 렌더링(빈·일반·오류)이 시험에서 통과한다|
|S06|엔진 소스, `db/*.sql`, `db_pg/*.sql`, 기존 라우트와 기존 API 응답이 바뀌지 않는다(diff와 기존 시험)|

## 2단계 · 조회 API (IN04-01~)

### 공통

|ID|기대|
|---|---|
|01|legacy 모드: 세 경로 모두 403 `FORBIDDEN`, 감사 행 0|
|02|인증 없음 401 `UNAUTHORIZED`, 미매핑·중지 사용자 403 `FORBIDDEN`|
|03|허용 목록 밖 쿼리 키 400 `UNKNOWN_PARAM`(이름만 응답)|
|04|`warehouse_id` 또는 `owner_id` 누락 400 `FIELDS`|
|05|ID가 `"abc"`, `"0"`, `"-1"`, `"1.5"`, `" 1"`, 19자리 → 400 `ID`|
|06|`limit`이 `"0"`, `"201"`, `"abc"` → 400 `LIMIT`|
|07|권한 없는 사용자(`eve`)와 필요한 역할이 없는 사용자(예: `vera`가 증빙 목록) → 403 `DENIED`, `auth_audit`에 DENIED 1행(동작 코드 `STOCK_READ` 또는 `EVIDENCE_LIST`), 응답에 쌍·사용자 외 정보 없음|
|08|성공 조회는 `auth_audit` 행을 쓰지 않는다(AU-07)|
|09|존재하지 않는 쌍 요청은 403 `DENIED`이고 감사 행의 쌍은 NULL이다|
|10|쌍 격리: X의 VIEWER가 Y를 조회하면 403, Y의 사용자가 X 데이터를 보지 못한다|
|11|읽기 전용: 모든 성공·거절 시험에서 6개 재고 표와 `count_evidence`가 요청 전후 같다|
|12|감사 행 쓰기가 실패해도(주입) 응답은 403 `DENIED`로 유지되고 경보만 남는다|
|13|외부 트랜잭션 안에서 조회 객체를 부르면 서버 결함(500)이다(서비스 단위 시험)|

### 가용량

|ID|기대|
|---|---|
|14|`vera`가 상품 가용량을 조회하면 `v_availability` 값과 같고 `available_qty`는 소수 3자리 문자열|
|15|(창고, 화주, 상품) 행이 없으면 404 `NOT_FOUND`|
|16|`product_id` 누락 400 `FIELDS`|
|17|예약이 공급보다 많은 상태를 만들면 음수 값을 그대로 응답한다|
|18|호출당 SQL 수를 기록한다(인증·권한 제외 조회 SQL은 1건)|

### 재고 조각

|ID|기대|
|---|---|
|19|목록 필드가 계약의 8개뿐이고 `lot_id` null 처리, 수량은 소수 3자리 문자열|
|20|`product_id`·`location_id` 필터가 맞는 행만 돌려준다|
|21|커서: `limit=2`로 끝까지 돌 때 중복·누락이 없고 마지막 쪽 `next_before_id`는 null|
|22|`limit` 생략 시 50건, 200건 초과 요청 거절(06)|
|23|`hold_qty`는 미해제 보류의 합이고 해제된 보류는 포함하지 않는다. 보류 없으면 `"0.000"`|
|24|다른 쌍의 구획은 나타나지 않는다|
|25|SQL 수가 행 수에 비례하지 않는다: 1행 쪽과 50행 쪽의 조회 SQL 수가 같다(SQL-08, N+1 없음)|

### 실사 증빙 목록

|ID|기대|
|---|---|
|26|전 상태(PENDING·APPROVED·CANCELLED·CONSUMED)가 목록에 나오고 `evidence_id` 내림차순|
|27|`status`·`purpose_code`·`product_id` 필터가 맞는 행만 돌려준다|
|28|잘못된 `status` 400 `STATUS`, 잘못된 `purpose_code` 400 `PURPOSE`|
|29|허용 목록 16열만 나오고 `issuer`·`source_ref`·`ledger_mark`·`approved_grant_id`·`consumed_event_id`·`outbound_line_id`·`commitment_id`·`check_id`가 없다|
|30|수량 `book_qty`·`counted_qty`·`approved_loss_qty`는 밀리 단위에서 소수 3자리 문자열로 바뀌고 없으면 null|
|31|역할 표: COUNTER·SUPERVISOR·CANCELLER·AUDITOR는 허용, VIEWER만 가진 사용자와 부여 없는 사용자는 403(07)|
|32|커서와 쌍 격리(21, 24와 같은 확인)|
|33|기존 `POST /api/v1/count-evidences`·approve·cancel 시험(IN03)이 그대로 통과한다(경로 충돌 없음)|

## 2단계 · 화면 (IN04-U)

|ID|기대|
|---|---|
|U01|S1·S2·S3 각각 빈 결과, 일반 목록, 다음 쪽 있음, 잘못된 입력, 권한 없음, 서버 오류 상태가 렌더된다(ViewComponent 단위 + 요청 시험)|
|U02|로그인하지 않은 요청은 로그인 화면으로 이동한다. 화면이 JSON 데이터를 노출하지 않는다|
|U03|`WMS_DEV_LOGIN`이 꺼져 있으면 로그인 경로가 없다(404)|
|U04|production 환경에서 `WMS_DEV_LOGIN=1`이면 부팅을 거부한다|
|U05|공용 토큰으로는 화면에 들어갈 수 없다|
|U06|같은 조회 조건으로 API(JSON)와 화면(HTML)이 같은 행을 보여 준다(같은 조회 객체, Q7)|
|U07|S1~S3 페이지에 등록·승인·취소 등 쓰기 폼이 없다(로그아웃 제외)|
|U08|로그인 폼에 CSRF 토큰이 있고 없으면 거절된다. 세션 쿠키는 `HttpOnly`·`SameSite=Lax`|
|U09|화면 응답 어디에도 토큰·신원 원문·`issuer`·`source_ref`가 없다|
|U10|접근성 기본 항목: 표 머리 구분, 입력 라벨, 오류 메시지 연결, 키보드 이동(ADR-DEV-020 기본 항목 확인 목록과 대조)|

## 2단계 · 개발·시연 로그인 (IN04-L)

[설계 메모](../20-spec/PRJ-001-P09-04-DevLogin-Design.md) L1~L5 승인(2026-12-20). 시계는 주입하고 캐시 저장소는 시험에서 메모리로 바꾼다.

|ID|기대|
|---|---|
|L01|비밀이 맞고 `urn:wms:dev` 사용자이면 로그인되고 세션 쿠키가 생긴다. 응답·쿠키에 비밀·신원 원문이 없다|
|L02|틀린 비밀, 없는 사용자, `DISABLED` 사용자는 같은 응답이다. 세션이 생기지 않는다|
|L03|다른 발급자의 `wms_user`로는 올바른 비밀로도 로그인되지 않는다|
|L04|로그인 뒤 사용자를 `DISABLED`로 바꾸면 다음 요청이 로그인으로 이동한다|
|L05|유휴 30분·절대 8시간 초과 세션은 거절된다(시계 주입)|
|L06|로그인마다 세션이 새로 만들어진다(`reset_session`)|
|L07|루프백이 아닌 주소의 로그인 요청은 404다|
|L08|분당 10회를 넘으면 429다|
|L09|켜짐 + `legacy` 모드, 켜짐 + 비밀 16자 미만은 부팅이 거부된다(U04의 production 거부와 별도)|
|L10|로그인·로그아웃이 `auth_audit`와 재고 6개 표를 바꾸지 않는다|
|L11|화면에서 만든 `Principal`의 `channel`은 `UI`이고 거절 감사 행도 `UI`다(Principal 부분은 로그인 구현에서 통과, 거절 감사 행은 `ReadRefusal` 구현 때 확인)|

## 회귀와 되돌림

|ID|기대|
|---|---|
|R01|P09-01~03·AUTH-04 기존 시험과 `app/prj001`의 `ruby bin/check.rb`가 통과한다. 반입 검사(`py -3 tools/inbound.py check`)가 작업 전후 통과한다|
|R02|되돌림 확인: 권한 확인(07), 한도 상한(06·22), 허용 목록(29), N+1 방지(25)를 각각 되돌리면 해당 시험이 실패한다|
|R03|`harness.yml`·CI·엔진·DDL의 diff가 비어 있다(Q8-B)|

## 측정과 미검증

각 API 호출의 SQL 수와 읽은 행을 SQLite에서 기록한다(SQL-09). 데이터 규모(구획 수, 증빙 수)를 함께 적는다. 미검증으로 결과서에 적는다: PostgreSQL 조회 계획·규모(P08), 증빙 표 쌍별 인덱스 부재 영향, 실제 인증기관, 브라우저별 호환.
