# MVP-FIX-02 결과서 · M4 검토 지적 반영

2026-12-23 · [작업서](../40-tasks/PRJ-001-MVP-FIX-02.md) · [검토 001](../70-review/chatgpt/PRJ-001-MVP-M4-Review-001.md) · 기준 867fe7a(FIX-01) · 구성: Claude 단독(수정분 재검토 없음)

지식 반영: Wiki 운영지침과 지식 지도를 읽고, 개발현황·지식 지도·로드맵·미결사항·변경 기록을 갱신했다. 엔진(`app/prj001`)과 DDL은 바꾸지 않았다.

## R번호별 처리

| 번호 | 처리 |
|---|---|
| R1 High | 코드 유지. [S5 결과서](PRJ-001-MVP-S5-result.md)와 [미결사항](../wiki/프로젝트관리/미결사항.md)에 알려진 제한으로 기록 |
| R2 Medium | `Wms::ErrorMapper.reclassify(error, action)`을 더하고 `EngineGateway.execute`가 엔진 거절을 분류하기 전에 호출한다. `DESTINATION`은 `PUTAWAY_TASK_CREATE`·`PICK_TASK_CREATE`에서만 그대로 422다. 다른 명령에서는 내부 코드 `STORED_DESTINATION`(`INTERNAL` 목록)으로 바꿔 500 `ENGINE_INVARIANT`로 답하고, 장애 로그(`wms.system_fault`)로 분류한다. 원래 코드는 로그 한 줄에 남는다. 화면·API는 같은 게이트웨이를 지나므로 같은 규칙이다 |
| R3 Medium | PostgreSQL 시험 F2-03: 사용자 모드·`OUTBOUND` 역할로 `OUTBOUND_REGISTER`를 실제 명령 경로로 한 번 등록하고, 새 요청키·같은 지시번호로 다시 등록해 409 `DOCUMENT_CONFLICT`와 5개 표(outbound_order, outbound_line, be_doc_request, work_event, stock_ledger) 행 수 무변경, 불변식 0행을 확인한다. 적치·피킹 직접 삽입 시험(FIX-01)은 유지 |
| R4 Medium | S3-05b와 S4-03b가 코드별 정확한 상태를 단언한다(`ORDER_NO`·`SPLIT`·`HOLD_REASON` 400, 나머지 422) |
| R5 Low | S2-08은 응답 안내의 `업무일 2026-12-15`와 그 요청이 만든 사건의 적용일을, S3-10은 그 요청들이 만든 사건의 적용일을, S4-07은 해제 요청이 만든 사건의 적용일을 확인한다. 기존 기준표(`be_period`) 단언은 그대로 둔다 |
| R6 Low | S2·S3 결과서, S2·S3 작업서 결과란, `미결사항.md`에 정정 문장을 더했다. 과거 작업 일지 항목은 고치지 않고 새 항목을 덧붙였다 |

## 바꾼 파일

- `app/wms/lib/wms/error_mapper.rb`, `app/wms/lib/wms/engine_gateway.rb`
- 시험: `app/wms/test/pg/pg_rails_run.rb`, `app/wms/test/integration/ui/{putaway,outbound,holds}_screen_test.rb`
- 문서: S2·S3 결과서와 작업서, S5 결과서, 이 결과서, 개발현황·미결사항·로드맵·지식 지도·변경 기록, 작업 일지

## 바꾼 단언과 새 시험

- 동작이 바뀐 단언: 없음(`DESTINATION` 422는 지시 생성에서 그대로). S3-05b와 S4-03b는 `< 500`에서 정확한 상태로 **강화**했고 약화한 단언은 없다.
- 새 시험(SQLite): F2-01 적치(`to_location_id=1` → 422 `DESTINATION`, 무변경·입력·키 유지), F2-01 피킹(`to_location_id=2` → 422), F2-02 적치 실행·피킹 실행(저장된 도착 위치를 직접 바꿔 500 `ENGINE_INVARIANT`, `wms.system_fault` 1건·`wms.business_rejection` 0건, 업무 행 무변경).
- 새 시험(PostgreSQL, CI): F2-03.

## 실행 결과

`ruby app/prj001/bin/check.rb --only ex007,invariants,rails,mvp_system` (SE_CACHE_PATH·TEMP·TMP는 `D:\Development\_orch-tmp`) → CHECK PASS.

| 단계 | 결과 |
|---|---|
| ex007 | PASS, 28표 78행 |
| invariants | PASS |
| rails | PASS, 539 runs / 11178 assertions / 0 failures / 0 errors (FIX-01 당시 535건에서 새 시험 4건 증가) |
| mvp_system | PASS, 1 run / 66 assertions |

`ruby -c`로 바꾼 Ruby 파일 6개의 문법을 확인했다.

## NOT_RUN·남은 위험

- PostgreSQL 시험(F2-03 포함)은 이 PC에서 실행하지 못했다. CI PostgreSQL 16 작업이 처음 실행한다. F2-03은 PostgreSQL 마스터(상품 1, 거래처 2)와 사용자 모드 설정이 SQLite와 같다는 가정에 기댄다.
- 정정 문장의 "CI PostgreSQL 16에서 통과"는 작업서 R6의 사용자 확인에 따른 것이며 이 작업에서 CI를 조회하지 않았다.
- SQL 원칙: 업무 SQL을 바꾸지 않아 호출당 조회 범위·반복 집계는 변화가 없다(미측정). 오류 분류만 바뀐다.
- 실제 브라우저 확인은 하지 않았다(`mvp_system`은 기존 시나리오만 통과).
