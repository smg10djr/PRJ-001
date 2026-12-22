---
name: counterexample-review
description: PRJ-001 구현(커밋, PR, 단계 P0x)을 독립 검토하면서 반례를 격리된 app/labs에서 실행하고 Critical/High/Medium/Low로 분류할 때 사용한다. 업무 소스·설계서·DDL은 고치지 않는다.
---
# 반례 검토 (격리 실행)

## 1. 기준 고정

- 검토 대상 커밋 SHA를 적는다. 최신 main을 받은 뒤 시작한다.
- 기준선 실행: `cd app/prj001 && ruby bin/check.rb`. 기존 반례 묶음(`app/labs/review_*/counterexamples_test.rb`)도 다시 실행한다. 이 시험들은 **당시 관찰된 동작**을 단언하므로, 실패는 동작이 바뀌었다는 뜻이다(수정됐을 수 있다).
- 결과 파일을 덮어쓰는 `bin/a7.rb`, `bin/crosswalk.rb`는 실행하지 않는다. 필요하면 `git archive <sha> | tar -x -C /tmp/<dir>` 사본에서 실행한다.

## 2. 반례 작성: `app/labs/review_<대상>/`

- `README.md`: 파일별 내용과 실행 명령 표.
- `counterexamples_test.rb`: `require_relative "../../prj001/test/full_setup"`, `include FullSetup`, `setup = boot_lab`. 메모리 SQLite만 쓴다. 영구 테이블이 필요하면 `lab_` 접두어.
- 시험 이름 규칙:
  - `cx_*`: 문제 동작을 **관찰된 그대로** 단언한다. 고쳐지면 실패한다.
  - `ok_*`: 엔진이 올바르게 막는 공격. 거절 사유와 `snapshot` 무변경을 단언한다.
  - `fixed_*`: 이전 지적이 이제 막히는지 확인한다.
- 각 반례 위에 주석으로 번호(CX-nn), 재현 순서, 기대 동작, 관찰 동작, 근거 파일 경로를 적는다.
- 반례마다 원장·현재량 불변식(`v_invariant_errors` 등)이 깨졌는지 확인한다. 깨졌다면 Critical 후보다.
- 재고를 바꾸는 반례는 **테이블별 변경 전후 데이터 추적표**를 README나 보고서에 남긴다. 업무 단계마다 `STOCK_SLICE`(보유·할당), `STOCK_COMMITMENT`(잔량·상태), `STOCK_HOLD`, `STOCK_LEDGER`(추가 행의 `ON_HAND_DELTA`·`COMMITMENT_DELTA`), `COMMAND_RECEIPT`·`WORK_EVENT` 행 수, 가용량을 적고 기대값과 실제값을 나란히 둔다. 거절된 단계는 전 표 무변경(`snapshot`)을 보인다. 점검 관점: 음수·초과 예약·중복 요청·원장=현재량·해제 후 가용량 복원·이동 수량 보존·보류 재고 출고 제한·부분 처리·롤백·재처리·감사 추적. 동시성은 SQLite로 판정하지 않는다.

## 3. 분류

|등급|기준 (실행으로 확인한 것만 해당 등급, 코드 분석만이면 "예상" 표시)|
|---|---|
|Critical|원장·현재량·확보 불일치, 중복 반영, 데이터 손실, 교차 화주·상품 연결, 실패 후 부분 커밋|
|High|업무가 영구히 막힘, 승인 정책 위반이 실행됨, 복구 수단 없는 상태|
|Medium|우회 가능한 업무 오류, 이력·추적 누락, 경계 조건 오류|
|Low|문서·명명·사소한 불편, 이월 과제|

- 정책이 없어서 판단할 수 없는 항목은 등급과 별도로 "사용자 정책 결정 필요"로 묶는다. 정책을 만들어 내지 않는다.
- SQLite 결과로 PostgreSQL 잠금·성능을 판정하지 않는다. 해당 항목은 P07·P08로 넘긴다.

## 4. 마무리

- 반례 묶음은 `bin/check.rb`에 넣지 않는다(관찰된 문제를 단언하므로). 문제가 고쳐지면 기대 동작으로 바꿔 정규 시험으로 옮기라고 README에 적는다.
- 보고서는 `review-report` 스킬 형식으로 `docs/70-review/claude/`에 쓴다. 작업 일지에 요약한다.
