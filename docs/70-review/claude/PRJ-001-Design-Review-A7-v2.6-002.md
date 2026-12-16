---
project: PRJ-001
id: REVIEW-CLAUDE-002
status: review
date: 2026-12-16
baseline_commit: 28aee55
previous: PRJ-001-Design-Review-A7-v2.6
---
# PRJ-001 2차 설계·소스 검토 — A7 V2.6 실행본 (app/prj001), BE-007, ChatGPT 재검토서

- 기준 커밋: `28aee55` (main)
- 1차 검토: [[PRJ-001-Design-Review-A7-v2.6]] (기준 `23af255`)
- 대상: `AGENTS.md`, `CLAUDE.md`, `docs/00-Development-Guide.md`, `docs/40-tasks/PRJ-001-Prototype-Progress.md`, `docs/40-tasks/PRJ-001-BE-007.md`, `docs/70-review/claude/`, `docs/70-review/chatgpt/`, `app/prj001/` 전체(97개 파일)
- 원칙: 기존 소스·설계서는 수정하지 않았다. 실행은 저장소 밖의 임시 사본에서만 했다(`bin/a7.rb`가 `results/`를 다시 쓰기 때문).

---

## 0. 요약

**1차 Critical C-1(실행 근거 없음)은 해결되었다.** `app/prj001`에서 자동 테스트 74건·검증 514개, EX-007 20단계, 28개 표 78행이 SQLite로 재현된다. 설계서, DDL, Ruby 소스의 원장 구조(`ON_HAND_DELTA`, `COMMITMENT_DELTA`)도 일치한다.

**남은 핵심 위험은 두 가지이고, 둘 다 SQLite로는 드러나지 않는다.**

1. **C-3(거래마다 이력 전체 합산)은 해결되지 않았고 범위가 1차 판단보다 넓다.** 반출확정의 검산이 출고장 구획의 원장 전체와 그 구획에 있던 모든 과거 확보 행을 합산한다. 출고장 이력이 0 → 20만 → 100만 → 300만 행으로 늘 때 반출확정 1건이 10.0 → 23.1 → 64.0 → 162.8ms로 선형 증가했다(SQLite 메모리 DB 실측). ChatGPT 재검토서와 BE-007은 이 범위를 `business_engine.rb` 일부로만 보았다.
2. **Oracle 19c에서는 아직 한 번도 실행되지 않았다.** 동시성 테스트는 0건이다. G1(Rails → Oracle EX-007)조차 통과하지 않은 상태에서 BE-007이 잠금 재설계를 먼저 다루는 순서는 바꾸는 것이 좋다.

| 구분 | 건수 |
|---|---:|
| 1차 24건 중 해결 | 1 (C-1) |
| 부분 해결 | 7 (H-2, H-4, M-3, M-4, M-5, M-7, L-1) |
| 미해결 | 13 |
| 기존 판단 정정 | 3 (H-1, L-2, M-2 성격 조정) |
| 신규 발견 | 9 (N-1 ~ N-9) |

**개발 방향에 대한 결론**: Prototype V1.0 우선 방침에 동의한다. 다만 "지금 반드시"와 "나중에"를 다음처럼 나눈다.

| 지금 (Prototype V1.0 안에서) | 나중 (G3 이후 또는 확장 단계) |
|---|---|
| ① Oracle 19c에서 EX-007 20단계 1회 실행 (G1) | 파티션·보존 (H-7), ERP Outbox (H-8) |
| ② 실시간 검산을 증감 기준으로 교체 (C-3, SQLite로도 검증 가능) | 시퀀스 CACHE 크기 결정 (H-6) |
| ③ 최소 취소·예약해제·할당해제 정책 (H-3, 가이드 §5.1과 T13) | 반입확정 헤더 묶음 (M-1) |
| ④ Oracle 다중 세션 CON 시험 (G2) | K 잠금 축소 (부하 측정 후) |
| ⑤ 업무일 잠금 개선은 ①④에서 실측한 뒤 결정 (C-2) | YAML 시나리오 구조 재설계 (M-5) |

---

## 1. 검증 방법과 구분

| 구분 | 실행 내용 | 결과 |
|---|---|---|
| **SQLite (실행)** | `bundle exec ruby bin/a7.rb` | `PASS: 20 steps, 21 x 19 quantities, 28 tables, 78 rows` |
| **SQLite (실행)** | `bundle exec ruby test/a7_test.rb --seed 1234` + 무작위 시드 3회 | 4회 모두 `74 runs, 514 assertions, 0 failures, 0 errors, 0 skips` |
| **문서 재생 (실행)** | `test/replay.rb` | `PASS 28 tables / 78 rows` (문서 표끼리 대조, 엔진 실행 아님) |
| **SQLite (실행)** | `bin/crosswalk.rb`, `bin/ex001.rb`, `bin/be005.rb` | 모두 PASS |
| **SQLite (실행, 신규 실험)** | 명령별 엔진 SQL 수 측정 (`cost.rb steps`) | 아래 §5 |
| **SQLite (실행, 신규 실험)** | 출고장 구획 이력 증가에 따른 반출확정 비용 (`cost.rb hist N`) | 아래 C-3 |
| **소스 확인 (실행)** | `activerecord-oracle_enhanced-adapter` 8.0.0 / 8.1.4 gem 소스에서 잠금 SQL 생성 경로 확인 (`oracle_lock.rb`) | 아래 N-6 |
| **Oracle 19c** | 미실행 | **미확인.** 이 환경에는 Oracle이 없다 |
| **동시성 (다중 세션)** | 미실행 | **미확인.** 저장소 테스트에도 다중 세션 시험이 0건이다(`grep Thread/fork` 결과 없음). SQLite에서 `lock`은 `FOR UPDATE`를 만들지 않는다 |

