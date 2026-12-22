---
id: MVP-S4
status: approved
base: cd83324f33d9c736997fa4a6bb1292102b6d9619
---

# MVP-S4 보류 화면

## 승인

2026-12-23 사용자 "1~7을 승인 ... 작업을 진행해주세요". 기준은 S3 최종 커밋(`orch/MVP-S3`)이다. 푸시와 병합은 하지 않는다.

## 목표

브라우저에서 재고를 보류하고 해제한다(EX-007 STEP 16, 20).

## 요구

- 화면 `/ui/holds`. 고정 경로 두 개로 `STOCK_HOLD`, `RELEASE_HOLD` 를 호출한다. 요청 파라미터로 명령을 고르지 않는다.
- S1~S3 화면의 방식을 재사용한다: 서버가 요청키 발급, 실패 시 같은 키 유지, `Wms::EngineGateway` 호출, 사유 표시, 이전 결과의 번호 자동 채움, 칸 옆 번호 안내, `STOCK_READ` 가 있을 때만 현황 표(구획, 열린 보류). `authorize`, `business_day`, `approval` 은 서버만 만든다(E1).
- 보류 사유는 입력 칸이며 기본값은 `RECALL_REVIEW` 다. `PICK_SHORTAGE` 는 엔진이 거절한다(`RESERVED_REASON`). 화면이 사유 목록을 새로 정하지 않는다.
- 새 역할 `HOLDER` = `STOCK_HOLD`, `RELEASE_HOLD`. 시연 묶음의 작업자·관리자에 넣고 조회 묶음은 그대로 둔다(결정 1). 기존 역할은 바꾸지 않는다.
- 엔진의 보류·해제 거절 코드(`HOLD_REASON`, `RESERVED_REASON`, `FREE_QTY`, `AVAILABLE`, `ALREADY_RELEASED`, `COUNT_REQUIRED`, `RELEASE_DATE` 와 없는 번호 등)가 500으로 떨어지지 않게 매핑한다.
- 메뉴 링크와 `menu_finder` 항목을 기존 화면과 같은 방식으로 더한다. 실행 안내서에 S4 절차와 시연 DB 재생성 필요를 적는다.
- 기존 시험의 단언은 새 역할·메뉴에 따른 기대값 갱신 말고는 완화하거나 삭제하지 않는다.

## 시험

EX-007 STEP 01~15 를 화면으로 처리한 뒤(저장 구획 보유 40, 할당 30, 가용 10) 실행한다.

| ID | 조작 | 기대 |
|---|---|---|
| S4-01 | 저장 구획 보류 5 | 가용 10→5, 보유·할당 무변경, 원장 행 증가 0 |
| S4-02 | 보류 해제 | 가용 10, 보유·할당 무변경, 원장 행 증가 0 |
| S4-03 | 가용 초과 보류 / 이중 해제 / 사유 `PICK_SHORTAGE` / 없는 구획·보류 번호 | 사유 표시와 거절(500 아님), 업무 행 무변경, 입력·키 유지 |
| S4-04 | 조회 사용자가 두 명령 실행 | 403 `DENIED`, 감사 행 1건씩(채널 `UI`), 업무 행 무변경 |
| S4-05 | 로그인 없이 접근 | 로그인으로 이동 |
| S4-06 | 같은 키·같은 내용 재전송 / 같은 키·다른 내용 | 업무 행 무변경 + `REPLAY_ALLOWED` / 409 `REQUEST_CONFLICT` |
| S4-07 | 서버 소유 키를 폼에 넣음 | 엔진에 전달 안 됨 |
| S4-08 | 시연 시드 뒤 묶음 권한과 메뉴 | 작업자·관리자에 `HOLDER` 있음, 조회에 없음 |

S4-01~03 뒤 `v_invariant_errors` 등 불변식 뷰는 0행이다.

## 허용 파일

- `app/wms/lib/wms/`: `roles.rb`, `engine_gateway.rb`, `demo.rb`, `error_mapper.rb`, `master_hints.rb`, `menu_finder.rb`, 신규 `*_status_query.rb`
- `app/wms/app/controllers/ui/`, `app/wms/app/views/`, `app/wms/app/components/`, `app/wms/config/routes.rb`, `app/wms/test/`
- `docs/40-tasks/PRJ-001-MVP.md`, `docs/40-tasks/PRJ-001-MVP-Demo-Guide.md`, `docs/50-results/PRJ-001-MVP-S4-result.md`
- 이 작업서의 결과란은 주 세션이 쓴다.

## 제외

`app/prj001/lib`·`config`·`db`, DDL, 트리거, HTTP API, LLM 제안 도구, 부족 보류의 해소(실사), 취소·해제 명령, PostgreSQL.

엔진·DDL 변경이나 새 업무 정책이 필요하면 구현하지 말고 BLOCKED 로 보고한다.

## 검사

`ruby app/prj001/bin/check.rb --only ex007,invariants,a7,precision,reservation,daily,recheck,p06,rails,auth,sv01,sv02,sv03,sv05,sv06,pilot01,auto_count_evidence_list_test,auto_pilot_02_replay_test,auto_pilot_03_unreserve_test,auto_pilot_06_unreserve_conflict_test,auto_test04_full_release_test,auto_test05_sequential_release_test`

PostgreSQL 묶음은 NOT_RUN.

## 저장소 종료 규칙 (결정 7)

결과서·작업서·시험·코드는 로컬 커밋한다. 작업 일지, 위키, PM-03 현황, 진행표, 푸시, PR, 병합, 독립 검토(M4)는 이번 실행에서 하지 않는다.

## 결과

**판정: PASS** — 구성: Claude 단독(교차 검토 아님)

- 검토 SHA(reviewedSha): `b5adf44d03b5753a1248040530fddbe50e680d58`
- 주 세션 전체 검사: `check.rb` 22단계 PASS, `rails` 528 runs / 11038 assertions / 0 failures.
- S4-01~08 PASS. 보조 시험 S4-03b PASS.
- 범위 밖 변경 없음. 기존 단언은 새 역할·메뉴에 맞춘 기대값 갱신만 있다. 수정 0회.
- 참고(비차단): `engine_gateway.rb`의 S4 진입점 두 줄과 주석의 들여쓰기가 주변과 다르다.
- NOT_RUN: PostgreSQL 묶음, 실제 브라우저 확인.
- 확인하지 못한 것: 부족 보류의 해제 거절(`COUNT_REQUIRED`), `HOLD_LOCATION`, `RELEASE_DATE` 는 매핑과 문구만 있고 화면 시험이 없다.
- 남은 위험: 현황 표는 20건만 보인다. 시연 DB는 다시 만들어야 한다.
