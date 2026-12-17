# PRJ-001-P06-B-02 결과 · 실사 증빙 저장과 단일 소비

2026-12-17 · 기준 main `7354c95` · 구현 `24c9019` · [작업서](../40-tasks/PRJ-001-P06-B-02.md) · [ADR-DEV-010](../30-decisions/ADR-DEV-010-Count-Evidence.md) · [DDL 재검증·승인 요청](../70-review/claude/PRJ-001-P06-B-02-DDL-Review.md)

승인 범위: 사용자가 D1~D4(DDL 파일 추가, 적재 목록, 증빙 번호 발급·충돌 규칙, 서비스 규칙)를 승인했다. 트리거 없음, A7 핵심 엔진 7개 표 변경 없음.

## 결과

`count_evidence`(WMS 업무 표 1개)를 추가하고 `MISSING`과 `SHORTAGE_COUNT`가 같은 증빙 번호 체계를 쓰도록 연결했다. 소비는 조건부 `UPDATE` 한 문장이고 변경 행이 정확히 1일 때만 진행한다. 소비 표시, 부모 사건, 처분 기록, 원장·재고, 명령 완료가 한 트랜잭션이다.

## 변경 파일

| 파일 | 내용 |
|---|---|
| `app/prj001/db/15_count_evidence.sql` (신규, D1) | 초안 DDL 그대로(STRICT, UNIQUE 2개, FK, CHECK). 트리거·수동 인덱스 없음. 기존 DDL 파일은 수정하지 않음. |
| `app/prj001/lib/count_evidence.rb` (신규, D3·D4) | `CountEvidenceStore`: 등록·승인·취소(조건부 UPDATE, 변경 1행 확인), 조회 콜백(`source`), 소비(`consume!`), 과거 번호 충돌 검사(`legacy_use?`). 번호는 엔진 전역 순번(`lab_seq`)에서 발급하고 과거 `CHECK_ACTION`·`SHORTAGE_COUNT` 응답 번호와 같으면 발급을 거절한다. |
| `app/prj001/lib/outbound_changes.rb` | `MISSING`: 저장 증빙이면 목적·소비·상태·범위·원장 위치·수량·승인자 검증 후 소비. 증빙 번호를 다른 처분(PASS·DAMAGE·WRONG_PICK)에 쓰면 `EVIDENCE_PURPOSE`. |
| `app/prj001/lib/restrictions.rb` | `SHORTAGE_COUNT`: 증빙 소스가 연결되었거나 등록된 번호면 증빙 검증·소비(부모 `SHORTAGE_COUNT` 사건에 연결, `RELEASE_HOLD`/`ADJUST_OUT`이 `@event`를 바꾸기 전에 확보). |
| `app/prj001/lib/business_engine.rb` | `count_evidence` 적재. |
| `app/wms/lib/wms/engine_schema.rb` (D2) | Rails 앱 DB 적재 목록에 15번 추가. |
| `app/prj001/test/count_evidence_test.rb` (신규, a7 묶음에 포함) | 무결성·소비·교차 사용·강제 실패 17건. |
| `app/prj001/test/p06_test.rb` | 적재 목록에 15번 추가, 동시성 test_11~13. |
| `app/labs/p06_b02_review/ddl_review_test.rb` | DDL 초안 독립 재검증 5건(승인 요청 시 작성). |

EX-007 검사(`sqlite_check`)는 15번 파일을 읽지 않아 **28개 표·78행이 유지**된다.

## 인수 시험 (작업서 3절)

| 작업서 항목 | 시험 | 결과 |
|---|---|---|
| 정상 실사 부모 사건 1회 연결, 차이 0, 보류 초과·초과 실물은 기존 예외 정책 유지 | `shortage_count_consumes_against_parent_event_for_all_outcomes`(실사 20/10/15), `shortage_count_out_of_range_keeps_adr008_and_evidence`(9·21은 `COUNT_VARIANCE`, 증빙은 `APPROVED` 유지, 21은 등록도 거절) | 통과 |
| 관측 0 | `missing_*`(장부 5, 관측 0, 승인 감모 5) | 통과 |
| 감모 5에 요청 5, 4, 5.001 독립 실행 | `missing_request_quantity_variants_each_independent`: 4 → `EVIDENCE_QTY`, 5.001 → `FAIL_LIMIT`, 5만 성공 | 통과 |
| 두 실사 업무 사이 양방향, MISSING과 기타 처분 사이, 과거 사용 번호 | `shortage_evidence_cannot_dispose_and_missing_evidence_cannot_count`, `cross_use_with_dispositions_and_legacy_numbers`, `registered_number_without_evidence_source_is_refused` → `EVIDENCE_PURPOSE`/`EVIDENCE_USED` | 통과 |
| 원천 중복 발급 | `register_derives_facts_and_is_idempotent_by_source`: 같은 내용은 같은 번호, 다른 내용은 `EVIDENCE_SOURCE_CONFLICT` | 통과 |
| 승인 취소, 권한 회수, 다른 화주, NULL LOT 불일치, 위치 불일치, 관측 후 이동 | `state_machine_conditional_updates`, `missing_rejections_change_nothing`, `missing_moved_after_observation_is_stale` — 모두 변경 없음(전 테이블 스냅샷 비교) | 통과 |
| 동일 명령 재전송 | `missing_consumed_once_linked_to_dispose_event`, 실사 재전송 | 통과 |
| 다른 명령의 동시 소비 | `p06_test#test_11`(파일 DB WAL, 두 연결) | 통과 |
| 취소와 소비 경쟁, 상태 덮어쓰기 없음 | `p06_test#test_12`, `#test_13` | 통과 |
| 소비 직후·원장 반영 후 강제 실패 | `forced_failure_after_consumption_and_after_ledger_rolls_back`, `forced_failure_shortage_count`: 부분 변경 없음, 이후 정상 재시도 1회 | 통과 |