실험 스크립트: 프로젝트 파일 `reviews/002/cost.rb`, `reviews/002/oracle_lock.rb` (실행 코드라 `docs/`에는 넣지 않았다).

---

## 2. 1차 검토 24건 재평가

판정: **해결** / **부분 해결** / **미해결** / **정정**(1차 판단을 고침)

| ID | 1차 요지 | 판정 | 근거 (기준 28aee55) |
|---|---|---|---|
| C-1 | A7 실행 근거가 저장소에 없음 | **해결** | `app/prj001` 97개 파일. 74건/514개, 20단계 재현(§1). 1차 판단은 `23af255` 기준으로 사실이었고, ChatGPT의 "조합 불일치의 증거이지 A7 배포본의 실패가 아니다"라는 정리에 동의한다 |
| C-2 | 업무일 행 전역 잠금 | **미해결** | `lib/business_engine.rb:125` `BePeriod.lock.find_by!`가 K 잠금(126행)보다 먼저다. BE-007은 개선안만 있고 구현·실측은 없다 |
| C-3 | 거래마다 이력 전체 합산 | **미해결 + 범위 확대** | §3 C-3 참조. 원장뿐 아니라 확보·보류 이력도 합산한다 |
| H-1 | 예약이 LOT 무시 | **정정 → 설계 갭** | 현행 `OUTBOUND_LINE`(`db/01_schema.sql`)과 `OUTBOUND_REGISTER` 입력에 LOT가 없어 지정 LOT 주문을 표현할 수 없다. 따라서 "과다 약속" 반례는 현재 코드에서 재현되지 않는다. ERD V2.3의 `REQUIRED_LOT_ID`와 DDL이 다르다는 불일치만 남는다. Prototype에서는 "지정 LOT 미지원"을 명시하면 충분하다 |
| H-2 | 보류 모델·경합 | **부분 해결** | `lib/restrictions.rb:36-48`이 구획 행을 잠그고 `FREE_QTY`, `AVAILABLE`, `HOLD_DRIFT`를 검사한다. 할당(`check_allocate`)도 같은 구획을 잠그고 보류를 차감한다. 서비스 수준의 경합 방어는 생겼다. DB 제약(할당+보류 ≤ 보유)과 `STOCK_STATUS` 대 `STOCK_HOLD` 사용 기준은 여전히 없다. Oracle 경합 시험(CON-007)은 미실행 |
| H-3 | 부족·취소·역분개 없음 | **미해결** | `lib/plan.rb:4-19`의 FLOWS는 8개(STOCK_HOLD, RELEASE_HOLD, SHIP_CONFIRM, PICK_EXECUTE, RECEIPT_CONFIRM, PUTAWAY_EXECUTE, STOCK_RESERVE, STOCK_ALLOCATE)다. UNRESERVE, DEALLOCATE, 작업 취소, 피킹 복귀가 없다. 반례: 할당 80 → 피킹 70 후 나머지 10을 처리할 수단이 없어 작업상세는 영구 `IN_PROGRESS`, C1 잔량 10은 영구 할당으로 남는다 |
| H-4 | 원장 무결성의 서비스 의존 | **부분 해결** | `apply_stock_change`(`business_engine.rb:252-268`)가 사건 유형별 부호(`RIGHTS_ONLY`, `DUAL_DELTA`, `MOVEMENT_ONLY`)와 NULL-safe 구획 일치(`CLAIM_SLICE`)를 강제한다. 1차 반례 X3·X5·X6은 엔진 경로로는 막힌다. 하지만 DB는 여전히 원장 UPDATE·DELETE와 임의 `EVENT_TYPE`을 허용한다 |
| H-5 | NULL 유일성의 SQLite/Oracle 차이 | **미해결** | DDL 변경 없음. Oracle 미실측 |
| H-6 | 시퀀스 NOCACHE | **미해결** | `db/02_lab.sql:2` 그대로. 운영 결정은 실측 후라는 ChatGPT 의견에 동의 |
| H-7 | 파티션·보존 없음 | **미해결 (지금은 보류해도 됨)** | Prototype 범위 밖. G3 전에 결정 |
| H-8 | ERP 증분 추출 누락 | **미해결 (지금은 보류해도 됨)** | 가이드 DP-14가 Outbox 별도 설계를 명시. ERP 연계 전 필수 |
| M-1 | 반입확정 헤더가 상세마다 생성 | **미해결** | `business_engine.rb:236-241` `create_receipt` + `line_no: 1` |
| M-2 | 통합원장 Grain | **판단 유지** | 현행 유지에 동의. 테이블 수 감소가 아니라 원자적 귀속이 근거라는 점만 문서에 남기면 된다 |
| M-3 | 승인 상태 체계 | **부분 해결** | `ADR-DEV-001`과 가이드로 방향은 정리됐다. 그러나 `adopted`, `active`, `verified-local`, `review` 등 `Guide.md`에 없는 상태값이 늘었다 |
| M-4 | ERD 대비 DDL 범위 | **부분 해결** | `app/prj001/db/07_documents.sql`, `10_shipping.sql`에 반입·반출 DDL이 생겼고, `uk_inspection_active`도 있다. 대신 `db003/A7-v2.6/01_schema.sql`(설계 원본)과 `db/01_schema.sql`(실행본)이 갈라졌다(N-3) |
| M-5 | 공통 엔진 추상화 과다 | **부분 해결 / 판단 유지** | 타입 있는 바인딩 컴파일러(`lib/plan.rb`)가 생겨 실수 방지는 좋아졌다. 하지만 YAML은 여전히 코드가 결정하는 사본이다(§6) |
| M-6 | Oracle 미색인 FK | **미해결** | `receipt_line(inspection_id)`, `custody_movement(arrival_line_id)`, `stock_slice(location_id)`, `stock_slice(lot_id)` 인덱스 없음. 앞의 둘은 매 반입확정 검사(`check_receipt`, `dock_balance`)에서 합산 대상이다 |
| M-7 | Oracle 실행 경로 | **부분 해결** | README에 SQL*Plus 순서와 `rails runner` 절차가 생겼다. Gemfile에 Oracle 어댑터가 없고 실행 기록도 없다 |
| M-8 | K 제어행 선생성 | **미해결** | `business_engine.rb:126` `find_by!` 그대로. 생성 책임 미정 |
| L-1 | RESULT_DATA 1000자 | **부분 해결** | 전표 요청 `be_doc_request.result_data`는 CLOB. `COMMAND_RECEIPT.RESULT_DATA`는 여전히 `VARCHAR2(1000)` |
| L-2 | 같은 source, 다른 request_key는 오류 | **정정** | ChatGPT 의견(권한·의미상 동등성 검증 없이 성공 처리하지 않음)이 더 안전하다. 오류는 유지하되, 오류 응답에 기존 사건 ID를 담아 클라이언트가 조회할 수 있게 하는 정도로 충분하다 |
| L-3 | EVENT_TYPE 미제약 | **미해결** | DDL CHECK 없음. 진단 SQL(`db/14_event_checks.sql`)에만 목록이 있다 |
| L-4 | 구획 식별 속성 UPDATE 허용 | **미해결** | |
| L-5 | 코드값 CHECK | **부분 해결** | `custody_movement`에 ACCEPT↔확정상세 CHECK가 생겼다. `move_type`, `inspection.status` 값 목록은 없다 |

