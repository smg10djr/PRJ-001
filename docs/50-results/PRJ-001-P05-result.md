# P05 · 반출 및 보류 검증 결과

2026-12-17 · 기준 4512f4e · Ruby 3.3.14 / Active Record 8.0.2 / SQLite 3.50.3 메모리 DB

[설계](../40-tasks/PRJ-001-P05.md) · [신규 Action](../../app/prj001/lib/outbound_changes.rb) · [검증 소스](../../app/prj001/test/outbound_policy_test.rb) · [취소 비교식 결정](../30-decisions/ADR-DEV-006-SQLite-Cancellation.md)

## 기대와 결과

|시험|기대|실행 결과|
|---|---|---|
|EX8-01|총 가용 100이나 지정 LOT 재고 10, 요청 50|지시 상세 및 예약에서 LOT_UNSUPPORTED, 변경 0. 지정 예약 성공 경로는 범위 밖|
|EX8-02|가용 70, 요청 100|기본 전량 거절, 정책 허용 시 70 예약·30 부족·가용 0. 취소량 0. 재요청 불변|
|EX8-03 대체 가능|80 할당·70 피킹 후 부족 10|원 구획 10 보류, 다른 위치에 10 할당, 추가 피킹 후 출고대기 80|
|EX8-03 대체 없음|기존 70 유지, 부족 10 재사용 방지|AWAITING_DECISION, 보류 10, 작업 취소 10, 주문 취소 0. 중복 처리 차단|
|EX8-04 잔여 취소|지시 80·출하 30·미피킹 50|출하 30 유지, 50 취소, 열린 확보 0, 총 보유 60 불변. 확정분 취소 차단|
|EX8-04 복귀|피킹 50, 미사용 검수 50|검수 취소, 원장 −50/+50, 보관 90·대기 0·확보 80. 다시 피킹해도 같은 검수로 출하 불가|
|EX8-05|보유 100·할당 30·보류 20|가용 50, 해제 후 70. 중복 해제 거절. 격리 구획의 가용 기여 0|
|해제와 취소|할당에서 미할당으로 30 이동 후 해제|가용 10 유지 후 40으로 증가. 별도 혼합 취소에서 할당 30·미할당 50 모두 정리|
|장애·마감|보류 INSERT 직후와 복귀 원장 기록 중 예외|두 경우 전체 행 불변. 복귀 중 취소했던 검수도 ACTIVE로 복원. 마감 신규 요청 차단|
|소수 부족|79.875 피킹 후 0.125 부족|복귀·잔여 취소 후 가용 89.875. 의심 0.125 보류 유지|
|소수 취소|요청 0.3, 처리 0.1, 취소 0.2|기존 CHECK 거절 재현. 승인한 두 비교식 수정 후 정상. 두 테이블 모두 직접 SQL 0.201 취소 거절 및 전후 동일|

## 회귀

- P05 신규 15건 212개 단언을 기본 시험에 포함했다. 기본 100건 1,044개, 별도 소수 5건 184개, 예약 7건 62개, 일별 대사 9건 35개. 총 121건 1,325개 단언, 실패·오류·생략 0.
- EX-007 실제 실행과 문서 재생 20단계, 28테이블 78행 일치. A8 이동 11건·확보 9건과 A7 통합 원장 14행 대응 확인. FK·진단 SQL, P03-01 직접 SQL 38건 및 롤백·복구 시험 통과. 반입 기준 원본 11개·엔터티 8개·ERD 일치.
- config/approved.json에 새 YAML 다섯 개의 해시를 추가했다. 기존 시나리오 본문과 해시는 보존했다. lib/plan.rb, business_engine.rb, documents.rb, outbound_changes.rb와 테스트를 갱신했다. 신규 DB 생성 SQL 두 파일의 CHECK 비교식 외에 DDL 변경은 없다.
- SQLite 단일 프로세스 업무 시험과 기존 예약 경합 회귀 결과다. PostgreSQL의 실제 행 잠금, 다중 세션 취소·복귀 경합, 운영 부하는 미검증이다. 기존 DB 파일에는 변경을 적용하지 않았다. 다음은 P06 통합 회귀다.

## 실행 명령

```sh
python3 -I tools/inbound.py check
cd app/prj001
export LANG=C.UTF-8
ruby test/outbound_policy_test.rb --seed 1234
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
