# PRJ-001-P06-B-02 SC 결과 · SHORTAGE_COUNT·MISSING 저장 증빙 필수화

2026-12-17 · 기준 main `2ab2278` · [작업서](../40-tasks/PRJ-001-P06-B-02-SC.md) · [ADR-DEV-011](../30-decisions/ADR-DEV-011-Count-Required.md) · [ADR-DEV-010](../30-decisions/ADR-DEV-010-Count-Evidence.md) · [독립 검토](../70-review/chatgpt/PRJ-001-P06-B-02-Review-001.md)

승인 범위: SHORTAGE_COUNT·MISSING 증빙 필수화, 비영속 성공 경로 금지, 레거시 승인 우회 제거, 시험 데이터 준비 변경. 제외 범위(DDL·트리거·A7 7개 표·시나리오 YAML·approved.json·AUTH-01·P09-02·PostgreSQL)는 변경하지 않았다. 수정 파일은 아래 표가 전부다.

## 변경 전후

| 항목 | 변경 전 | 변경 후 |
|---|---|---|
| SHORTAGE_COUNT, 증빙 조회 미연결·미등록 번호 | `approval` 콜백이 양의 정수를 주면 성공(레거시 분기) | `EVIDENCE_REQUIRED`, 변경 0 |
| 비영속 응답(`persistent` 거짓) | 목적 검사와 `consume!`을 건너뛰고 성공 | `EVIDENCE_REQUIRED` |
| `persistent: true`만 신뢰 | 저장 행 없이도 통과 후 `consume!`에서만 실패 | 같은 트랜잭션의 `count_evidence` 행과 전체 내용이 같을 때만 통과 |
| 조회 콜백 예외 | 예외가 그대로 전파 | `EVIDENCE_REQUIRED`. DB 오류(SQLite BUSY 등)는 그대로 전파해 같은 키 재시도 유지 |
| MISSING | 비영속이면 목적·불량 잔량 대조·소비 생략, `CHECK_ACTION`만 기록 | 위와 동일한 검증, 불량 잔량(`book_milli`) 대조와 `consume!` 무조건 수행 |
| 재전송·멱등 | 명령 조회가 증빙 검증보다 먼저 | 변경 없음 |

## 변경 파일

| 파일 | 내용 |
|---|---|
| `app/prj001/lib/business_engine.rb` | `Executor#stored_count_evidence(purpose)` 추가. 콜백 응답이 `persistent==true`·목적 일치이고 `CountEvidenceStore.lookup`(DB 원본)과 같아야 한다. |
| `app/prj001/lib/restrictions.rb` | `resolve_count`의 승인자만 확인하는 else 분기 제거. `verify_count_evidence`는 `stored_count_evidence` 사용, `consume!` 무조건 수행. |
| `app/prj001/lib/outbound_changes.rb` | `verify_missing_evidence`도 같은 방식. `persistent` 조건 두 곳 제거. |
| `app/prj001/bin/p06.rb` | 각 묶음을 `-rbundler/setup`으로 실행. 변경 전 main에서도 `test_changed_plan`(`File.stub`)이 실패하던 기존 결함이다. |
| `app/prj001/test/count_evidence_test.rb` | 신규 7건(SC-01a/b/c, SC-02, SC-03, ME-01, ME-02). |
| `app/prj001/test/outbound_policy_test.rb` | `count_stock`과 EX8-12A~E, `test_ex8_04b_all_failed`를 저장 증빙으로 전환. |
| `app/prj001/test/p06_test.rb` | `test_02`, `missing_setup`(test_09~10)을 저장 증빙으로 전환. 신규 test_14~16. |

DB 테이블·DDL·시나리오·`approved.json` 변경 없음. 시험 기대값과 거절 사유는 유지했고 삭제·건너뜀은 없다.

## 변경 전 재현 (구현 전 `count_evidence_test.rb`, 24건 중 실패 3·오류 1)

- `test_sc01a`: 미등록 번호에 승인 콜백만 연결하면 **성공**해 거절이 일어나지 않음(BusinessEngine::Error 기대, 미발생).
- `test_sc01b`: 저장 행의 비영속 복사본으로 **성공**.
- `test_me01`: 조회 콜백 예외가 `RuntimeError`로 전파(EVIDENCE_REQUIRED 기대).
- `test_sc01c`: 시험 픽스처 오류(FK)로 에러, 시험을 고친 뒤 구현 후 통과.