---

## 3. 미해결 핵심 항목 상세

### C-3 (Critical 유지). 실시간 검산이 이력 전체를 합산한다 — 범위가 더 넓다

- **현재 소스** (모두 커밋 전, 대상 행 잠금 상태에서 실행):

| 위치 | 합산 대상 | 증가 요인 |
|---|---|---|
| `lib/business_engine.rb:384` | 대상 구획의 원장 `ON_HAND_DELTA` 전체 | 입고장·보관장 구획의 누적 수불 |
| `lib/shipping.rb:106` | **출고장 구획**의 원장 전체 | 모든 피킹·출고가 지나가는 허브 구획 |
| `lib/shipping.rb:107`, `lib/task_actions.rb:201` | 그 구획에 있었던 **모든 확보 행**의 `OPEN_QTY` | 확보는 "잔량 0행 유지"라 주문 수만큼 계속 늘어난다 |
| `lib/business_engine.rb:365`, `shipping.rb:109`, `task_actions.rb:224` | 확보별 이력 | 확보 단위라 대체로 작다(문제 적음) |
| `lib/business_engine.rb:367` | K의 모든 미할당 확보 행 | 상품별 누적 주문 수 |
| `lib/restrictions.rb:157-168` | 그 구획의 **모든 과거 보류** + 보류마다 사건 조회 2회 | 보류 이력 (주석에 "lab check"라고 명시) |

- **SQLite 실측 (`cost.rb hist N`)**: EX-007을 STEP 18까지 실행한 뒤 출고장 구획에 합계 0이 되는 과거 원장 N행과 잔량 0인 과거 PICKED 확보 N/10행을 넣고 STEP 19(반출확정 50)를 실행했다.

| 출고장 과거 원장 | 과거 확보 | 반출확정 1건 | 엔진 SQL 수 |
|---:|---:|---:|---:|
| 0 | 0 | 10.0 ms | 53 |
| 200,000 | 20,000 | 23.1 ms | 52 |
| 1,000,000 | 100,000 | 64.0 ms | 52 |
| 3,000,000 | 300,000 | 162.8 ms | 52 |

SQL 수는 같은데 시간이 이력에 비례한다. Oracle에서는 `IX_LEDGER_SLICE(SLICE_ID, EVENT_ID)`가 `ON_HAND_DELTA`를 포함하지 않아 행마다 테이블 블록을 읽어야 한다. 그래서 더 나빠질 것으로 예상하지만 실측은 아니다. 이 시간 동안 업무일 행과 K 행 잠금을 쥐고 있으므로 C-2와 곱해진다.

