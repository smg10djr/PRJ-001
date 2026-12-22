---
id: MVP-S5
status: approved
base: 143b556a0294c16e8d706d7a2260ebbc65c0e46b
---

# MVP-S5 인수 시험 (브라우저로 EX-007)

## 승인

2026-12-23 사용자 "1~7을 승인 ... 작업을 진행해주세요". 기준은 S4 최종 커밋(`orch/MVP-S4`)이다. 푸시와 병합은 하지 않는다.

## 목표

실제 브라우저(headless Chrome)로 EX-007 STEP 01~20 을 화면에서 처리하고 결과가 기준 데이터와 같은지 확인한다.

## 요구

- `app/wms/test/system` 에 Capybara + Selenium 시스템 시험을 둔다. 모든 업무 명령은 화면의 폼 입력과 버튼으로 실행한다. 엔진·게이트웨이를 직접 호출해 상태를 만들지 않는다(계정·기준정보 준비는 기존 시험 지원 코드를 쓴다).
- 판정은 `app/prj001/test/reconcile.rb` 의 `compare_step`(단계마다)과 `compare_tables`(마지막)를 그대로 불러 쓴다. 비교기와 기대 데이터를 바꾸거나 복제해 완화하지 않는다.
- 시험 코드가 폼의 숨은 요청키를 `EX007-nn` 으로 바꿔 넣는다(결정 4). 제품 코드는 요청키 발급 방식을 바꾸지 않는다. 결과 JSON 열은 DB에서 읽은 값과 비교하므로 검증력이 약하다는 점을 결과서에 적는다.
- 반입예정 화면에 선택 칸 '공급처'(`source_party_id`)를 더한다(결정 3). 28표 일치에 필요한 값이 화면에 더 없으면, 엔진 문서가 이미 받는 값에 한해 선택 칸을 더할 수 있고 결과서에 칸마다 이유를 적는다. 엔진·DDL 변경이 필요하면 BLOCKED 로 보고한다.
- `Gemfile` 의 test 그룹에 `capybara`, `selenium-webdriver` 를 더한다(결정 5). 로컬에는 이미 설치돼 있으므로 `bundle install --local` 로 잠금 파일을 갱신한다. 브라우저 드라이버는 Selenium Manager 가 내려받을 수 있으며 캐시는 `SE_CACHE_PATH` 환경변수를 따른다. 저장소 파일에 이 PC의 경로를 쓰지 않는다.
- `harness.yml` 에 `mvp_system` 묶음(`app/wms`, `ruby bin/rails test test/system`)을 더한다. `bin/rails test` 는 `test/system` 을 돌리지 않는다. 편집 훅이 일반 편집마다 브라우저를 띄우지 않게 `watch` 는 `app/wms/test/system/` 만 둔다.
- CI에서 브라우저 준비가 필요할 때만 `.github/workflows/check.yml` 을 고친다. CI는 이번에 실행하지 않으므로 NOT_RUN 이다.
- 시험 DB는 기존 시험과 같이 폐기용이며 시험이 반복 실행돼도 통과해야 한다.
- 실행 안내서와 `PRJ-001-MVP.md` 에 인수 시험 실행 방법과 S5 결과를 적는다.

## 시험

| ID | 조작 | 기대 |
|---|---|---|
| S5-01 | STEP 01~20 을 화면으로 처리 | 단계마다(00~20) `compare_step` 의 수량 19개 일치 |
| S5-02 | STEP 20 뒤 `compare_tables` | 28표 78행 일치, 사건 11, 원장 14 |

## 허용 파일

- `app/wms/lib/wms/`: `roles.rb`, `engine_gateway.rb`, `demo.rb`, `error_mapper.rb`, `master_hints.rb`, `menu_finder.rb`, `*_status_query.rb`
- `app/wms/app/controllers/ui/`, `app/wms/app/views/`, `app/wms/app/components/`, `app/wms/config/routes.rb`, `app/wms/test/`
- `app/wms/Gemfile`, `app/wms/Gemfile.lock`, `harness.yml`, `.github/workflows/check.yml`
- `docs/40-tasks/PRJ-001-MVP.md`, `docs/40-tasks/PRJ-001-MVP-Demo-Guide.md`, `docs/50-results/PRJ-001-MVP-S5-result.md`
- 이 작업서의 결과란은 주 세션이 쓴다.

## 제외

`app/prj001/lib`·`config`·`db`·`test`·`docs`, DDL, 트리거, HTTP API, LLM 제안 도구, PostgreSQL, 새 업무 정책.

## 검사

`ruby app/prj001/bin/check.rb --only ex007,invariants,a7,precision,reservation,daily,recheck,p06,rails,auth,sv01,sv02,sv03,sv05,sv06,pilot01,auto_count_evidence_list_test,auto_pilot_02_replay_test,auto_pilot_03_unreserve_test,auto_pilot_06_unreserve_conflict_test,auto_test04_full_release_test,auto_test05_sequential_release_test,mvp_system`

PostgreSQL 묶음과 CI는 NOT_RUN.

## 저장소 종료 규칙 (결정 7)

결과서·작업서·시험·코드는 로컬 커밋한다. 작업 일지, 위키, PM-03 현황, 진행표, 푸시, PR, 병합, 독립 검토(M4)는 이번 실행에서 하지 않는다.

## 결과

**판정: PASS** — 구성: Claude 단독(교차 검토 아님)

- 검토 SHA(reviewedSha): `d36465a76963dfed752aca2ec5c0210f695f8ad9`
- 주 세션 전체 검사: `check.rb` 23단계 PASS, `rails` 528 runs / 11038 assertions / 0 failures, `mvp_system` 1 run / 66 assertions / 0 failures.
- S5-01 STEP 00~20 단계별 수량 일치, S5-02 28표 78행·사건 11·원장 14 일치(한 시험 메서드).
- 범위 밖 변경 없음. 수정 0회.
- 동작 변경: 반입확정 화면이 엔진에 `lines` 배열 대신 한 줄 형식으로 보낸다. `/api/v1/receipts` 는 그대로라 같은 명령의 결과 JSON 모양이 다르다.
- 기존 시험 변경 1건: `inbound_screen_test` S1-02 의 안내 문구 정규식에 `.*` 를 넣었다(안내에 "사건"이 앞에 붙음). 반입 번호 확인은 유지.
- 시험 전용 보정: 현재 Chrome 이 거절하는 Capybara 3.40 의 초기화 호출 한 가지만 무시한다.
- 검증력 제한: 요청키는 시험이 `EX007-nn` 으로 바꿔 넣고, 결과 JSON 열은 DB에서 읽은 값과 비교한다.
- NOT_RUN: PostgreSQL 묶음, CI(`check.yml` 은 고치지 않았고 `mvp_system` 은 러너의 Chrome 에 기댄다), 다른 브라우저.