## 인수 시험 결과

| ID | 시험 | 결과 |
|---|---|---|
| SC-01a | `test_sc01a_shortage_count_needs_a_wired_registered_number` (미연결·미등록·둘 다·빈 응답·조회 예외) | 통과 |
| SC-01b | `test_sc01b_…forged_or_unusable_evidence` (비영속, 저장 행 없는 persistent, 목적·승인자·상태 위조, 미승인, 취소, 승인자 불일치) | 통과 |
| SC-01c | `test_sc01c_…scope_and_position_checks` (화주·LOT·위치 불일치, 원장 기준 불일치) | 통과 |
| SC-02a | `test_shortage_count_consumes_against_parent_event_for_all_outcomes` (기존, 차이 0·손실 10·부모 사건 1회 소비) | 통과 |
| SC-02b | `test_sc02_valid_evidence_does_not_override_range_rejection` (0·9·21은 `COUNT_VARIANCE`, 증빙 `APPROVED` 유지) + 기존 `ex8_11d` | 통과 |
| SC-03a | `test_sc03_resend_replays_…`: 재전송은 콜백 없이 기존 결과, 다른 내용 `REQUEST_CONFLICT`, 권한 없음 `DENIED`, 결과 누락 `INCOMPLETE` | 통과 |
| SC-03b | `p06_test#test_14`(동시 소비), `#test_15`(취소와 소비 경쟁), `#test_16`(취소 선행) | 통과 |
| SC-03c | `test_forced_failure_shortage_count`, `test_ex8_03b_loss`(원장 기록 직전 강제 실패, 재시도 1회 성공) | 통과 |
| SC-04 | 위 SC-03a의 재전송·권한·결과 누락 | 통과(과거 레거시 형식 명령을 만든 시험은 없음, 미검증) |
| ME-01 | `test_me01_…`, `ex8_12a`, `ex8_12b` | 통과 |
| ME-02 | `test_me02_…`, `ex8_12d` 두 건 | 통과 |
| ME-03 | `ex8_12c`(출하 보존), `ex8_12e`·`forced_failure…`(롤백), `p06_test#test_09~13`(동시·취소 경합) | 통과 |

## 전체 실행 (`ruby bin/check.rb`, 종료 코드 0)

| 단계 | 건수 | 단언 | 실패/오류/건너뜀 |
|---|---|---|---|
| ex007 | 28표·78행 유지 | | 통과 |
| invariants | STEP 00~20 | | 통과 |
| a7 | 150 (이전 143, +7) | 2,139 | 0/0/0 |
| precision | 5 | 184 | 0/0/0 |
| reservation | 7 | 62 | 0/0/0 |
| daily | 9 | 35 | 0/0/0 |
| recheck | 7 | 83 | 0/0/0 |
| p06 | 16 (이전 13, +3) | 404 | 0/0/0 |
| rails | 46 | 183 | 0/0/0 |

엔진 실행 수는 184에서 194, Rails 포함 230에서 240이다. `ruby bin/p06.rb`는 6개 묶음 통과(`PASS P06 SQLite (6 groups)`).

## 독립 코드 리뷰와 조치

별도 에이전트가 변경 전체를 검토했다. 차단 결함은 없었다. 지적 1건(`ex8_12b`에서 0.001 경계 단언 누락)은 `4.001`·`3.999` 요청 거절 단언을 추가해 해소했다. `qty` 형식 검사와 승인자 정수 검사는 저장 행으로는 도달할 수 없는 방어 코드로 남겼다.

## 미해결·미검증

- [labs/review_p06/counterexamples_test.rb](../../app/labs/review_p06/counterexamples_test.rb)는 과거 임의 번호 19를 써서 오류 2건이 난다. `check.rb` 대상이 아닌 격리 예제라 수정하지 않았다.
- 기존 DB의 미종결 보류와 과거 번호 사전 점검 절차, 소급 발급 금지의 운영 절차는 시험하지 않았다. 과거 레거시 성공 명령의 재전송만 코드 순서로 확인했다.
- `ev==stored` 비교는 서버 조회 콜백이 `CountEvidenceStore.source`일 때만 의미가 있다. 실제 서비스 권한(AUTH-01)과 WMS 호출부 연결은 없다. P06-B-02 전체는 부분 완료다.
- PostgreSQL 두 세션·잠금은 P07, SQLite 결과이며 PostgreSQL 판정이 아니다.