- **업무 사례**: 출고장이 센터에 하나라면, 하루 피킹·출고 수만 건이 같은 구획에 쌓인다. 몇 달 뒤 반출확정 한 건이 수백 ms로 늘고, 그동안 같은 날의 모든 재고 거래가 대기한다.
- **개선안**: BE-007 §3의 방향(직전 값 + 이번 사건 증감 = 직후 값)이 맞다. 여기에 위 표의 **확보·보류 합산도 같은 방식으로** 바꾼다. 확보는 "직전 할당량 + 이번 사건의 확보 증감 = 직후 할당량", 보류는 `HELD_QTY` 캐시 또는 활성 보류만 조회(`released_at IS NULL` + 인덱스)로 바꾼다. 전체 대사는 `db/13_full_check.sql`과 `db/14_event_checks.sql`을 배치로 돌리고, 기준점(마감 잔액)을 둔다.
- **Prototype 판단**: **지금 고친다.** SQLite로도 회귀 검증할 수 있고, 업무 규칙과 DDL을 바꾸지 않는다. 고친 뒤에도 74건이 통과하고 `cost.rb hist`의 시간이 이력과 무관해지는지 확인하면 된다.

### C-2 (Critical 유지, 우선순위는 측정 후). 업무일 행 잠금

- **현재**: `business_engine.rb:125`. 모든 재고 명령이 같은 날의 `BE_PERIOD` 한 행을 배타 잠금한다.
- **Prototype 판단**: 기능 정확성에는 문제가 없다. 오히려 지금은 교착을 원천 차단하는 안전장치다. G3 부하 시험 전까지는 유지해도 된다. 고칠 때의 대안은 §4에서 평가한다.

### H-3 (High 유지, 지금 필요). 취소·해제 Action 부재

가이드 §5.1이 "허용된 미처리 취소 및 피킹재고 복귀(정책 확정 후)"를 Prototype 범위에 넣었고, T13이 이를 요구한다. 그런데 엔진에는 확보를 줄이는 경로가 반출확정밖에 없다. 최소 세트로 다음 네 가지를 권한다. 모두 기존 `apply_stock_change` 부호 규칙으로 표현할 수 있어 DDL 변경이 없다.

| Action | 원장 | 용도 |
|---|---|---|
| UNRESERVE | NULL/C0 0/−q | 주문 감량·취소 |
| DEALLOCATE | S/C1 0/−q, NULL/C0 0/+q (또는 C0 없이 해제) | 할당 취소, 피킹 부족 |
| TASK_CANCEL | 원장 없음, `CANCELLED_QTY` 증가 | 남은 작업 종료 |
| PICK_RETURN | STG/C2 −q/−q, S/C1 +q/+q | 피킹재고 복귀 |

역분개(REVERSE)와 반품은 정책이 정해질 때까지 명시적으로 거부한다.

---

## 4. BE-007 동시성 설계 집중 검토

### 4.1 업무일 전역 잠금 개선안 평가

| 안 | 내용 | 평가 |
|---|---|---|
| 현행 | 날짜당 1행 배타 잠금 | 정확하지만 전 센터 직렬화 |
| BE-007 후보 A | 공유 잠금(DBMS_LOCK S 모드) + 마감은 X 모드 | 정확하다. BE-007이 걱정한 "연결 반환 시 해제" 문제는 `DBMS_LOCK.REQUEST(..., release_on_commit => TRUE)`로 트랜잭션 종료 시 자동 해제되므로 해결된다. 단점은 `EXECUTE ON DBMS_LOCK` 권한과 잠금 이름 관리 |
| BE-007 후보 B | 날짜별 N개 제어행 중 상품 키에 대응하는 행 잠금, 마감은 전체 행 잠금 | 정확하다. 단점은 새 테이블, 행 사전 생성, 같은 버킷 충돌, 다상품 명령의 다중 버킷 정렬 |
| **추가 대안 C (권장 검토)** | 새 구조 없이 **이미 잡고 있는 K 행 잠금을 마감 경계로 사용** | 아래 설명 |

**대안 C — K 잠금 기반 마감**

1. 일반 거래: 순서를 **K 잠금 → 업무일 상태 조회(잠금 없는 일반 SELECT)**로 바꾼다. 현재는 125행(업무일)이 126행(K)보다 먼저다.
2. 마감: `UPDATE BE_PERIOD SET STATUS='CLOSING'` 커밋 → `LOCK TABLE STOCK_AVAIL_CTRL IN EXCLUSIVE MODE` → `STATUS='CLOSED'` → 커밋.
3. 정합성 논리: 마감의 테이블 잠금 요청은 K 행을 잡은 진행 중 거래(TM RX)가 끝날 때까지 기다린다. 이후에 오는 거래는 마감 뒤에 줄을 선다. 마감 커밋 뒤에 K를 얻은 거래는 상태 조회에서 CLOSED를 보고 거절된다. 이미 K를 얻은 거래는 마감보다 먼저 커밋한다.
4. BE-007이 제시한 반례("OPEN을 읽은 직후 마감이 끝나고 뒤늦게 반영")는 상태를 **K 잠금 뒤에** 읽기 때문에 성립하지 않는다.
5. 장점: 새 테이블·권한·버킷 매핑이 없다. 재고를 바꾸는 모든 경로가 이미 K를 잠근다(`business_engine.rb:126`, `shipping.rb:9`, `task_actions.rb:9`).
6. 단점: 마감 순간에 전 재고 거래가 잠깐 멈춘다(진행 중 거래가 끝날 때까지). 긴 거래가 있으면 마감도 그만큼 기다린다. K를 잠그지 않는 새 재고 경로가 생기면 규칙이 깨지므로 코드 리뷰 규칙으로 고정해야 한다.
7. 검증: **Oracle 미실측.** CON-003으로 확인한다.

