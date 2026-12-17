# PRJ-001-P06-A 결과 · 실사 중 적치 차단

2026-12-17 · 기준 main `5e5ce88` · 구현 `46bd5ad` · [작업서](../40-tasks/PRJ-001-P06-A.md) · [ADR-DEV-009](../30-decisions/ADR-DEV-009-Count-And-Missing.md) R02 B안

## 결과

피킹 부족 실사 통제(`STOCK_HOLD.hold_reason=PICK_SHORTAGE`, 미해제)가 걸린 재고 조각으로의 적치를 막았다. 사유 코드는 기존 `COUNT_REQUIRED`를 재사용한다. 물리 DB, 트리거, 검산 규칙, CI, 검사기는 바꾸지 않았다.

## 변경 파일

| 파일 | 내용 |
|---|---|
| `app/prj001/lib/task_actions.rb` | `validate_instruction`: 적치 지시 등록 시 실제 도착지 조각(창고·화주·상품·LOT·위치, AVAILABLE)을 **조회만** 하고 있으면 `require_clear`. 조각을 새로 만들지 않는다. LOT 없는 조각도 같은 키로 비교한다. 다중 라인 중 하나라도 막히면 전체 거절·롤백. |
| `app/prj001/lib/business_engine.rb` | `check_task`(`PUTAWAY_EXECUTE`): 도착지 조각이 확정·잠금된 뒤 원장 기록 전에 같은 트랜잭션 안에서 `require_clear(@to.id)`. 지시 발행 후 통제가 걸린 경우를 실행 시점에 다시 막는다. |
| `app/prj001/test/outbound_policy_test.rb` | EX8-11A~D 신규 4건. |
| `app/labs/review_p06/counterexamples_test.rb` | CX-12를 "수용됨(결함)" 단언에서 "거절됨, 실사 종결 후 적치 가능" 단언으로 갱신. |

## 결함 재현 (수정 전)

수정 전 코드에서 CX-12 반례 시험이 통과했다. 즉 통제 중 조각(장부 20, 보류 10)에 적치 10이 수용되어 장부 30이 됐고, 적치 전 관측값 20으로 실사하면 감모 10이 장부·원장상 정합했다(산술로 발견 불가). 같은 신규 시험 4건은 수정 코드를 되돌리면 모두 실패했고(4 failures), 수정 후 모두 통과한다.

## 인수 시험

| ID | 시험 | 기대 | 실제 |
|---|---|---|---|
| EX8-11A | `test_ex8_11a_reject_instruction_to_counted_slice` | 장부 20 조각으로의 적치 지시 10 거절(`COUNT_REQUIRED`). 장부 20, 보류 10, 가용 0, 신규 감모 0, 지시 문서 0건. 재전송도 동일 | 일치 |
| EX8-11B | `test_ex8_11b_issued_task_rejected_at_execution_then_ok_after_count` | 통제 전에 발행한 지시도 통제 중 실행은 거절. 정상 실사 20 종결 후 실행 → 보유 30, 감모 0. 재전송 응답 동일·상태 불변 | 일치 |
| EX8-11C | `test_ex8_11c_other_slices_allowed_and_multi_line_rolls_back` | 같은 위치 다른 LOT, 새 조각은 적치 허용. 다중 라인 중 1건 차단 시 전체 거절 | 일치 |
| EX8-11D | `test_ex8_11d_count_variance_and_recount_release` | 장부 20/보류 10에서 실사 0·21은 `COUNT_VARIANCE`, 20 재실사로 해제 후 적치 지시 가능. 거절 시 모든 테이블 전후 동일 | 일치 |

거절 시 부분 변경 없음은 `reject`로 전 테이블 스냅샷(명령·문서·작업·사건·원장·잔액 포함)을 전후 비교해 확인했다. 시험 후 `v_invariant_errors`, `v_ship_errors`, `v_inbound_errors`, `v_restriction_errors`가 비어 있고 `foreign_key_check`도 비어 있다.

## 회귀

`ruby bin/check.rb` (app/prj001): 9단계 PASS. 기준선(`5e5ce88`)과 비교:

| 단계 | 기준선 | P06-A 후 |
|---|---|---|
| a7 | 115건 / 1294 | 119건 / 1367 |
| 나머지 엔진 단계 | precision 5/184, reservation 7/62, daily 9/35, recheck 7/83, p06 8/317 | 동일 |
| rails (P09-01) | 46건 / 183 | 46건 / 183 |

기존 시험은 수정하지 않았다. 증가분 4건은 신규 인수 시험이며 결함 재현 건수와 합산하지 않았다. 반례 실험실 `labs/review_p06` 7건 통과.

## 중복·동시성·롤백

- 중복 요청: 성공 명령의 재전송은 기존 응답(EX8-11B), 거절 명령의 재전송은 변경 없는 재거절(EX8-11A·D).
- 롤백: 실행 시점 거절은 조각 생성·원장·명령 접수 행까지 같은 트랜잭션에서 되돌아간다(스냅샷 비교).
- 동시성: 새 동시성 시험은 추가하지 않았다. 통제 확인이 적치 도착지 조각 잠금 후 같은 트랜잭션에서 수행되므로 SQLite 단일 기록자 경계에서는 직렬화된다. 이는 SQLite 쓰기 경합이며 PostgreSQL 행 잠금 검증이 아니다(P07).

## 미검증·제외

- PostgreSQL 잠금·동시성·성능.
- 적치 외에 통제 중 조각으로 재고가 들어가는 다른 경로(반품 복귀 등)는 이번 작업에서 확인·변경하지 않았다. 기존 동작 그대로다.
- 화면·API 연계는 범위 밖(P09 후속).
