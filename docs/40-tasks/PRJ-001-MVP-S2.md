---
project: PRJ-001
id: MVP-S2
status: approved
date: 2026-12-23
decision: ADR-DEV-024
base: 801bc42dab0fd437c37078ad69c41461b892b631
---
# MVP-S2 작업서 · 적치 화면

[MVP 작업서](PRJ-001-MVP.md) · [ADR-DEV-024](../30-decisions/ADR-DEV-024-MVP-Scope.md) · [엔진 연결 규칙](../../app/wms/CLAUDE.md)

**승인:** 2026-12-23 사용자가 MVP-S2~S5 plan과 결정 1~7을 승인했다. S2~S5 보류는 이 승인으로 해제됐다.

## 목표

브라우저에서 적치지시를 만들고 분할 적치를 실행한다(EX-007 STEP 06~08).

## 요구

- 화면 `/ui/putaway`. 고정 경로 두 개로 `PUTAWAY_TASK_CREATE`, `PUTAWAY_EXECUTE`를 호출한다. 요청 파라미터로 명령을 고르지 않는다.
- S1 반입 화면(`Ui::InboundController`, `CommandFormComponent`)의 방식을 재사용한다: 서버가 요청키 발급, 실패 시 같은 키 유지, `Wms::EngineGateway` 직접 호출, 사유 표시, 이전 결과의 번호 자동 채움, 칸 옆 번호 안내, `STOCK_READ` 가 있을 때만 현황 표.
- 지시 화면의 담당자 번호는 입력 칸이며 기본값은 로그인 사용자 번호다(결정 2). `authorize`, `business_day`, `approval` 은 서버만 만든다(E1).
- 새 역할 `PUTAWAY` = `PUTAWAY_TASK_CREATE`, `PUTAWAY_EXECUTE`. 시연 묶음의 작업자·관리자에 넣고 조회 묶음은 그대로 둔다(결정 1). 기존 역할은 바꾸지 않는다.
- 적치 화면으로 가는 메뉴 링크와 `menu_finder` 항목을 기존 화면과 같은 방식으로 더한다. 실행 안내서에 S2 절차와 시연 DB 재생성 필요를 적는다.
- Ruby 3.4 시험 수정(결정 6): `git show 2c650bc -- app/wms/test` 의 두 파일 단언 변경을 현재 코드에 맞게 적용한다. 그 밖의 기존 단언은 완화하거나 삭제하지 않는다. 별도 커밋으로 남긴다.

## 시험

EX-007 STEP 01~05 (S1 시험과 같은 입력) 뒤에 실행한다. 수량 = 입고 대기 구획 / 저장 구획 / 가용 / 적치 완료.

| ID | 조작 | 기대 |
|---|---|---|
| S2-01 | 적치지시 90 (출발 구획 1, 도착 위치 2) | 재고 무변경, 작업 1건, 원장 행 증가 없음 |
| S2-02 | 적치 실행 60 | 30 / 60 / 60 / 60 |
| S2-03 | 적치 실행 30 | 0 / 90 / 90 / 90, 작업 완료 |
| S2-04 | 입고량 90 초과 지시 / 지시량 초과 실행 | `RECEIPT_LIMIT` / `TASK_LIMIT` 사유 표시, 업무 행 무변경, 입력·키 유지 |
| S2-05 | 조회 사용자(demo-viewer)가 두 명령 실행 | 403 `DENIED`, 감사 행 채널 `UI` |
| S2-06 | 로그인 없이 접근 | 로그인으로 이동 |
| S2-07 | 같은 키·같은 내용 재전송 / 같은 키·다른 내용 | 업무 행 무변경 + `REPLAY_ALLOWED` / 409 `REQUEST_CONFLICT` |
| S2-08 | 서버 소유 키(`authorize`, `business_day`)를 폼에 넣음 | 엔진에 전달 안 됨 |
| S2-09 | 시연 시드 뒤 묶음 권한 | 작업자·관리자에 `PUTAWAY` 있음, 조회에 없음 |

S2-01~04 뒤 `v_invariant_errors` 등 불변식 뷰는 0행이다.

## 허용 파일

- `app/wms/lib/wms/`: `roles.rb`, `engine_gateway.rb`, `demo.rb`, `error_mapper.rb`, `master_hints.rb`, `menu_finder.rb`, 신규 `*_status_query.rb`
- `app/wms/app/controllers/ui/`, `app/wms/app/views/`, `app/wms/app/components/`, `app/wms/config/routes.rb`, `app/wms/test/`
- `docs/40-tasks/PRJ-001-MVP.md`, `docs/40-tasks/PRJ-001-MVP-Demo-Guide.md`, `docs/50-results/PRJ-001-MVP-S2-result.md`
- 이 작업서의 결과란은 주 세션이 쓴다.

## 제외

`app/prj001/lib`·`config`·`db`, DDL, 트리거, HTTP API, LLM 제안 도구, 취소·부족·복귀, 반출·보류(S3·S4), PostgreSQL.

## 검사

`ruby app/prj001/bin/check.rb --only ex007,invariants,a7,precision,reservation,daily,recheck,p06,rails,auth,sv01,sv02,sv03,sv05,sv06,pilot01,auto_count_evidence_list_test,auto_pilot_02_replay_test,auto_pilot_03_unreserve_test,auto_pilot_06_unreserve_conflict_test,auto_test04_full_release_test,auto_test05_sequential_release_test`

PostgreSQL 묶음은 NOT_RUN. 기준 SHA에서 `rails` 는 498건 중 2건 실패(Ruby 3.4)였다.

## 저장소 종료 규칙 (결정 7)

결과서·작업서·시험·코드는 로컬 커밋한다. 작업 일지, 위키, PM-03 현황, 진행표, 푸시, PR, 병합, 독립 검토(M4)는 이번 실행에서 하지 않는다.

## 결과

**판정: PASS** — 구성: Claude 단독(교차 검토 아님)

- 검토 SHA(reviewedSha): `8a3ab723e6dbc22dd66a4e84ee3d1b55fbda2774`
- 주 세션 전체 검사: `check.rb` 22단계 PASS, `rails` 507 runs / 10351 assertions / 0 failures.
- S2-01~09 PASS. 수정 중 더한 S2-10(지시번호 중복 → 409 `DOCUMENT_CONFLICT`) PASS.
- 범위 밖 변경 없음. 기존 단언은 새 역할·메뉴에 맞춘 기대값 갱신과 Ruby 3.4 단언 2건만 바뀌었다.
- 수정 1회: F1(적치 지시번호 중복이 500 `DB_ERROR`) 해결, F2(S2-04 무변경 단언 보강) 해결.
- NOT_RUN: PostgreSQL 묶음, 실제 브라우저 확인.
- 정정(MVP-FIX-01·02, 2026-12-23): 아래 "PostgreSQL에서 500, DDL 승인 필요"는 틀린 설명이다. DDL 변경 없이 자동 제약 이름을 `DOCUMENT_CONSTRAINTS`에 넣어 409 `DOCUMENT_CONFLICT`로 풀었고 CI PostgreSQL 16에서 통과했다([MVP-FIX-01](PRJ-001-MVP-FIX-01.md)).
- 남은 위험: PostgreSQL에서는 적치 지시번호 중복이 여전히 500이다(해당 유일 제약에 이름이 없어 DDL 승인이 필요하다). 현황 표는 최근 20건만 보인다. 시연 DB는 다시 만들어야 한다.
- 기준 이동: 검사 시점의 `origin/main`은 `f4d7f65`로 문서 13개만 바뀌었고 이 작업의 파일과 겹치지 않는다. 재배치하지 않았다.