권장 순서: 대안 C와 후보 A를 CON-002·003으로 비교하고, 둘 다 실패할 때만 후보 B(새 테이블)를 검토한다. DP-10(새 테이블 최소화)과도 맞다.

### 4.2 상품별(K) 잠금 범위

K 잠금은 RESERVE의 가용량 판정(K 단위 합계)에 꼭 필요하다. 그러나 가용량을 바꾸지 않는 거래에는 필요하지 않다.

| 명령 | 가용량 영향 | K 잠금 필요성 |
|---|---|---|
| RESERVE, HOLD | 감소 | **필요** (초과 판매 방지) |
| ALLOCATE | 순변화 0이지만 `UNALLOC_RESERVED_QTY` 갱신 | 행 갱신이라 자연히 잠김 |
| RECEIPT | 입고장(비가용) | 불필요. 단 신규 구획 생성 경합은 UK 위반 후 재조회로 처리 |
| PUTAWAY | 증가 | 불필요 (증가는 초과 판매를 만들지 않는다) |
| PICK | 보관장 보유와 할당이 같이 감소, 순변화 0 | 불필요 (구획 행 잠금으로 충분) |
| SHIP | 출고장(비가용) | 불필요 |

인기 상품은 피킹·출고가 같은 K 한 행에서 직렬화되므로, 부하 시험에서 경합이 보이면 이 표대로 줄일 수 있다. **지금은 바꾸지 않는다.** 대안 C(마감 경계)를 채택하면 모든 재고 경로가 K를 잡아야 하므로 둘은 함께 결정해야 한다.

### 4.3 교착과 중복 요청

- 잠금 순서는 소스상 일관된다: (명령 UK) → 업무일 → K(정렬) → 원천 전표 → 구획(ID 정렬) → 확보(ID 정렬) → 검수/작업상세. 교차 순서를 만드는 경로는 찾지 못했다. 다상품 명령은 전표 명령(`pick_task`, `outbound_check`)뿐이고 K를 정렬해서 잠근다.
- **Oracle 특이사항 (BE-007에 추가 필요)**:
  - ORA-00060(교착)은 **문장 하나만** 롤백하고 트랜잭션과 앞서 잡은 잠금은 남긴다. Active Record `transaction` 블록 밖으로 예외가 나가야 전체가 롤백된다. 중간에서 예외를 삼키는 코드를 금지하는 규칙이 필요하다.
  - `lock`의 기본 `FOR UPDATE`는 무기한 대기한다. `lock("FOR UPDATE WAIT 3")`처럼 대기 한도를 주고 ORA-30006을 재시도 가능 오류로 분류한다.
- 중복 요청: `COMMAND_RECEIPT` UK + `WORK_EVENT.SOURCE_KEY` UK 이중 방어는 적절하다. 동시 동일 키는 두 번째 INSERT가 첫 거래 커밋까지 대기한 뒤 ORA-00001 → `rescue RecordNotUnique` → 저장 결과 반환 경로(`business_engine.rb:150-156`)로 처리된다. 논리는 맞고 Oracle 실측(CON-004)만 남았다.

### 4.4 실시간 검산과 대사 배치 분리

BE-007 §3의 표는 방향이 맞다. 보완할 점은 세 가지다.
1. C-3 표의 **확보·보류 합산**까지 대상에 넣는다(현재 BE-007은 보유 중심).
2. 대사 기준점 테이블(마감 잔액)을 언제 만들지 정한다. Prototype에서는 EX-007이 0에서 시작하므로 기준점 없이 대사할 수 있다. 하지만 대사 SQL을 "기준점 + 이후 증감" 형태로 미리 써 두면 나중에 바꿀 필요가 없다.
3. 불일치 발견 시 처리 절차(격리, 알림, 수정 사건)를 "덮어쓰지 않는다"는 원칙과 함께 명시한다. 이 원칙은 BE-007에 이미 있다.

### 4.5 CON-001 ~ 010 평가

| ID | 적절성 | 보완 |
|---|---|---|
| CON-001 동일 상품 동시 예약 | 적절. 핵심 시험 | A 롤백 경우까지 있어 좋다 |
| CON-002 다른 상품 병렬 | 적절 | 개선 전 기준선 측정을 먼저 기록. **같은 K(인기 상품)의 처리량**도 측정 |
| CON-003 마감과 거래 | 적절 | 대안 C 포함. 마감 대기 중 신규 거래의 대기 시간 측정 |
| CON-004 동일 키·응답 유실 | 적절 | **커밋은 됐는데 연결이 끊긴 경우**(결과 불명)를 명시 |
| CON-005 합격량 초과 경쟁 | 적절 | |
| CON-006 신규 구획 경쟁 | 적절 | LOT NULL에서 Oracle과 SQLite 동작이 다르다는 점을 기대값에 명시 |
| CON-007 보류 대 할당 | 적절 | |
| CON-008 다상품 역순 | 적절 | 대상은 전표 명령(`PICK_TASK_CREATE`, `OUTBOUND_CHECK`)뿐임을 명시. 재고 명령은 단일 K |
| CON-009 강제 오류 롤백 | 적절 | SQLite에는 이미 있다(`engine_test.rb` 실패 주입). Oracle 재실행 |
| CON-010 이력 증가 | 적절 | 대상을 **출고장 구획, 과거 확보 행, 보류 이력**까지 넓힌다(§3 C-3) |
| (추가) CON-011 | — | ORA-00060·ORA-30006 처리. 문장 단위 롤백 뒤 전체 롤백·재시도 확인 |
| (추가) CON-012 | — | 피크 부하에서 Rails 커넥션 풀 고갈과 잠금 대기 연쇄 |
| (추가) CON-013 | — | 시퀀스 NOCACHE 경합(H-6) |

