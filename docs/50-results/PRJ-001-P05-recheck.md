# P05 독립 재검증 결과

2026-12-17 · 기준 d9492f5 · 업무 소스 fbe369c · [검토와 결정안](../70-review/chatgpt/PRJ-001-P05-Review-001.md) · [추가 시험](../../app/labs/review_p05_chatgpt/recheck.rb)

## 실행 범위

Ruby 3.3.14, Active Record 8.0.2, SQLite 3.50.3 메모리 DB. GitHub 두 기준 사이에는 Claude 검토 자료·작업 일지 변경만 있다. 업무 소스, DDL, 기존 시험은 수정하지 않았다. 추가 시험은 현재의 문제 동작도 그대로 단언한다. 개선 후에는 기대값을 변경해야 한다.

- 기본 100건 1,044개 단언, 소수 5건 184개, 예약 7건 62개, 일별 대사 9건 35개. 총 121건, 1,325개 단언, 실패·오류·생략 0. EX-007 SQLite 28테이블 78행과 FK·진단 정상.
- Claude 반례 8건 90개 단언, 추가 독립 시험 7건 83개 단언 통과. 결함 동작 재현과 정상 차단을 모두 포함한다.
- 반입 원본 11개·엔터티 8개·ERD 일치. PostgreSQL 및 실물 실사는 수행하지 않았다.

## 추가 시험의 기대와 관찰

|ID|대조 조건과 기대|실제 결과|
|---|---|---|
|R01·05|피킹 70, 부족 보류 10 후 정상 가용 10을 다른 주문에 먼저 할당한다. 의심 10은 실사 전 재할당되지 않아야 한다.|가용 0에서 추가 예약 거절. 일반 해제 후 가용 10, 추가 예약·할당 성공. S2 보유 20 전량 할당, 진단 뷰 오류 0. 장부상 재사용 가능성을 입증한다. 실제 실물량은 측정하지 않았다.|
|R02|부분 출하 영향 없이 50개 전부 불합격으로 검수한다. 후속 처리 경로가 필요하다.|출하 0인데 복귀·취소·출하·재검수 네 경로 모두 거절됐다.|
|R03 A|검수 50 한 건, 출하 30 후 미사용 20을 복귀한다.|CHECK_REVERSAL_UNSUPPORTED. 주문 잔여 50 취소는 RETURN_REQUIRED.|
|R03 B|같은 수량을 30과 20 두 건으로 검수하고 먼저 등록한 30을 모두 출하한다.|미사용 20의 검수 취소·복귀 성공. 잔여 주문 50 취소, 출하 30과 검수 사용량 30 유지. 따라서 부분 출하 자체보다 검수 한 건을 일부만 사용한 상태가 문제다.|
|R04|부분 예약 70/80 후 추가 예약으로 80 전량 확보한다.|최초 응답 short_qty는 10으로 유지됐다. 정상적인 멱등 응답이며 미해결 수량은 0이다.|
|R11|50 피킹·50 복귀·30 피킹 후 새 작업으로 50 재피킹한다.|기존 작업 완료 80, 당시 출고대기 30. 추가 작업 후 누적 완료 130, 대기 80. 물량 오류와 총 작업량 차이를 구분해야 한다.|
|R07|대체 후보 0개와 빈 후보 12개를 따로 측정한다.|보류 합계 SELECT 5회 → 17회. 조회 증가 재현. SQLite 결과로 PostgreSQL 잠금 범위는 확인하지 못한다.|

## 비용과 소수 비교

Claude 측정기를 재실행했다. STOCK_DEALLOCATE 10의 5회 중앙값은 이력 추가 전 15.2ms, 구획 10만 행 38.0ms·100만 행 203.3ms, 확보 10만 행 51.4ms·100만 행 376.5ms였다. 매번 SQL 66개였다. 합성 자료의 단일 명령이며 운영 TPS가 아니다. 소수 측정 8개 조합에서 정상 합계 차이는 0이고 원장 1행 누락 차이 −0.001을 모두 검출했다.

## 재현

```sh
python3 -I tools/inbound.py check
cd app/prj001
export LANG=C.UTF-8
ruby ../labs/review_p05_chatgpt/recheck.rb --seed 1234
ruby ../labs/review_p05/counterexamples_test.rb --seed 1234
ruby ../labs/review_p05/bench_history.rb
ruby ../labs/review_p05/precision_limit.rb
ruby test/a7_test.rb --seed 1234
ruby test/precision_test.rb --seed 1234
ruby ../labs/be007/reservation_test.rb --seed 1234
ruby ../labs/p03_04/integrity_test.rb --seed 1234
ruby test/sqlite_check.rb
```

다음 기술 작업은 R01 일반 해제 차단과 무변경 회귀 시험이다.
