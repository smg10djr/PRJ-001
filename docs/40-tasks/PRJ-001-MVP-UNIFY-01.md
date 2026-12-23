---
id: MVP-UNIFY-01
status: approved
base: 444d621aeba748aa00e5f95b92e5a1ed1513a626
---

# MVP-UNIFY-01 반입확정 결과 JSON 형식 통일

## 승인

2026-12-23 사용자 "Api 결과 json 모양 통일 해주세요". plan(화면을 `lines` 형식으로 변경, L-05 기대값 변경, 인수 시험의 변환 추가, PR 생성)을 보여 준 뒤 "진행하고 pr 병합까지 해주세요".

## 배경

반입확정(`RECEIPT_CONFIRM`)은 `/api/v1/receipts` 와 AI 제안 확정이 `lines` 형식으로, 새 반입 화면만 한 줄 형식(`flat: true`)으로 엔진을 부른다. 저장되는 결과 JSON이 달라(`{receipt_id, lines:[...]}` 와 `{receipt_id, receipt_line_id, event_id}`) 같은 요청키를 두 경로에서 쓰면 `REQUEST_CONFLICT` 가 난다(M4 R1).

## 요구

- 반입 화면의 반입확정은 `lines` 배열(줄 1개)로 엔진에 보낸다. 다른 단계·화면(출고, 적치)의 한 줄 형식은 바꾸지 않는다.
- API 응답 형식, `app/prj001`, DDL은 바꾸지 않는다.
- L-05(`known_limits_screen_test.rb`)의 기대값을 "409 `REQUEST_CONFLICT`" 에서 "최초 결과로 성공(303), `REPLAY_ALLOWED` 감사, 이중 반영 없음" 으로 바꾼다. 승인된 동작 변경이다.
- 브라우저 인수 시험(`app/wms/test/system/ex007_browser_test.rb`)은 엔진 대조기(`app/prj001/test/reconcile.rb`)와 기준 데이터를 고치지 않는다. 대조기는 STEP 04 결과 최상위의 `event_id`, `receipt_line_id` 를 읽으므로, 인수 시험 쪽에 **줄이 정확히 1개인 반입확정 결과만** 펼쳐 넘기는 변환을 둔다. 변환 전에 저장된 결과가 `lines` 형식(줄 1개, 최상위에 `event_id` 없음)임을 단언한다. 다른 단계의 결과와 28개 표의 비교는 그대로다. 주석의 설명도 사실에 맞춘다.
- 그 밖의 기존 시험이 이 변경으로 실패하면, 동작 변경에 따른 것인지 확인해 보고한다. 단언을 삭제하거나 완화하지 않는다.

## 시험

| ID | 조작 | 기대 |
|---|---|---|
| U-01 | 화면에서 반입확정 90 | 저장 결과의 최상위 키와 `lines` 원소의 키가 API 확정 결과와 같다. 보유 90, 원장 1행 |
| U-02 | API(`lines`)로 확정 후 같은 키·내용을 화면에서 전송 (L-05), 화면에서 확정 후 같은 키·내용을 API로 전송 | 양쪽 모두 최초 결과(API는 200과 같은 JSON), 원장 1행, 보유 90, 업무 테이블 무변경 |
| U-03 | 같은 요청키에 다른 확정 수량을 화면에서 전송 | 409 `REQUEST_CONFLICT`, 무변경, 입력·요청키 유지 |
| U-04 | 브라우저 인수 시험 `mvp_system` | STEP 01~20 일치, 28표 78행 |

## 허용 파일

- `app/wms/app/controllers/ui/inbound_controller.rb`
- `app/wms/test/`
- `docs/50-results/`, `docs/70-review/`, `docs/wiki/`
- 이 작업서의 결과란은 주 세션이 쓴다.

작업자는 컨트롤러 1개와 `app/wms/test/` 만 고친다.

## 검사

- 필수: `ruby app/prj001/bin/check.rb --only ex007,invariants,a7,precision,reservation,daily,recheck,p06,rails,mvp_system,auth,sv01,sv02,sv03,sv05,sv06,pilot01,auto_count_evidence_list_test,auto_pilot_02_replay_test,auto_pilot_03_unreserve_test,auto_pilot_06_unreserve_conflict_test,auto_test04_full_release_test,auto_test05_sequential_release_test`
- 선택: PostgreSQL 5단계(`pg_engine,pg_rails,sv03_pg,sv05_pg,sv06_pg`). 주 세션이 임시 클러스터로 실행한다.

## 알려진 한계

변경 전 화면이 한 줄 형식으로 저장한 요청키를 변경 후 다시 보내면 `REQUEST_CONFLICT` 다(이중 반영 없음). 시연 DB를 다시 만들면 해당되지 않는다.

## 결과

**판정: PASS**

- 검토 SHA(reviewedSha): `80285215e60d4b152a9363fde1145eb1f0267362` (구성: Claude 구현·1차 검증, Codex 읽기 전용 검토)
- U-01~U-04 PASS. 주 세션 직접 검사: `check.rb` SQLite 23단계 PASS(`rails` 572 runs / 0 failures, `mvp_system` 1 run), PostgreSQL 5단계 PASS(로컬 18.1 임시 클러스터). SKIP 없음.
- plan에 없던 동작 변화: 화면에서 없는 검수 번호의 응답이 404 `NOT_FOUND`에서 API와 같은 422 `BASIS`로 바뀌었다. 유지하기로 하고 U-05 시험으로 고정했다.
- 수정 1회. [검토](../70-review/chatgpt/PRJ-001-MVP-UNIFY-01-Review-001.md)