---

## 5. 신규 발견 (N-1 ~ N-9)

| ID | 심각도 | 대상 | 내용과 근거 | 권장 |
|---|---|---|---|---|
| N-1 | High | `lib/shipping.rb:106-107`, `lib/task_actions.rb:197-202`, `lib/business_engine.rb:367`, `lib/restrictions.rb:157-168` | C-3의 확장. 출고장 허브 구획, 잔량 0 확보, 보류 이력을 거래마다 합산한다. 실측은 §3 | C-3과 함께 증감 검산으로 교체 |
| N-2 | Medium | `lib/documents.rb` `transact` | 전표 명령(반송 `CUSTODY_RETURN`, 반출검수 등)은 `BE_PERIOD`를 확인하지 않는다(파일 내 `BePeriod` 0회). 미인수 반송은 실물 수량을 바꾸는데 마감 뒤에도 실행된다 | 실물·수량에 영향이 있는 전표는 같은 마감 규칙을 적용 |
| N-3 | Medium | `db003/A7-v2.6/01_schema.sql` 대 `app/prj001/db/01_schema.sql` | 실행본에만 `OUTBOUND_ORDER`, `OUTBOUND_LINE.OUTBOUND_ID/LINE_NO`, `STOCK_COMMITMENT` UK `(COMMITMENT_ID,OUTBOUND_LINE_ID,SLICE_ID)`가 있다. 설계서는 db003을 원본이라 하는데 실제 실행은 db/01을 쓴다 | 하나를 원본으로 정하고 다른 쪽은 생성하거나 삭제 |
| N-4 | Medium | `lib/*.rb` 전체 | `Executor`를 4개 파일에서 다시 열고, 메서드가 `@legs`, `@leg_claims`, `@before`, `@prior` 같은 인스턴스 변수로 암묵적으로 연결된다. 예: `post`는 `@leg_claims`가 있는지에 따라 할당량까지 바꾼다(`business_engine.rb:274-277`). 새 업무를 넣을 때 다른 업무의 동작이 바뀔 위험이 크다 | §6의 구조로 정리. 당장은 업무별 회귀 테스트로 방어 |
| N-5 | Medium | 저장소 테스트 | 다중 세션 동시성 테스트 0건. 가이드 T04·T10과 G2의 핵심인데 SQLite로는 원리상 불가 | Oracle 하네스를 P03의 첫 작업으로 |
| N-6 | Low (잠재) | Oracle 어댑터 | 엔진은 `lock.find`/`lock.find_by!`를 24곳에서 쓴다. 이 호출은 `LIMIT 1`이 붙는다. `oracle_enhanced` 8.0.0·8.1.4는 기본적으로 구 `Oracle` visitor를 써서 `... AND ROWNUM <= :a2 FOR UPDATE`를 만든다(정상). 하지만 `Oracle12` visitor가 선택되면 `Combination of limit and lock is not supported`(ORA-02014 회피용 ArgumentError)로 **모든 재고 명령이 실패**한다(gem 소스 `lib/arel/visitors/oracle12.rb:13`, 재현 `oracle_lock.rb`). 현재 기본값에서는 문제없음 | 잠금 조회를 `lock.where(...).to_a` 형태로 바꾸거나 어댑터 버전 고정·회귀 테스트 |
| N-7 | Low | `lib/documents.rb` | 전표 멱등 테이블 `BE_DOC_REQUEST`와 재고 명령 `COMMAND_RECEIPT`가 따로 있고, 같은 `(WMS, request_key)`를 양쪽에서 쓸 수 있다. 반출지시 헤더에는 `SOURCE_SYSTEM='ERP'`를 고정 기록한다 | 요청키 네임스페이스 규칙 명시 |
| N-8 | Low | `lib/business_engine.rb:40-43` | `Executor.batch`는 항목별로 커밋하고 실패 시 중단한다. 앞 항목은 이미 반영된다(주석에 명시). 호출자가 "일괄 = 원자적"으로 오해할 수 있다 | API 문서에 명시 |
| N-9 | Low | `bin/a7.rb`, `app/prj001/docs/` | 실행기가 커밋된 증적(`results/*.md`, `audit.json`)을 덮어쓴다. `app/prj001/docs/`에 루트 `docs/`의 설계서 사본이 있다(현재는 동일, AGENTS의 "docs에는 문서, app에는 코드" 원칙과 반대 방향) | 출력 경로를 임시 폴더로. 사본은 링크로 대체 |

명령별 엔진 SQL 수 (SQLite, `cost.rb steps`, 엔진 호출 안에서만 집계):

| 명령 | SQL 수 | 명령 | SQL 수 |
|---|---:|---|---:|
| 반입확정 (04) | 43 | 피킹 1차 (13) | 77 |
| 적치 (07) | 42 | 반출확정 1차 (15) | 52 |
| 예약 (10) | 35 | 보류 (16) | 33 |
| 할당 (11) | 48 | 보류 해제 (20) | 39 |

