# PRJ-001-P06-B 결과 · 감모(MISSING) 처분 증빙 검증

2026-12-17 · 기준 P06-A 직후 · 구현 `210def8` · [작업서](../40-tasks/PRJ-001-P06-B.md) · [ADR-DEV-009](../30-decisions/ADR-DEV-009-Count-And-Missing.md) R04 C안

## 결과

`CHECK_DISPOSE`의 `MISSING`은 이제 **서버가 제공하는 `evidence:` 콜백이 돌려준 실사 증빙**이 처분 대상과 맞을 때만 재고를 줄인다. 승인자 번호만 돌려주는 기존 `approval` 콜백으로는 통과하지 못한다(수정 전 CX-15에서는 통과했다). PASS·DAMAGE·WRONG_PICK 처분과 `SHORTAGE_COUNT`는 바꾸지 않았다. 물리 DB, 트리거, `config/approved.json`, 계획 입력 필드는 바꾸지 않았다.

### 검증 규칙 (`verify_missing_evidence`, 서버 쪽 신뢰 근거로 대조)

| 순서 | 검증 | 사유 코드 |
|---|---|---|
| 1 | 증빙 조회 결과 없음·형식 아님·`kind≠COUNT`·ID 불일치 (요청 `evidence_id`는 조회 키일 뿐) | `EVIDENCE_REQUIRED` |
| 2 | 상태가 `APPROVED`가 아님(미승인·취소) | `EVIDENCE_STATE` |
| 3 | 이미 어떤 검수 처분(`CHECK_ACTION`)에 사용된 증빙 번호 | `EVIDENCE_USED` |
| 4 | 창고·화주·상품·LOT·위치·스테이징 조각·출고 라인·피킹 약정·검수 대상 불일치 | `EVIDENCE_SCOPE` |
| 5 | 관측 이후 해당 조각 원장이 움직임(`ledger_mark` ≠ 현재 최신 원장 사건) | `EVIDENCE_STALE` |
| 6 | 증빙 수량 ≠ 처분 수량(BigDecimal, 소수 3자리) | `EVIDENCE_QTY` |
| 7 | 증빙 승인자 없음 또는 `approval` 콜백이 같은 승인자를 돌려주지 않음 | `MANAGER_REQUIRED` |

기존 `FAIL_LIMIT`(미처리 불량 잔량 초과)는 그대로 먼저 적용된다. 증빙 분할은 범위 밖이라 처분 수량과 증빙 수량이 정확히 같아야 하며, 부분 처분은 수량별로 별도 증빙을 쓴다.

### 증빙 소비 방식 (DDL 없음)

증빙 사용은 재고를 줄이는 같은 `CHECK_ACTION` 행(`evidence_id`, `manager_id`)으로 기록된다. 소비 확인·`CHECK_ACTION`·`WORK_EVENT`·`STOCK_LEDGER`·`STOCK_SLICE`·`STOCK_COMMITMENT`·부족 이력·명령 응답이 한 트랜잭션이다. `CHECK_DISPOSE`가 이미 감소시키므로 `ADJUST_OUT`을 추가하지 않는다.

## 별도 승인이 필요한 사항 (적용하지 않음)

**증빙의 영구 저장·외부 연계는 이번에 만들지 않았다.** 현재 증빙 출처는 서버가 주입하는 콜백이며, 시험에서는 시험용 대역(test double)이다. 실제 실사 시스템·증빙 저장소와의 연계는 증명되지 않았다. 운영 연결에는 아래 중 하나가 필요하며 물리 DB 변경이므로 **별도 변경안·승인 후**에만 적용한다.

| 안 | 내용 | 장점 | 위험·복구 |
|---|---|---|---|
| 1 | `count_evidence` 테이블 신설(증빙 ID, 종류, 상태, 범위 컬럼, 수량, 승인자, `ledger_mark`, 소비 사건 ID `UNIQUE`) + 마이그레이션 | DB 유일 제약으로 1회 소비를 PostgreSQL에서도 보장 | DDL·마이그레이션 승인 필요. 실패 시 이전 버전으로 롤백, 증빙 적재와 소비는 같은 트랜잭션 |
| 2 | 외부 실사 시스템 조회 API를 콜백 구현으로 연결 | 스키마 변경 없음 | 외부 계약·가용성 의존. 조회 실패는 MISSING 거절로 처리(공제 안 함). 소비 기록은 `CHECK_ACTION`에 남음 |

SQLite 프로토타입은 현재 구조를 유지하고 PostgreSQL 전환 시점(P07)에 안 1의 유일 제약을 반영할지 정하는 것을 권한다.

## 결함 재현 (수정 전)

수정 전 CX-15가 통과했다: 증빙 교차 검증 없이 승인 콜백+임의 증빙 번호로 `MISSING` 5가 스테이징 재고와 피킹 약정을 함께 줄였다. 수정 코드(`outbound_changes.rb`)만 되돌리면 신규·갱신 시험 8건이 실패했고(3 failures, 5 errors), 수정 후 모두 통과한다.

