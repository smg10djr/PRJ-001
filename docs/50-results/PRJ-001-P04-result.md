# P04 · 다건 반입확정 검증 결과

2026-12-17 · 기준 6e8ddef · Ruby 3.3.14 / Active Record 8.0.2 / SQLite 3.50.3 메모리 DB

[설계](../40-tasks/PRJ-001-P04.md) · [공통 실행기](../../app/prj001/lib/business_engine.rb) · [전표 처리](../../app/prj001/lib/receipt_document.rb) · [자동 시험](../../app/prj001/test/receipt_document_test.rb)

## 기대값과 실제 데이터

|시험|기대|실제|
|---|---|---|
|EX8-06|두 상품 30개와 40개를 한 전표로 인수|명령·헤더 각 1건, 상세·사건·원장·인수 각 2건, 인수량 70. 각 검수와 원장 추적 확인|
|적치 연결|확정 상세별 적치 후 입고장 0, 보관장 70|기대와 일치. 불변식 오류 0건|
|EX8-08|서로 다른 검수 100건을 A 30, B 40, C 30행으로 구성. B 21행의 합격 1개에 2개 요청|OK / FAILED(PASS_LIMIT, 21) / OK. A·C 60행, B 상세·사건·성공 명령 0건|
|B 단독 재처리|21행을 1개로 수정하고 A·C 불변|기존 명령 ID·결과 동일. 최종 명령·헤더 각 3건, 상세·사건·원장 각 100건, 보유 100. 전체 재요청 전후 모든 테이블 동일|
|실제 쓰기 후 롤백|같은 검수 100개를 분할해 B 21행의 원장 삽입 직후 예외 발생|SQL 알림으로 총 81번의 삽입 관찰. 저장은 A·C의 원장 60건과 인수 60건만 유지. FK 오류 0건|
|같은 도착에 검수 2건|각 50개라도 미인수 90개면 거절|CUSTODY, 전체 불변. 100개로 복원 후 두 상세 성공|
|권한·범위·재전송|권한 부족, 여러 예정 혼합, 검수 연결 오류, 같은 키의 본문 변경, 원천 중복, 마감일 신규 요청 차단|DENIED, MIXED_PLAN, BASIS, REQUEST_CONFLICT, DUPLICATE_EVENT 또는 EVENT_CONFLICT, CLOSED 확인. 마감 후 동일 성공 요청은 재생|
|입력·배치 오류|빈 배열, 101행, 정밀도 초과, 임의 필드, 외부 트랜잭션 거절. 제어행 누락 후 다음 전표 실행|모두 거절. 제어행 누락·잘못된 전표·정상 전표 순서로 FAILED / FAILED / OK. 소수 0.100 + 0.2는 0.3|

## 회귀 및 재현

신규 6건 98개 단언을 test/a7_test.rb에 연결했다. 기본 85건 832개 단언에 신규 시험 포함. 별도 소수 5건 184개, 예약 7건 62개, 대사 9건 35개. 합계 106건 1,113개 단언, 실패·오류·생략 0건.

EX-007 실제 실행과 문서 재생 20단계, 28테이블 78행 일치. 구버전 이동 11건·확보 9건과 통합 원장 14행 대응 확인. P03-01 직접 SQL 38건과 중복·롤백·복구 회귀 통과. 반입 원본 11개·엔터티 8개와 ERD 검사 일치. 별도 반입 V1.2 승인 자료는 수정하지 않았다.

```sh
python3 -I tools/inbound.py check
cd app/prj001
export LANG=C.UTF-8
ruby test/receipt_document_test.rb --seed 1234
ruby bin/a7.rb
ruby test/a7_test.rb --seed 1234
ruby test/precision_test.rb --seed 1234
ruby test/sqlite_check.rb
ruby test/replay.rb
ruby bin/crosswalk.rb
ruby ../labs/be007/reservation_test.rb --seed 1234
ruby ../labs/p03_04/integrity_test.rb --seed 1234
ruby ../labs/p03_01/verify.rb
ruby ../labs/p03_01/extra.rb
```

## 경계

기존 단건 경로와 승인 Action을 재사용했다. 전표별 트랜잭션과 다건 입력은 SQLite 통합본의 애플리케이션 계층에 구현했다. 영구 테이블·인덱스·트리거·YAML 변경은 없다. 승인된 업무 정책과 별도로 배치 반환 계약은 README와 설계서에 명시했다. 단일 연결 순차 시험이며 다건 반입의 PostgreSQL 행 경합, 교착 재시도 및 운영 처리량은 검증하지 않았다. 다음 작업은 P05 예약 조건과 미지원 요청 검증이다.