일 100만 건이면 하루 4천만~7천만 문장, 각각이 DB 왕복이다. Prototype에서는 문제가 아니지만 G3 측정의 기준값으로 남겨 둔다.

---

## 6. 공통 업무처리 엔진 검토

**구조 평가**

- `lib/plan.rb`의 `FLOWS`가 업무마다 **입력, Action 순서, 결과 타입을 고정**한다. `compile`은 YAML의 Action 순서가 FLOWS와 정확히 같아야 하고(`steps.map{...}==actions`), 바인딩 타입이 맞아야 통과시킨다.
- 전표 쪽(`lib/documents.rb`)은 더 강하다. YAML의 header와 each가 코드가 생성한 템플릿과 **완전히 같아야** 한다(`p["header"]!=create.call(head)`, `body==p["each"]`).
- 따라서 YAML로 바꿀 수 있는 것은 step id 이름 정도이며, 업무 흐름은 바꿀 수 없다. 여기에 SHA-256 승인 목록(`config/approved.json`, `document_manifest.json`)이 더해져, YAML 한 줄을 바꾸면 해시도 갱신해야 한다.

**판단**

- 안전성 측면의 가치는 있다. 임의 SQL·임의 테이블 쓰기를 원천 차단하고(DP-04), 열 단위 값 출처(`CATALOG`)를 선언한다. 이 부분은 유지할 만하다.
- 재사용성은 아직 증명되지 않았다. Primitive는 `@kind` 분기를 내부에 품고 있다(`scope`, `lock_resources`, `verify`, `apply_stock_change`). 진짜 공통 Primitive는 `apply_stock_change` + `post` + `change_claim` 정도다.
- 과도한 추상화 여부: "YAML 시나리오 기반"이라는 이름에 비해 실질은 **코드 고정 흐름 + 선언적 사본**이다. 이 상태에서 시나리오 등록 UI나 DB 저장 시나리오로 가면 복잡도만 늘어난다.

**권장 (Prototype 범위)**

1. 현 구조를 **지금 바꾸지 않는다.** 74건이 통과하는 자산이고, 가이드 DP-03(최소 공통화)에 따라 두 번째 실제 사례(P11 자동화 물류)에서 재평가하는 것이 맞다.
2. 대신 새 업무(H-3의 UNRESERVE, DEALLOCATE 등)를 추가할 때 **변경된 파일 수와 다른 업무 테스트의 영향**을 기록한다. 이것이 M-5에 대한 측정값이 된다.
3. 확장 단계에서는 "업무 서비스 객체가 leg 목록을 만들고, 공통 커널(`StockPosting.apply`)이 잠금·원장·현재량·검산을 맡는" 구조로 수렴시키는 것을 권한다. YAML은 실제로 조합이 달라지는 업무가 두 개 이상 생길 때 다시 도입한다.

**WMS·ERP 확장성**: 사건 헤더 + 다중 leg 원장, 명령 멱등, 다중 사건 지원은 ERP 재고·회계 연계의 기반으로 충분하다. ERP 연계 전 필수 과제는 Outbox(H-8)와 기준점 대사(C-3)다. 자동화 물류의 다중 leg MOVE(가이드 §8 예시 S1~S4)는 현재 `post`가 2개 leg 고정 가정(`@legs` 구성)이라 그대로는 안 되고, `apply_stock_change`를 N leg로 돌리는 작은 변경이 필요하다.

---

## 7. ChatGPT 재검토서 평가

| 항목 | 평가 |
|---|---|
| C-1 정리 | **동의.** "A8 엔진 + A7 DDL 실패는 조합 불일치"라는 구분이 정확하다. 재현 명령 4종도 실제로 재현된다 |
| C-2 | **동의 + 보완.** 125~126행 지적이 정확하고, "단순 삭제 금지"도 맞다. K 잠금 기반 대안(§4.1 대안 C)이 빠졌다 |
| C-3 | **부분 동의.** 방향은 맞지만 범위가 좁다. 출고장 허브 구획, 확보 0행, 보류 이력 합산(N-1)을 놓쳤다. "전체 스캔 여부 미측정"이라고 했는데, 이력에 선형 비례한다는 것은 SQLite에서 측정된다(§3) |
| H-1 | **결론 동의, 논리 정정.** "L1 50개 요청은 전량 예약 정책이라면 거절"이라고 했지만, 현재 입력에 LOT가 없어 엔진은 L1 요청인지 알 수 없다. 거절이 아니라 **표현 불가**다. "지원 전에는 지정 조건을 명시적으로 차단"이라는 권고는 맞다 |
| H-2 | **동의.** 서비스 검사가 있다는 사실 확인이 정확하다 |
| H-3 | **동의.** "잔여 50 취소는 실재고를 늘리지 않는다"는 구분이 정확하다 |
| H-5, H-6, H-7 | **동의** (실측 후 결정) |
| H-8 | **동의.** 지연 커밋 누락 시험 추가 제안이 좋다 |
| M-4 | **부분 동의.** 실행본 DDL이 생긴 점은 맞다. 하지만 db003과 db/01의 분기(N-3)는 언급하지 않았다 |
| M-5 | **보완.** "측정 후 결정"보다 구체적으로, YAML이 코드로 완전히 결정된다는 사실이 이미 확인된다(§6) |
| M-7 | **동의.** 단독 실행 실패와 Rails runner 전제를 구분한 점이 정확하다 |
| L-2 | **ChatGPT 의견 채택.** 1차 권고를 정정한다 |
| §6 로드맵 순서 | **반대 의견.** BE-007(잠금 재설계)을 EX-008(취소)보다 앞에 두었다. 하지만 ① Oracle에서 기본 실행조차 하지 않았고 ② 취소는 V1.0 범위(T13)다. 순서를 "Oracle EX-007 실행 → C-3 증감 검산 → 최소 취소 → CON 시험 → 잠금 개선"으로 바꾸는 것을 권한다 |
| 누락 | N-2(전표 명령의 마감 미확인), N-3(DDL 원본 분기), N-4(인스턴스 변수 결합), N-6(Oracle visitor 의존), Oracle ORA-00060 문장 단위 롤백 |

