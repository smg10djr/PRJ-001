---
id: MVP-FIX-02
status: approved
base: 867fe7a3ae5e4e6ae6b13e343399e4f1aa0793d4
---

# MVP-FIX-02 M4 검토 지적 반영

## 승인

2026-12-23 사용자 "네"(M4 검토의 Medium 3건·Low 2건 수정, High 1건은 알려진 제한으로 기록, PR #107에 더함. 병합은 CI 결과를 보고 다시 묻는다). 검토서: [MVP-M4-REVIEW-001](../70-review/chatgpt/PRJ-001-MVP-M4-Review-001.md).

## 요구

- **R2** `DESTINATION`: 사용자가 도착 위치를 입력하는 지시 생성(`PUTAWAY_TASK_CREATE`, `PICK_TASK_CREATE`)에서만 422 `DESTINATION` 으로 답한다. 반입확정, 적치 실행, 피킹 실행 등 저장된 위치를 읽는 경로는 S3 이전처럼 500 `ENGINE_INVARIANT` 이며 장애 로그와 감사 분류도 그에 맞아야 한다. 화면과 API가 같은 규칙을 따른다. 엔진은 바꾸지 않는다.
- **R3** PostgreSQL 시험에서 출고 지시를 실제 명령 경로로 한 번 등록한 뒤 새 요청키·같은 지시번호로 다시 등록해 409 `DOCUMENT_CONFLICT` 와 업무 행 무변경을 확인한다. 적치·피킹의 직접 삽입 시험은 유지한다.
- **R4** 출고·보류의 거절 매핑 보조 시험은 코드별 정확한 상태 코드를 단언한다.
- **R5** E1 시험은 그 요청이 만든 행이나 응답에서 서버 값(업무일 등)을 확인한다.
- **R6** S2·S3 결과서, S2·S3 작업서 결과란, `미결사항.md` 의 "DDL 승인이 필요하다" 설명을 정정한다(FIX-01로 DDL 변경 없이 해결, CI PostgreSQL 16에서 통과).
- **R1** 은 코드를 바꾸지 않는다. S5 결과서와 `미결사항.md` 에 알려진 제한으로 적는다.
- 개발현황의 MVP 행 독립 검토 칸을 검토 결과와 처리 상태로 갱신한다(재검토하지 않은 조치는 "재검토 없음"). 위키 첫 화면·로드맵의 "M4 검토가 남음" 문구를 맞추고 PM-02 자동 구간은 보존한다. 작업 일지와 위키 변경 기록은 새 항목을 덧붙인다.
- 기존 단언을 완화하거나 삭제하지 않는다. 단, R2로 동작이 바뀌는 단언은 새 규칙에 맞추고 보고한다.

## 시험

| ID | 조작 | 기대 |
|---|---|---|
| F2-01 | 지시 생성에 저장·출고 준비가 아닌 도착 위치 | 422 `DESTINATION`, 무변경 |
| F2-02 | 생성 이외 경로의 `DESTINATION` | 500, 코드 `ENGINE_INVARIANT` |
| F2-03 | PostgreSQL 출고 지시번호 중복(실제 경로, CI) | 409 `DOCUMENT_CONFLICT`, 무변경 |

## 허용 파일

- `app/wms/lib/wms/error_mapper.rb`, `app/wms/lib/wms/engine_gateway.rb`, `app/wms/app/controllers/`, `app/wms/test/`
- `docs/50-results/`, `docs/40-tasks/PRJ-001-MVP-S2.md`, `docs/40-tasks/PRJ-001-MVP-S3.md`, `docs/wiki/`
- 이 작업서의 결과란은 주 세션이 쓴다. 검토서는 고치지 않는다.

## 제외

`app/prj001` 전체, DDL, 반입확정 입력 형식, 새 업무 정책.

## 검사

로컬: `check.rb` SQLite 전체와 `mvp_system`. PostgreSQL: CI.

## 결과

**판정: PASS**

- 검토 SHA(reviewedSha): `29ac2329df967982d67c9b587fd8e1190bb646b6`
- 주 세션 전체 검사: `check.rb` 23단계 PASS, `rails` 539 runs / 0 failures, `mvp_system` 1 run / 0 failures.
- R2~R6 반영, R1은 알려진 제한으로 기록. `500 미만` 단언 2곳을 정확한 상태 코드 확인으로 바꿨다.
- 구현 Claude, 1차 검증 Claude. 이 수정분은 다른 모델의 재검토를 받지 않았다.
- NOT_RUN: PostgreSQL(F2-03)은 PR의 CI에서 실행한다. 실제 브라우저 수동 확인 없음.