## 인수 시험

| ID | 시험 | 기대 | 실제 |
|---|---|---|---|
| EX8-12A | `test_ex8_12a_no_valid_evidence_no_deduction` | 증빙 콜백 없음·숫자만 반환·존재하지 않음·미승인·취소·권한 없음·다른 승인자 모두 거절. 스테이징 50, 불량 5 유지 | 일치 |
| EX8-12B | `test_ex8_12b_evidence_must_match_target` | 다른 화주·상품·LOT·위치·조각·출고 라인·약정·검수 항목, 수량 불일치, 0.001 초과, 관측 후 이동으로 무효화된 증빙 각각 거절 | 일치 |
| EX8-12C | `test_ex8_12c_valid_evidence_deducts_once`, `test_ex8_12c_after_shipment_keeps_shipment` | 유효 증빙 5: 스테이징·약정 50→45, 불량 5→0, 감모 합계 5, 부족 이력 5, 합격 45 유지. 출고 45 선행 변형은 출고 45 유지 | 일치 |
| EX8-12D | `test_ex8_12d_reuse_and_resend`, `test_ex8_12d_evidence_reuse_with_failed_remainder_left`, `p06_test#test_09`, `#test_10` | 잔량이 있어도 같은 증빙+다른 키 거절(`EVIDENCE_USED`). 두 연결 동시 요청은 1회만 소비. 같은 키·내용은 기존 응답, 같은 키·다른 내용은 `REQUEST_CONFLICT` | 일치 |
| EX8-12E | `test_ex8_12e_fault_after_evidence_and_after_ledger_rolls_back` | 증빙 행 삽입 직후·원장 삽입 직후 장애 주입 시 증빙과 업무 행 전부 롤백, 같은 증빙으로 재처리하면 1회만 차감 | 일치 |

기존 `test_ex8_04b_all_failed`의 MISSING 경로는 구체 증빙 시험으로 교체했다(기대값 완화 없음, 요구가 더 엄격해짐). 동시성 시험(test_09·10)은 파일 DB(WAL, timeout 0) 두 연결로 한 쪽이 첫 원장 삽입 직후 멈춘 상태에서 다른 쪽이 SQLite BUSY를 받는 것을 확인한다. 이는 **SQLite 쓰기 경합**이며 PostgreSQL 행 잠금 검증이 아니다.

## 회귀

`ruby bin/check.rb` 9단계 PASS. 기준선(`5e5ce88`: a7 115/1294, p06 8/317, rails 46/183)에서 a7 126건/1532, p06 10건/346, 그 외 단계와 rails 46건/183 동일. 기존 엔진 151건 모두 통과하며 신규 13건(P06-A 4 + P06-B 7 + 동시성 2)이 더해졌다. 반례 실험실 7건 통과(CX-12·CX-15는 수정된 동작을 단언하도록 갱신).

P09-01 Rails 반입확정 API: `Executor.call`의 새 키워드 `evidence:`는 선택 인자라 호출부 변경이 없다. `app/wms` 46건 통과.

## 미검증·제외

- 실제 실사 시스템·증빙 저장소 연계(시험 대역만 사용).
- PostgreSQL 잠금·동시성·성능.
- `SHORTAGE_COUNT`의 `evidence_id`와 MISSING 증빙 ID의 교차 중복은 검사하지 않는다(서로 다른 종류의 증빙).
- 증빙 분할, 화면·API 연계.

## 독립 코드 리뷰

개발과 별개의 읽기 전용 검토자가 검토했다. High 없음. 반영·기록한 내용:

- **반영**: 증빙 번호 재사용 검사를 MISSING뿐 아니라 모든 검수 처분으로 넓혔다(번호 공유 시 이중 사용 방지). 회귀 9단계 재통과.
- **한계(미해결, 기록)**: 중복 소비 방지가 DB 유일 제약이 아니라 SQLite 쓰기 직렬화(`execute`가 `COMMAND_RECEIPT` 삽입으로 먼저 쓰기를 시작)에 의존한다. PostgreSQL READ COMMITTED에서는 보장되지 않으므로 위 안 1(유일 제약) 또는 행 잠금이 필요하다. 승인자 권한은 `approval:` 콜백 구현에 의존하며 시험의 승인 람다는 대역이라 실제 권한 검증은 증명되지 않았다. `SHORTAGE_COUNT`의 `evidence_id`와의 교차 중복은 검사하지 않는다.
- **기록**: LOT 없는 슬라이스는 SQLite UNIQUE가 NULL을 구분하므로 여러 행이 있을 수 있다. 지시 등록 검사가 빗나가도 실행 시 `@to` 기준 검사가 최종 차단한다.
- **검토 의견 중 불채택**: EX8-12E의 롤백 검증이 약하다는 지적은, `reject`가 전 테이블 전후 스냅샷을 비교하므로 이미 충족된다고 판단했다.