"A7 통합원장, STOCK_HOLD, 공통 시나리오 구조는 현행 유지"라는 ChatGPT 결론에는 **Prototype 단계 한정으로 동의**한다.

---

## 8. 설계서·DDL·소스 일치 점검 (28aee55)

| # | 항목 | 결과 |
|---|---|---|
| 1 | 원장 컬럼 (`ON_HAND_DELTA`, `COMMITMENT_DELTA`) | 설계서·db003·db/01·Ruby **일치** |
| 2 | 조회 뷰 `V_STOCK_LEDGER`, `V_STOCK_COMMITMENT_TXN` | **일치**, 엔진이 실제로 사용 |
| 3 | A7-Final이 언급한 파일 (crosswalk, a8_sample, 14_event_checks, test.log) | **모두 존재** |
| 4 | 루트 docs와 app/prj001/docs 설계서 사본 | 현재 **동일** (향후 분기 위험, N-9) |
| 5 | db003 대 db/01 | **불일치** (N-3) |
| 6 | ERD `REQUIRED_LOT_ID` | DDL·소스에 **없음** (H-1) |
| 7 | ERD RECEIPT "묶음" | 소스는 상세당 헤더 1개 (M-1) |
| 8 | 가이드 T01~T13 | T04·T10(동시성) 미실행, T13(취소) 미구현 |
| 9 | CLAUDE.md "C-1 해소" | **사실** (재현 확인) |
| 10 | 테스트 수 74 / 검증 514 / 20단계 / 78행 | **사실** (재현 확인) |

---

## 9. 권장 작업 순서 (Prototype V1.0)

1. **P03-a Oracle 기본 실행**: 독립 스키마에 `db/01, 02, 03_masters, 07, 10, 12` 적용 → `test/oracle_full.rb`로 EX-007 20단계. INVALID 0, 오류 뷰 0행. G1 첫 증적.
2. **P03-b 증감 검산 전환 (C-3, N-1)**: SQLite 74건 회귀 + `cost.rb hist` 시간이 이력과 무관해지는지 확인.
3. **P05 보강 최소 취소 (H-3)**: UNRESERVE, DEALLOCATE, TASK_CANCEL, PICK_RETURN. 역분개·반품은 명시적 거부.
4. **P07 Oracle 다중 세션**: CON-001, 004, 005, 006, 007, 009, 011 우선.
5. **P08 부하 측정 후 결정**: C-2(대안 C/A 비교), K 잠금 범위, H-6 시퀀스, 인덱스(M-6).
6. **G3 이후·확장 단계**: H-7 파티션, H-8 Outbox, M-1 헤더 묶음, M-5 엔진 구조, 지정 LOT.

---

## 부록 A. 재현 명령

```bash
# 저장소 밖 사본에서 실행 (results/ 덮어쓰기 방지)
cp -r app/prj001 /tmp/prj001 && cd /tmp/prj001
bundle install
bundle exec ruby bin/a7.rb                       # PASS: 20 steps, 21 x 19, 28 tables, 78 rows
bundle exec ruby test/a7_test.rb --seed 1234     # 74 runs, 514 assertions, 0 failures
bundle exec ruby test/replay.rb                  # PASS 28 tables / 78 rows
bundle exec ruby bin/crosswalk.rb                # 11 + 9 -> 14 legs, 9 mappings

# 2차 검토 실험 (프로젝트 파일 reviews/002)
bundle exec ruby cost.rb steps                   # 명령별 엔진 SQL 수
bundle exec ruby cost.rb hist 1000000            # 출고장 이력 100만에서 반출확정 비용
bundle exec ruby oracle_lock.rb                  # 어댑터 visitor별 잠금 SQL
```

## 부록 B. 확인하지 못한 항목

- Oracle 19c에서의 DDL 컴파일, 잠금·교착, 실행계획, NULL 복합 UK, 시퀀스 경합: **미확인**.
- Rails 8 애플리케이션 + `oracle_enhanced` 실제 연결: **미확인**. 어댑터는 gem 소스만 확인했다.
- 대안 C(K 잠금 기반 마감)의 Oracle TM 잠금 동작: 문서상 근거로 판단했고 **미실측**.
- 성능 수치는 모두 SQLite 메모리 DB 실측이며 Oracle 수치가 아니다.

## 출처

- [activerecord-oracle_enhanced-adapter (RubyGems)](https://index.rubygems.org/gems/activerecord-oracle_enhanced-adapter?locale=en)
- [ORA-02014 사례 (Red Hat)](https://access.redhat.com/solutions/3224141)
- [Hibernate HHH-1168: Oracle 잠금과 페이징 조합 문제](https://hibernate.atlassian.net/browse/HHH-1168)
