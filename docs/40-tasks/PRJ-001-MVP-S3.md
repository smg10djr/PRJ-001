---
id: MVP-S3
status: approved
base: 125061700df1b6d104a87578324fd2286c2b5318
---

# MVP-S3 출고 화면

## 승인

2026-12-23 사용자 "1~7을 승인 ... 작업을 진행해주세요". 기준은 S2 최종 커밋(`orch/MVP-S2`)이다. 푸시와 병합은 하지 않는다.

## 목표

브라우저에서 출고 지시, 예약, 할당, 피킹지시·실행, 검수, 출고 확정을 처리한다(EX-007 STEP 09~15, 17~19).

## 요구

- 화면은 `/ui/outbound` 아래에 둔다(한 화면이든 여러 화면이든 된다). 명령마다 고정 경로를 쓴다. 요청 파라미터로 명령을 고르지 않는다.
- 호출 명령: `OUTBOUND_REGISTER`, `STOCK_RESERVE`, `STOCK_ALLOCATE`, `PICK_TASK_CREATE`, `PICK_EXECUTE`, `OUTBOUND_CHECK`, `SHIP_CONFIRM`.
- S1·S2 화면(`Ui::InboundController`, `Ui::PutawayController`, `CommandFormComponent`)의 방식을 재사용한다: 서버가 요청키 발급, 실패 시 같은 키 유지, `Wms::EngineGateway` 호출, 사유 표시, 이전 결과의 번호 자동 채움, 칸 옆 번호 안내, `STOCK_READ` 가 있을 때만 현황 표. `authorize`, `business_day`, `approval` 은 서버만 만든다(E1).
- 새 역할 3개(결정 1). `OUTBOUND` = 출고 지시·예약·할당, `PICKER` = 피킹지시·실행, `SHIPPER` = 검수·확정. 시연 묶음의 작업자·관리자에 넣고 조회 묶음은 그대로 둔다. 기존 역할은 바꾸지 않는다.
- 피킹지시의 작업 담당자 번호는 입력 칸이며 기본값은 로그인 사용자 번호다(결정 2).
- 검수 화면은 합격 수량만 받는다. 불합격 수량은 서버가 0으로 넣는다(불합격 처리는 제외 범위다).
- 같은 지시번호의 출고 지시를 새 요청키로 다시 보내면 409 `DOCUMENT_CONFLICT`, 업무 행 무변경이어야 한다. 현재 `ErrorMapper::DOCUMENT_UNIQUE` 에는 `outbound_order` 유일 제약 `(warehouse_id, owner_id, source_system, ext_order_no, split_no)` 가 없어 500이 될 수 있다. 피킹지시 번호 중복도 같은 결과여야 한다. PostgreSQL 쪽은 제약 이름이 없으면 고치지 말고 결과서에 남긴다(DDL 변경 금지).
- 엔진이 내는 거절 코드 가운데 500으로 떨어지는 것이 없게 매핑한다.
- 메뉴 링크와 `menu_finder` 항목을 기존 화면과 같은 방식으로 더한다. 실행 안내서에 S3 절차와 시연 DB 재생성 필요를 적는다.
- 기존 시험의 단언은 새 역할·메뉴에 따른 기대값 갱신 말고는 완화하거나 삭제하지 않는다.

## 시험

EX-007 STEP 01~08 을 화면으로 처리한 뒤(저장 구획 90) 실행한다. 지시 80, 지시번호 `SO1`, 납품처 2, 피킹 출발은 저장 구획, 도착 위치 3.

| ID | 조작 | 기대 |
|---|---|---|
| S3-01 | 출고 지시 80 → 예약 80 → 할당 80 | 가용 10, 할당 80, 보유 90 |
| S3-02 | 피킹지시 80 → 피킹 실행 50 | 저장 구획 40, 출고 대기 50 |
| S3-03 | 검수 50 → 출고 확정 30 | 보유 60, 출고 30 |
| S3-04 | 피킹 30 → 검수 30 → 출고 확정 50 | 보유 10, 출고 80, 작업 완료 |
| S3-05 | 지시량 초과 예약 / 검수 없는 확정 / 지시량 초과 피킹 | 사유 표시와 거절, 업무 행 무변경, 입력·키 유지 |
| S3-06 | 같은 지시번호·같은 피킹지시 번호를 새 키로 재전송 | 409 `DOCUMENT_CONFLICT`, 업무 행 무변경 |
| S3-07 | 조회 사용자가 각 쓰기 명령 실행 | 403 `DENIED`, 감사 행 1건씩(채널 `UI`), 업무 행 무변경 |
| S3-08 | 로그인 없이 접근 | 로그인으로 이동 |
| S3-09 | 같은 키·같은 내용 재전송 / 같은 키·다른 내용 | 업무 행 무변경 + `REPLAY_ALLOWED` / 409 `REQUEST_CONFLICT` |
| S3-10 | 서버 소유 키를 폼에 넣음 | 엔진에 전달 안 됨 |
| S3-11 | 시연 시드 뒤 묶음 권한과 메뉴 | 작업자·관리자에 새 역할 3개 있음, 조회에 없음 |