수정 전 재현: 엔진 수정(`outbound_changes.rb`, `restrictions.rb`)만 되돌리면 신규 시험 중 8건, 동시성 3건 중 2건이 실패했다.

## 회귀

`ruby bin/check.rb` 9단계 PASS. 기준선(P06-A·B 완료 시점) 대비:

| 단계 | 이전 | 이번 |
|---|---|---|
| ex007 | 28개 표·78행 | 동일 |
| a7 | 126건 / 1532 | 143건 / 1947 (+17) |
| p06 | 10건 / 346 | 13건 / 374 (+3) |
| precision·reservation·daily·recheck | 5/7/9/7건 | 동일 |
| rails | 46건 / 183 | 46건 / 183 |

기존 시험의 기대값은 바꾸지 않았다. 기존 `SHORTAGE_COUNT` 시험(임의 번호 19, 증빙 콜백 없음)은 그대로 통과한다(아래 한계 참조).

## 이관·복구 (적용 결과)

- 영속 운영 DB가 없어 신규 DB는 15번 파일까지 적재하는 것으로 충분하다. 추가 전용이며 기존 표·데이터를 바꾸지 않는다.
- 기존 파일 DB 이관 절차(백업, 과거 번호 사전 점검 3개 질의, 건수 대조, 복구 제약)는 [승인 요청서](../70-review/claude/PRJ-001-P06-B-02-DDL-Review.md) 3절 그대로다. 점검 질의는 `CountEvidenceStore.legacy_use?`가 실행하는 두 조회(`check_action.evidence_id`, `command_receipt.result_data`)와 같다. 과거 행의 증빙·승인 이력은 추정해 만들지 않았다.
- 소비 이력이 생긴 뒤 표 삭제나 구버전 단독 재기동은 금지한다.

## 미검증·한계 (숨기지 않음)

1. **실제 권한 연동은 미검증이다.** 저장소에 사용자·역할 표가 없고 Rails 인증은 환경변수 토큰 한 개다. 시험의 `PERM`/`APPROVER`는 대역이며 `permission` 미연결·조회 오류는 승인 차단으로 처리하는 것까지만 증명했다. 증빙 기반 처분 운영 경로는 열지 않았다.
2. **`SHORTAGE_COUNT`의 필수화는 이번 승인 범위가 아니다.** 증빙 콜백이 연결되었거나 등록된 번호일 때만 증빙을 검증·소비한다. 콜백 없이 임의 번호(19)를 쓰는 기존 호출은 종전 방식으로 계속 동작한다. 모두 증빙 기반으로 바꾸려면 기존 시험 준비 변경(승인 요청 3번)이 필요하며 사용자 승인 전에는 진행하지 않았다.
3. **통합 ERD 개수 정정(28 → 29)** 문서 반영도 승인 대기라 하지 않았다.
4. 소비 시 원장 위치 비교는 `MAX(event_id)` 방식으로 SQLite 단일 기록자 전제다. PostgreSQL에서는 구획 행 선잠금과 별도 문장 재조회(또는 구획 버전)로 P07에서 재검증해야 한다. 동시성 시험은 SQLite 쓰기 경합이며 PostgreSQL 행 잠금 검증이 아니다.
5. 증빙의 외부 시스템 연계(발급처 연결)는 범위 밖이다. 현재 등록은 WMS 서비스 호출이다.

## 독립 코드 리뷰와 반영

개발과 별개의 읽기 전용 검토자가 검토했다. High 없음(이중 소비·무검증 소비 경로 미발견, SQL 인용·소비 순서·원자성 정상 확인).

| 지적 | 처리 |
|---|---|
| M1 동시성 시험 부재 | 부분 반영. 두 연결 동시 시험은 `p06_test.rb` test_11~13에 있다(검토자가 `count_evidence_test.rb`만 보고 지적). 추가로 오래된 상태로 `consume!`을 직접 호출하면 `EVIDENCE_USED`/`EVIDENCE_STATE`와 상태 불변을 단언하는 시험을 넣었다. 두 세션 PostgreSQL 시험은 P07. |
| M2 MISSING 소비 시 장부량 미재검증 | **결함으로 확인해 수정.** PASS 처분은 원장 사건 없이 불량 잔량을 줄이므로 `ledger_mark`로 감지되지 않는다. 소비 시 `book_milli`가 현재 불량 잔량과 같은지 검사(`EVIDENCE_QTY`)하고 시험을 추가했다. |
| M3 증거원 미연결 시 `SHORTAGE_COUNT` 기존 승인 경로 | **잔여 위험으로 기록.** 설계된 동작이며 승인 범위 밖(승인 요청 3번). 운영 전환 전 WMS 호출부가 `evidence: CountEvidenceStore.source`를 반드시 전달하고 `SHORTAGE_COUNT`를 증빙 필수로 전환해야 한다. 현재 `app/`에는 이 배선이 없다. `count_evidence` 표가 없는 DB에서는 기존 경로로 동작한다. |
| L1 소비 시각이 승인 시각보다 앞설 수 있음 | 수정: 소비 시각 = `max(현재, 승인 시각)`. |
| L3 `cancel`의 행위자 형식 검증 | 수정: 양의 정수 요구. |
| L2 `register`가 보류 범위를 검사하지 않음 | 미반영. 소비 시 `COUNT_VARIANCE`로 막혀 실해 없음. |
| L4 `legacy_use?`의 LIKE 오탐 | 미반영. 항상 차단 방향이라 안전. |
| L5 `lab_seq` 의존 | 기록. P07 이관 시 별도 시퀀스로 교체해야 한다. |
