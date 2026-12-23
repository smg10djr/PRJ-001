# MVP-UNIFY-01 결과: 반입확정 결과 JSON 형식 통일

[작업서](../40-tasks/PRJ-001-MVP-UNIFY-01.md) · [독립 검토](../70-review/chatgpt/PRJ-001-MVP-UNIFY-01-Review-001.md) · 2026-12-23

## 바뀐 것

- 새 반입 화면의 반입확정이 API·AI 제안 확정과 같은 `lines` 형식으로 엔진을 부른다. 제품 코드는 `inbound_controller.rb` 한 곳이다. API 응답, `app/prj001`, DDL은 그대로다.
- 같은 실행자가 같은 요청키·내용을 화면과 API 어느 쪽에서 다시 보내도 최초 결과를 받는다(M4 R1 해소).
- 화면에서 없는 검수 번호는 404 `NOT_FOUND` 대신 422 `BASIS`다(API와 같음).
- 브라우저 인수 시험은 EX-007 STEP 04의 줄 1개 결과를 펼쳐 기존 대조기에 넘긴다. 대조기와 기준 데이터는 그대로다.

## 검사

`8028521`에서 `check.rb` SQLite 23단계 PASS(`rails` 572 runs, `mvp_system` 1 run), PostgreSQL 5단계 PASS(로컬 18.1). SKIP 없음.

## 남은 것

- 변경 전 화면이 한 줄 형식으로 저장한 요청키를 다시 보내면 `REQUEST_CONFLICT`다(이중 반영 없음).
- 사람의 실제 브라우저 확인은 하지 않았다.