S3-01~05 뒤 `v_invariant_errors` 등 불변식 뷰는 0행이다.

## 허용 파일

- `app/wms/lib/wms/`: `roles.rb`, `engine_gateway.rb`, `demo.rb`, `error_mapper.rb`, `master_hints.rb`, `menu_finder.rb`, 신규 `*_status_query.rb`
- `app/wms/app/controllers/ui/`, `app/wms/app/views/`, `app/wms/app/components/`, `app/wms/config/routes.rb`, `app/wms/test/`
- `docs/40-tasks/PRJ-001-MVP.md`, `docs/40-tasks/PRJ-001-MVP-Demo-Guide.md`, `docs/50-results/PRJ-001-MVP-S3-result.md`
- 이 작업서의 결과란은 주 세션이 쓴다.

## 제외

`app/prj001/lib`·`config`·`db`, DDL, 트리거, HTTP API, LLM 제안 도구, 취소, 예약·할당 해제, 피킹 부족·복귀, 검수 불합격 처리, 보류(S4), PostgreSQL.

엔진·DDL 변경이나 새 업무 정책이 필요하면 구현하지 말고 BLOCKED 로 보고한다.

## 검사

`ruby app/prj001/bin/check.rb --only ex007,invariants,a7,precision,reservation,daily,recheck,p06,rails,auth,sv01,sv02,sv03,sv05,sv06,pilot01,auto_count_evidence_list_test,auto_pilot_02_replay_test,auto_pilot_03_unreserve_test,auto_pilot_06_unreserve_conflict_test,auto_test04_full_release_test,auto_test05_sequential_release_test`

PostgreSQL 묶음은 NOT_RUN.

## 저장소 종료 규칙 (결정 7)

결과서·작업서·시험·코드는 로컬 커밋한다. 작업 일지, 위키, PM-03 현황, 진행표, 푸시, PR, 병합, 독립 검토(M4)는 이번 실행에서 하지 않는다.

## 결과

**판정: PASS** — 구성: Claude 단독(교차 검토 아님)

- 검토 SHA(reviewedSha): `9da3e0070d64b218673a96ec6489fe47a6f9ad8f`
- 주 세션 전체 검사: `check.rb` 22단계 PASS, `rails` 519 runs / 10772 assertions / 0 failures.
- S3-01~11 PASS. 보조 시험 S3-05b(출고 경로 거절이 500이 아님) PASS.
- 범위 밖 변경 없음. 기존 단언은 새 역할·메뉴에 맞춘 기대값 갱신만 있다. 수정 0회.
- 동작 변경: 거절 코드 `DESTINATION` 응답이 500에서 422로 바뀌었고 S2 적치 화면에도 적용된다.
- NOT_RUN: PostgreSQL 묶음, 실제 브라우저 확인.
- 정정(MVP-FIX-01·02, 2026-12-23): 아래 "PostgreSQL에서 500, DDL 승인 필요"는 틀린 설명이다. DDL 변경 없이 자동 제약 이름을 `DOCUMENT_CONSTRAINTS`에 넣어 409 `DOCUMENT_CONFLICT`로 풀었고 CI PostgreSQL 16에서 통과했다([MVP-FIX-01](PRJ-001-MVP-FIX-01.md)). 위 "동작 변경"은 M4 검토 R2로 좁혔다: `DESTINATION`은 지시 생성(`PUTAWAY_TASK_CREATE`, `PICK_TASK_CREATE`)에서만 422이고, 저장된 위치를 읽는 경로(반입확정, 적치·피킹 실행)에서는 이전처럼 500 `ENGINE_INVARIANT`이다([MVP-FIX-02](PRJ-001-MVP-FIX-02.md)).
- 남은 위험: PostgreSQL에서는 출고 지시번호·피킹지시 번호 중복이 500이다(유일 제약에 이름이 없어 DDL 승인이 필요하다). 현황 표는 최근 20건만 보인다. 시연 DB는 다시 만들어야 한다.
