---
id: MVP-LIM-01
status: approved
base: e61fc3e8d45712b9363d9a8defdcb8871a31898c
---

# MVP-LIM-01 알려진 제한 시험 보강

## 승인

2026-12-23 사용자 "남아 있는 제한 작업을 순차적으로 처리해주세요". plan(시험 L-01~L-05, 반입확정은 제품 코드 유지)을 보여 준 뒤 "지금 부터 자리 없습니다. 저대신 판단해서 할수 있으면 전부 해주세요". 푸시·병합은 하지 않는다.

## 요구

- 화면 시험이 없는 보류 거절 코드 `HOLD_LOCATION`, `COUNT_REQUIRED`, `RELEASE_DATE` 를 `/ui/holds` 요청으로 재현하는 통합 시험을 더한다. 합성 예외(`BusinessEngine::Error.new`)로 대신하지 않고 엔진이 실제로 거절하게 만든다.
- 반입확정 재전송의 현재 동작을 시험으로 고정한다. 제품 동작은 바꾸지 않는다.
- 각 시험은 상태 코드, 오류 코드, 업무 테이블 무변경(감사 `auth_audit` 제외)을 확인한다. 거절은 입력값과 요청키가 화면에 유지되는지도 확인한다.
- 시험 데이터는 기존 시험 보조 코드와 화면·엔진의 실제 명령으로 만든다. 어떤 항목이 제품 코드, `app/prj001`, DDL을 바꿔야만 재현되면 그 항목은 고치지 말고 이유와 함께 BLOCKED로 보고하고 나머지는 끝낸다. 표를 직접 고쳐 만든 상태(SQL UPDATE/INSERT)를 써야 한다면 시험에 그 이유를 적고 보고한다.

## 시험

| ID | 조작 | 기대 |
|---|---|---|
| L-01 | EX-007 STEP 01~15 뒤, 저장 구획이 아닌 곳(출고 대기 20)의 재고에 보류 5 | 422 `HOLD_LOCATION`, 무변경, 입력·요청키 유지 |
| L-02 | 부족 보류(`PICK_SHORTAGE`, 시험 코드가 엔진 명령으로 준비)를 화면에서 해제 | 422 `COUNT_REQUIRED`, 보류 유지, 무변경 |
| L-03 | 보류일보다 이른 적용일(업무일)로 해제 | 422 `RELEASE_DATE`, 무변경 |
| L-04 | 새 화면(한 줄 형식)에서 반입확정 90 후 같은 요청키·같은 내용 재전송 | 재전송도 성공 응답, 감사 `REPLAY_ALLOWED`, 원장에 반입 1행, 보유 90, 무변경 |
| L-05 | `/api/v1/receipts` 의 `lines` 형식으로 90 확정 후 같은 요청키로 화면(한 줄 형식) 전송 | 409 `REQUEST_CONFLICT`, 원장에 반입 1행, 보유 90, 무변경 |

L-05의 409는 알려진 제한(M4 R1)이다. 이중 반영이 없다는 것이 이 시험의 목적이다. API와 화면이 같은 요청키를 공유할 수 없어(채널·사용자 범위 등) 재현되지 않으면, 실제로 `lines` 형식이 저장되는 경로를 찾아 쓰고 방법을 보고한다. 기대와 다른 동작이 관측되면 기대값을 바꾸지 말고 관측값을 보고한다.

## 허용 파일

- `app/wms/test/`
- `docs/50-results/`, `docs/wiki/`, `docs/70-review/`
- 이 작업서의 결과란은 주 세션이 쓴다.

작업자는 `app/wms/test/` 만 고친다. 문서는 주 세션의 검토 뒤 별도 지시가 있을 때 고친다.

## 제외

`app/wms/test/` 밖의 코드 전부(`app/prj001`, `app/wms/app`, `app/wms/lib`, `app/wms/db`), DDL, 화면과 API의 결과 JSON 모양 통일, 사람의 실제 화면 확인. 기존 단언의 삭제·완화.

## 검사

- 필수(로컬): `ruby app/prj001/bin/check.rb --only ex007,invariants,a7,precision,reservation,daily,recheck,p06,rails,mvp_system,auth,sv01,sv02,sv03,sv05,sv06,pilot01,auto_count_evidence_list_test,auto_pilot_02_replay_test,auto_pilot_03_unreserve_test,auto_pilot_06_unreserve_conflict_test,auto_test04_full_release_test,auto_test05_sequential_release_test`
- 선택: PostgreSQL(`pg_*`, `sv0*_pg`). 푸시하지 않으므로 NOT_RUN.

## 결과

**판정: PASS**

- 검토 SHA(reviewedSha): `dc7656a6a844082d7e4fafb4938e48253a43c6c8` (구성: Claude 구현·1차 검증, Codex 읽기 전용 재검토)
- L-01~L-05 PASS. `known_limits_screen_test.rb`.
- 주 세션 직접 검사: `check.rb` SQLite 23단계 PASS(`rails` 562 runs / 0 failures, `mvp_system` 1 run), PostgreSQL 5단계 PASS(`pg_rails` 23 runs, F2-03 포함). PostgreSQL은 로컬 18.1 임시 클러스터(CI는 16). SKIP 없음.
- L-03은 적용일만 앞당기면 `PERIOD_MISMATCH` 가 먼저라, 서버 업무일을 2026-12-14로 두고 그날의 업무기간 행을 만들어 재현한다. 적용일은 화면 기본값과 구별할 수 없다.
- L-02의 부족 보류는 화면이 없어 엔진 `PICK_SHORTAGE` Action으로 만든다. 표를 SQL로 고친 곳은 없다.
- 작업 중 범위 추가: M4 수정분 재검토에서 나온 시험 보강 4건(PostgreSQL F2-03 행 값 비교, 출고 S3-10 문서 업무일, 거절 화면 입력 보존, 재전송 화면)을 사용자의 부재 중 위임("저대신 판단해서 할수 있으면 전부")에 따라 주 세션 판단으로 반영했다. 모두 `app/wms/test/` 안이다.
- 수정 2회(fix-1: F1~F4, fix-2: G1~G3). Codex가 마지막 diff에서 잔여 3건 해결, 새 지적 없음으로 확인. [검토](../70-review/chatgpt/PRJ-001-MVP-LIM-01-Review-001.md)
- 검사 중 `origin/main` 이 `9bae749` 까지 움직였다. rebase·병합하지 않았다.
