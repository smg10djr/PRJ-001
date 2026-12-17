# P09-02 · 설계 시뮬레이션 및 엔진 검증 기록

2026-12-17 · [5e5ce88](https://github.com/smg10djr/PRJ-001/commit/5e5ce88241ba2684805000601c1f504a9f19a172) · [작업서](../40-tasks/PRJ-001-P09-02.md) · [API 명세](../20-spec/PRJ-001-P09-02-API.md) · [인수 시험](../40-tasks/PRJ-001-P09-02-tests.md)

## 실행 범위

Ruby 3.3.14, Active Record 8.0.2, sqlite3 gem 2.7.3, SQLite 3.50.3. 소스·계약·시험 구성 50개 파일을 GitHub와 대조했다. 현재 잠금 파일의 sqlite3 gem은 2.10.2다. 임시 메모리 DB에서 기존 엔진을 직접 호출했다. HTTP 라우팅, 인증, 실제 Rails 응답은 미검증이다.

app/prj001에서 `ruby3.3 -`로 임시 검증 코드를 실행했다. test/full_setup을 불러 FullSetup을 포함한 뒤 boot_lab을 실행하고, API 예시 순서대로 Executor.call에 창고 1·화주 1 허용 콜백과 business_day 2026-12-15를 전달했다. 이 예시의 ID는 이전 응답을 사용했다.

## 실제 수량 변화

창고 내 확정 보유와 도크의 미인수 수량을 분리했다. 도크 미인수는 도착량에서 인수량과 반송량을 뺀 값이다.

|단계|미인수|확정 보유|가용|누적 사건|누적 원장|
|---|---:|---:|---:|---:|---:|
|INBOUND_REGISTER|0|0|0|0|0|
|ARRIVAL_REGISTER|100|0|0|0|0|
|INSPECTION_REGISTER|100|0|0|0|0|
|RECEIPT_CONFIRM|10|90|0|1|1|
|CUSTODY_RETURN|0|90|0|1|1|

도착 100 = 확정 90 + 불합격 반송 10 + 미인수 0. 확정한 90개는 RECEIVING에 있어 가용량에 기여하지 않는다. 적치 완료 이후의 가용 증가는 P09-03 후속 범위다.

## 전표별 핵심 쓰기 명세

아래는 단일 상세 예시에서 소스에 따라 예상한 쓰기다. 실습용 키 발급 및 읽기·잠금은 생략했다. 예정·도착·검수·반송에는 각각 BE_DOC_REQUEST INSERT 후 결과 UPDATE가 포함된다.

|단계|INSERT|UPDATE 또는 불변 조건|
|---|---|---|
|예정|INBOUND_ORDER 1, INBOUND_LINE 1|예정 100. 수불 없음|
|도착|ARRIVAL 1, ARRIVAL_LINE 1, CUSTODY_MOVEMENT의 ARRIVAL 100|예정 원량 100 유지. 확정 재고 불변|
|검수|INSPECTION 1, ACTIVE, 1차, 합격 90·불합격 10|실물 및 미인수 이동 없음|
|확정|COMMAND_RECEIPT, WORK_EVENT, RECEIPT, RECEIPT_LINE, CUSTODY_MOVEMENT의 ACCEPT 90, STOCK_LEDGER +90 각각 1|기존 수령 구획 STOCK_SLICE 보유 +90, COMMAND_RECEIPT 결과 저장. 신규 구획이면 생성 후 반영|
|반송|CUSTODY_MOVEMENT의 RETURN 10|원검수와 확정 보유 90 유지. STOCK_LEDGER 추가 없음|

## 실패와 재처리 결과

5단계 각각 최초 성공 직후 동일 요청을 다시 보냈다. 응답과 전체 테이블 행이 동일했다. 별도 실행에서는 다음 오류를 두 번째 상세에 넣고 각 요청 직전과 직후 전체 테이블을 비교했다.

|전표|두 번째 줄|실제 엔진 결과|변경 행|
|---|---|---|---:|
|예정|없는 상품 99999|ActiveRecord::RecordNotFound|0|
|도착|100 도착 후 0.001 추가|PLAN_LIMIT|0|
|검수|90+10 검수 뒤 새 차수 0.001 추가|INSPECTION_LIMIT|0|
|확정|90 인수 뒤 0.001 추가|PASS_LIMIT|0|
|반송|10 반송 뒤 0.001 추가|FAIL_LIMIT|0|

정상 완료 후 무결성 검사 뷰 4개와 외래키 검사에서 오류 0건. 반입 V1.2 검사 `python3 tools/inbound.py check`는 설계 작업 전후 모두 원본 11개·엔터티 8개 일치. 검증한 것은 엔진의 업무 규칙과 예시이며 Rails 인수 시험 14개는 후속 구현 대상이다.

변경 파일은 작업서, API 계약, 시험표, 이 기록, 진행 현황과 작업 일지다. 코드·DDL·권한 설정은 변경하지 않았다.
