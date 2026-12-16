# P03-02 · 업무일 마감 통제 시험 결과

2026-12-17 · [설계와 승인 범위](../40-tasks/PRJ-001-P03-02.md) · SQLite 프로토타입 · POL-07 / EX8-07

|시험|기대|실제|
|---|---|---|
|EX-007 각 단계의 신규 요청|마감 중·완료 시 거절, 모든 테이블 불변|20단계 × 2상태 모두 CLOSED. 전후 전체 행 동일|
|열린 날 정상 처리 후 마감·재전송|저장 결과만 조회|20단계 응답 동일, 추가 기록 없음|
|예정 변경·이동예정 등록, 조회, 재전송|마감 거절, 조회 허용, 무권한 및 본문 변경 거절|두 변경 거절, 예정량 100 조회, DENIED 및 REQUEST_CONFLICT|
|15일 마감, 16일 열림|미래 반입예정·반출지시 허용, 실적 날짜 변경 차단|두 등록 모두 16일 귀속. 반입확정 날짜 변경과 반송 날짜 주입 거절. 16일 마감 후 신규 지시 거절|
|기간 누락·다중 날짜 미지정·잘못된 날짜·미정 상태|안전하게 중단|PERIOD_MISSING, PERIOD_AMBIGUOUS, DATE, CLOSED 확인|
|기본 및 예약 회귀|실패 없음|기본 78건 726개 단언(마감 4건 212개 포함), 예약 7건 62개 단언. 실패·오류·생략 0|
|데이터 및 인덱스 회귀|기존 결과 유지|28테이블 78행, FK·진단 통과. 직접 SQL 38건 중 25건 허용 유지. 롤백·재시도·중복·복구 시험 통과|

## 변경 및 재현

app/prj001 아래 lib/business_engine.rb, lib/documents.rb에 공통 검사를 적용했다. test/period_test.rb를 test/a7_test.rb에 연결했다. test/restrictions_test.rb의 복수 날짜 사례에 서버 업무일을 지정해 기존 RELEASE_DATE 검사를 유지했다. 테이블·인덱스·트리거 변경은 없다.

```sh
python3 -I tools/inbound.py check
cd app/prj001
ruby test/period_test.rb --seed 1234
ruby test/a7_test.rb --seed 1234
ruby test/sqlite_check.rb
ruby ../labs/be007/reservation_test.rb --seed 1234
ruby ../labs/p03_01/verify.rb
ruby ../labs/p03_01/extra.rb
```

반입 기준 검사 전후 원본 11개·엔터티 8개·ERD 일치. 반입 V1.2 별도 구현 승인 상태는 바뀌지 않았다. 이번 시험은 상태를 순차 변경했다. SQLite에서 PostgreSQL의 행 잠금 동작을 검증할 수 없어 동시 마감 순서와 대기 시간은 [BE-007](../40-tasks/PRJ-001-BE-007.md)의 CON-003으로 남긴다.
