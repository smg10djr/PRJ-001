# PRJ-001 설계 검토 보고서 — A7 V2.6 통합 재고엔진 · 통합 ERD V2.3 · 업무처리 엔진 · EX-007

- 검토일: 2026-12-16
- 대상: `smg10djr/PRJ-001` main 브랜치, 커밋 `23af255`
- 검토 관점: 대용량 WMS·ERP 데이터 아키텍처, 코드 리뷰
- 전제 환경: Oracle 19c, Ruby on Rails 8, 현재고 500만 건 이상, 일일 재고수불 100만 건 이상, 향후 ERP 확장
- 원칙: 기존 설계가 옳다고 가정하지 않았다. 저장소의 소스와 설계서는 수정하지 않았다. 실험은 저장소 밖의 임시 사본에서만 했다.

---

## 0. 요약

**결론: A7 V2.6은 현재 "문서상 설계"이고 "실행 검증된 엔진"이 아니다.** 설계서(`PRJ-001-A7-v2.6-Final.md`, status `verified-local`)는 Ruby/Active Record 8/SQLite에서 A7 통합원장으로 EX-007 20단계를 실행하고 74건 테스트, 514개 검증을 통과했다고 적었다. 하지만 main의 `BusinessEngine/be`는 **A8 V2.5 기준 BE-001 v1.0 프로토타입**이다. 이 코드는 시나리오 2개(반입확정, 적치)만 실행하고 구 원장 컬럼 `QTY_DELTA`에 쓴다. A7 DDL(`db003`)로 바꿔 돌리면 테스트 16건 중 9건이 실패한다. BE-002~BE-006 소스는 저장소에 없다.

| 심각도 | 건수 | 대표 항목 |
|---|---:|---|
| Critical | 3 | C-1 A7 "검증 완료" 근거가 저장소에 없음 · C-2 업무일 행 전역 잠금으로 전체 처리 직렬화 · C-3 거래마다 원장 전체 이력 합산 |
| High | 8 | 예약의 LOT 무시, 보류 모델, 부족·취소·역분개 부재, 원장 무결성의 서비스 의존, SQLite/Oracle NULL 차이, NOCACHE 시퀀스, 파티션·보존 부재, ERP 추출 기준 시각 |
| Medium | 8 | 반입확정 헤더 1:1, 통합원장 Grain, 승인 상태 체계, DDL 범위, 공통엔진 추상화, 미색인 FK, Oracle 실행 경로, K 제어행 선생성 |
| Low | 5 | RESULT_DATA 길이, 재전송 응답, EVENT_TYPE 미제약, 구획 속성 변경, 이동유형 미제약 |

잘 된 점도 분명하다. 명령 멱등키(`COMMAND_RECEIPT`)와 사건 원천키(`WORK_EVENT.SOURCE_KEY`)의 이중 방어, K → 전표 → 구획(ID 정렬) 순서의 잠금, 갱신 전 수량 비교(`STALE_BALANCE`), 실패 주입 시 전체 롤백 테스트, 구획 속성 불변 + 이동은 -/+ 원장이라는 원칙은 대용량 재고엔진의 올바른 뼈대다. 문제는 이 뼈대가 A7로 옮겨지지 않았고, 동시성·성능·예외 업무가 검증되지 않았다는 점이다.

---

## 1. 검증 방법과 구분

| 구분 | 실행 내용 | 결과 | 의미 |
|---|---|---|---|
| **SQLite (실행함)** | `BusinessEngine/be` 테스트 재실행 (Ruby 3.3.6, activerecord 8.0.2, sqlite3) | 16 runs, 82 assertions, 0 failures | A8 V2.5 스키마 기준, STEP 04·07·08만 엔진 실행 |
| **SQLite (실행함)** | 같은 엔진을 A7 DDL(`db003/A7-v2.6/01_schema.sql`)에 연결 (`a7_on_engine.rb`) | 16 runs, **2 failures, 7 errors** — `unknown attribute 'qty_delta' for StockLedger` | 엔진이 A7로 전환되지 않았다는 증거 |
| **SQLite (실행함)** | `test/replay.rb`를 EX-007 V2.3 문서에 적용 | STEP 04에서 `TypeError`로 중단 | 재생 도구도 A8(29개 표, 84행) 형식에 묶여 있음 |
| **SQLite (실행함)** | A7 DDL 반례 11건 (`ddl_counter.py`) | 10건 DB가 수용 | 아래 H-4, H-5 |
| **SQLite (실행함)** | 원장 이력 크기별 검산 비용 (`perf.rb` 등) | 같은 구획 이력 10만/100만/300만 행에서 합계 질의 4.5/45.6/138.8ms, 반입확정 1건당 SQL 40개 | 아래 C-3 |
| **문서 재생 (실행함)** | `docs/50-results/verify_a7_v26.py`, `verify_candidates.py` | PASS | **Markdown 표끼리의 산술 일치**만 확인. DB·엔진 실행이 아님 |
| **반입 V1.2 검사** | `tools/inbound.py check` | PASS 11 sources / 8 entities | A7과 무관 |
| **Oracle 19c** | 검증 못 함 | **미확인** | 이 환경에는 Oracle이 없고, 컨테이너 이미지 다운로드도 네트워크 정책으로 막혔다. Oracle 동작에 대한 서술은 모두 Oracle 문서 기준의 예상이며 실측이 아니다 |
| **Rails 8 + Oracle 어댑터** | 검증 못 함 | **미확인** | `activerecord-oracle_enhanced-adapter` 8.0 계열은 RubyGems에 있다. 복합 PK 모델(`STOCK_LEDGER`, `STOCK_AVAIL_CTRL`)의 동작은 미확인 |

실험 스크립트(`ddl_counter.py`, `a7_on_engine.rb`, `perf.rb`)는 실행 코드이므로 `docs/` 규칙에 따라 저장소에 넣지 않았다. 프로젝트 파일 `reviews/` 폴더에 보관했다.

---

## 2. Critical

### C-1. A7 V2.6 "verified-local"의 실행 근거가 저장소에 없다

- **대상**: `docs/25-model/PRJ-001-A7-v2.6-Final.md`, `docs/50-results/PRJ-001-A7-v2.6-result.md`, `BusinessEngine/be/**`, `db003/A7-v2.6/01_schema.sql`
- **현재 설계(주장)**: "기존 BE-006 소스에서 변경했다. 재고 쓰기는 `lib/business_engine.rb`의 `apply_stock_change`로 모았다. 테스트 74건, 검증 514개 실패 0. `results/test.log`, `bin/crosswalk.rb`, `test/a8_sample.json`, `db/14_event_checks.sql`, README 실행 순서."
- **실제 저장소**:
  - `BusinessEngine/be/db/01_schema.sql` 1행이 `-- A8 V2.5 empty lab schema candidate`다. `STOCK_LEDGER.QTY_DELTA`와 `STOCK_COMMITMENT_TXN`이 그대로 있다.
  - `lib/business_engine.rb:213`은 `StockLedger.create!(... qty_delta: delta)`다. `apply_stock_change`, `ON_HAND_DELTA`, `COMMITMENT_DELTA`가 코드에 없다.
  - `BusinessEngine/be/test.log`는 `16 runs, 82 assertions`다(주장은 74/514).
  - 언급된 `bin/crosswalk.rb`, `test/a8_sample.json`, `db/14_event_checks.sql`, `results/test.log`는 저장소 어디에도 없다. `BusinessEngine/be`에는 README도 없다.
  - 문서 머리말 `PRJ-001-BE-001-v1.0.md`는 `baseline: [A8-v2.5, EX-007-v2.2]`, `status: prototype`이다.
  - 엔진이 지원하는 업무는 `RECEIPT_CONFIRM`, `PUTAWAY_EXECUTE` 2개다(`business_engine.rb:27-34`). 예약·할당·피킹·반출·보류·해제 Action은 없다.
  - "BE-002~005", "BE-006"은 `PRJ-001-A7-v2.6-Final.md`에만 이름이 나온다. 소스는 없다.
  - `PRJ-001-A7-v2.6-result.md`의 "28개 표 78행 일치"는 `verify_a7_v26.py`가 **설계서 Markdown 표를 재생**한 결과다(파일 1행 docstring: "Replay the actual published Markdown tables").
- **문제점**: 의사결정자가 "A7은 로컬 실행 검증까지 끝났다"고 오인한다. 이후 Oracle 검증과 Rails 이관이 존재하지 않는 코드를 기준으로 계획된다.
- **실제 발생 가능한 사례**: 개발팀이 A7 DDL로 스키마를 만들고 main의 엔진을 붙인다. 첫 반입확정에서 `UnknownAttributeError`가 나고, 원인 조사에 일정이 소모된다(재현: `a7_on_engine.rb`, 9/16 실패).
- **개선 방안**:
  1. 누락된 BE-002~006 소스와 A7 전환본, 로그를 커밋하거나, 커밋할 수 없다면 `PRJ-001-A7-v2.6-Final.md`의 상태를 `draft`로 낮추고 "실행 근거 없음"을 명시한다.
  2. 결과서에 "문서 재생 검증"과 "엔진 실행 검증"을 다른 항목으로 분리한다.
  3. CI에서 `db003` DDL + 엔진 + EX-007 20단계를 한 번에 실행하는 단일 명령을 둔다.
- **변경 시 영향도**: 높음. A7 관련 결과서 3종의 상태가 바뀌고, 이후 일정의 기준선이 달라진다. 코드 자체에는 영향 없음.

### C-2. 업무일 행 `FOR UPDATE`로 모든 재고 거래가 하나의 행에서 직렬화된다

- **대상**: `BusinessEngine/be/lib/business_engine.rb:110-111`, `db/02_lab.sql`(`be_period`), 설계서 §5 처리 순서("명령 확보→마감 통제→K 정렬 잠금…")
- **현재 설계**: 모든 명령이 트랜잭션 시작 직후 `BePeriod.lock.find_by!(business_day: @day)`로 그 날짜의 `BE_PERIOD` 한 행을 배타 잠금한다. 이어서 `StockAvailCtrl`(K 행)을 배타 잠금한다.
- **문제점**:
  - `BE_PERIOD`는 센터·화주와 무관하게 날짜당 1행이다. 그 날의 **모든 센터, 모든 화주, 모든 상품** 거래가 이 행 하나에 줄을 선다. 교착은 없지만 처리량 상한이 "1 / 평균 트랜잭션 시간"으로 고정된다.
  - 일 100만 건은 평균 초당 약 12건이고 피크는 보통 5~10배(60~120건/초)다. 트랜잭션 하나가 SQL 40개(실측, 반입확정)로 Oracle 왕복 20~50ms라면 상한은 초당 20~50건이다. 피크에 대기열이 쌓이고 Rails 커넥션 풀이 고갈된다(수치는 추정).
  - K 행 잠금도 인기 상품에서 같은 문제를 만든다. 같은 상품의 서로 다른 위치 피킹 수백 건이 한 행에서 직렬화된다.
- **실제 발생 가능한 사례**: 11월 대형 행사일 오전 10시, 화주 A의 출고 피킹과 화주 B의 반입확정이 서로 관계없는데도 같은 `BE_PERIOD` 행을 기다린다. 응답이 수 초로 늘고 Rails 요청 타임아웃 뒤 재전송이 몰려 대기열이 더 길어진다.
- **개선 방안**:
  1. 마감 통제는 배타 잠금 대신 **읽기 + 마감 측 직렬화**로 바꾼다. 거래는 `STATUS='OPEN'`만 읽고, 마감 작업이 `LOCK TABLE ... IN EXCLUSIVE MODE` 또는 `DBMS_LOCK`의 X 모드로 잠깐 진입을 막는다. 거래는 같은 사용자 잠금을 S 모드로 잡는다(`DBMS_LOCK.REQUEST(..., lockmode => DBMS_LOCK.S_MODE)`). 공유 모드라 거래끼리는 막지 않는다.
  2. 기간 통제를 센터(또는 센터·화주) 단위 행으로 나눠 범위를 좁힌다.
  3. K 잠금은 "새 예약이나 미할당 수량을 바꾸는 거래"에만 건다. 적치·이동처럼 K 가용량을 바꾸지 않는 거래는 구획 행 잠금만으로 충분하다. 신규 구획 동시 생성은 UK 위반 후 재조회·재시도로 처리한다.
- **변경 시 영향도**: 높음. 잠금 순서 규약(설계서 §5)과 마감 절차를 다시 설계해야 한다. 데이터 모델 영향은 작다.
- **검증 상태**: SQLite에서는 `lock`이 아무 SQL도 만들지 않아(`T.lock.where(id:1).to_sql` → `FOR UPDATE` 없음) 이 문제가 테스트에 드러나지 않는다. Oracle 두 세션 경합은 **미확인**.

### C-3. 거래마다 대상 구획의 원장 전체 이력을 합산한다 / 현재고 복원이 "0에서 시작"에만 성립한다

- **대상**: `lib/business_engine.rb:226-231`(`verify`), `db003/A7-v2.6/01_schema.sql` `V_INVARIANT_ERRORS` R1·R3, 설계서 §4("ON_HAND_QTY = 기초 + ON_HAND_DELTA 합")
- **현재 설계**: 커밋 전 `StockLedger.where(slice_id:).sum(:qty_delta) == on_hand_qty`를 대상 구획마다 검사한다. 불변식 뷰 R1/R3도 원장 전체를 GROUP BY 한다. 기초잔액이나 체크포인트 엔터티는 없다(DDL 주석: "For a migration, add opening checkpoint instead").
- **문제점**:
  - 검사 비용이 그 구획의 **누적 이력 길이에 비례**한다. 입고장 구획처럼 모든 반입과 적치가 지나가는 "허브 구획"은 1년이면 수백만 행이다. SQLite 메모리 DB에서도 100만 행 45.6ms, 300만 행 138.8ms로 선형 증가했다. Oracle에서는 `IX_LEDGER_SLICE(SLICE_ID,EVENT_ID)`가 수량 컬럼을 덮지 않아 행마다 테이블 블록을 읽는다(실측 아님).
  - R1/R3 전체 대사는 일 150만 행 이상 쌓이는 원장에서 운영 중 실행할 수 없다.
  - 원장 0부터의 합으로만 현재고를 복원할 수 있다. 이관(기초재고), 원장 파티션 삭제·보관, 특정 일자 기준 재고(as-of) 조회가 모두 막힌다.
- **실제 발생 가능한 사례**: 가동 6개월 뒤 입고장 구획 원장이 300만 행이 되고, 반입확정 한 건마다 수백 ms~수 초가 검산에 쓰인다. C-2의 전역 잠금을 잡은 채 검산하므로 센터 전체가 느려진다.
- **개선 방안**:
  1. 거래 내 검산은 **이번 사건의 delta와 갱신 전후 값**만 비교한다(`after = before + Σdelta`). 이미 `post`의 조건부 UPDATE가 이 역할을 한다.
  2. 전체 대사는 배치로 옮긴다. `STOCK_BALANCE_SNAPSHOT(SNAPSHOT_DATE, SLICE_ID, ON_HAND_QTY, ALLOCATED_QTY, LAST_EVENT_ID)` 같은 마감 체크포인트를 두고, "체크포인트 + 이후 파티션의 delta"로 대사한다.
  3. 기초재고는 `OPENING` 사건 유형으로 원장에 넣거나 체크포인트로 둔다. 둘 중 하나를 ADR로 정한다.
- **변경 시 영향도**: 중간. 엔터티 1개 추가와 마감 배치가 필요하다. 원장 구조는 그대로 둔다.

---

## 3. High

### H-1. 미할당 예약이 K(센터·화주·상품) 단위라서 LOT 지정 주문을 과다 약속한다

- **대상**: `STOCK_AVAIL_CTRL`(PK K), `STOCK_COMMITMENT`(UNALLOCATED는 SLICE NULL), ERD V2.3 관계 "LOT → OUTBOUND_LINE 지정LOT(`REQUIRED_LOT_ID`)", `V_AVAILABILITY`
- **현재 설계**: 신규 가용 = Σ(STORAGE·AVAILABLE 구획 자유량) − K 미할당 예약. 예약은 LOT·유통기한·위치 적격성을 보지 않는다. ERD에는 `OUTBOUND_LINE.REQUIRED_LOT_ID`가 있는데 DDL 대역(`db003`의 `OUTBOUND_LINE`)에는 그 컬럼이 없다.
- **반례**: L1 10개, L2 90개 보유. 주문 A가 L1 지정 50개를 예약한다. K 가용 100 ≥ 50이므로 예약이 성공하고 가용은 50이 된다. 할당 단계에서 L1이 10개뿐이라 40개는 할당할 수 없다. 그 사이 주문 B(LOT 무관 60개)는 "가용 50"이라 거절된다. 실제로는 L2가 90개 남아 있다.
- **문제점**: 가용 수치가 틀린다(과다 약속과 과소 약속이 함께 생김). ERP의 ATP와 맞지 않는다.
- **개선 방안**: (a) 예약 시점에 LOT 조건이 있는 주문은 미할당 예약을 금지하고 즉시 할당한다. 또는 (b) 제어 키를 `(K, LOT_ID nullable)`로 확장하고, LOT 지정 예약은 LOT 가용과 K 가용을 함께 차감한다. 유통기한(FEFO) 조건이 생기면 (a)가 단순하다.
- **변경 시 영향도**: 중간~높음. 예약 규칙과 `V_AVAILABILITY`, `R4_UNALLOC` 대사가 바뀐다.

### H-2. 보류(`STOCK_HOLD`)가 원장 밖에 있고, DB가 막지 못하며, `STOCK_STATUS`와 역할이 겹친다

- **대상**: `STOCK_HOLD`, `WORK_EVENT.HOLD_ID/HOLD_QTY_DELTA`, `CK_EVENT_HOLD`, `UK_EVENT_HOLD_TYPE`, `STOCK_SLICE.STOCK_STATUS('AVAILABLE','DAMAGED','QUARANTINE')`, `R6_HOLD`
- **현재 설계**: 보류는 구획에 수량으로 걸고 전량 해제만 지원한다. 원장 0행이며 사건에 증감을 적는다. "할당+활성보류 ≤ 보유"는 진단 뷰 R6로만 확인한다.
- **반례 (SQLite 실행, X4)**: 보유 10개 구획에 보류 100개 INSERT → **수용**됨, R6만 사후에 1행을 보고한다.
- **문제점**:
  1. 보류와 할당이 서로 다른 행(`STOCK_HOLD` INSERT vs `STOCK_SLICE` UPDATE)을 쓰므로, 두 트랜잭션이 같은 구획 행을 먼저 잠그지 않으면 각각 검사를 통과해 합계가 보유를 넘는다. 현재 코드에는 보류·할당 Action이 없어 이 잠금 규약이 구현·시험된 적이 없다.
  2. 보류는 구획에 붙고 실물에는 붙지 않는다. 보류 5개가 걸린 S2에서 자유재고를 이동하면 S2 보유가 보류량 아래로 내려갈 수 있다. 이동 검사(`check_task`의 `FREE_QTY`)는 적치 출발지만 확인한다.
  3. 품질 차단 수단이 두 개다(`QUARANTINE` 구획 이동 vs `STOCK_HOLD`). 어떤 경우에 무엇을 쓰는지 규칙이 없으면 가용 계산과 ERP 품질재고 매핑이 갈라진다.
  4. 부분 해제가 안 되므로 "5개 중 3개만 해제"는 해제 후 2개 재보류(사건 2건)로 우회해야 한다.
- **개선 방안**: 품질·파손처럼 실물을 구분하는 차단은 `STOCK_STATUS` 구획 이동(원장 -/+)으로 통일한다. `STOCK_HOLD`는 "실물은 그대로 두고 판매만 막는" 관리 보류로 한정한다. 보류 INSERT 전에 대상 `STOCK_SLICE` 행을 반드시 `FOR UPDATE`로 잡고, 구획에 `HELD_QTY` 캐시를 두어 `CHECK (ALLOCATED_QTY + HELD_QTY <= ON_HAND_QTY)`로 DB가 막게 한다.
- **변경 시 영향도**: 중간. `STOCK_SLICE`에 캐시 컬럼 1개, CHECK 1개 추가. 보류 사건과 잠금 규약 재정의.

### H-3. 부족·취소·역분개 처리가 설계·시뮬레이션·코드 어디에도 없다

- **대상**: EX-007 V2.3 20단계, 설계서 §3 발생 규약(`DEALLOCATE`, `RETURN_TO_STOCK/REVERSE`는 "기존 후속 정책 보존"), `WORK_EVENT.ORIGINAL_EVENT_ID`, `CK ... EVENT_TYPE='REVERSE'`
- **현재 설계**: EX-007은 정상 흐름만 담고 있다(검수 불합격 10개 반송은 미인수 단계 처리). 설계서는 "취소/부족/복귀, 역분개, 마감, ERP 회계는 미확정"이라고 스스로 적었다.
- **반례 1 (피킹 부족)**: C1에 S2 할당 80개. 피커가 S2에서 70개만 찾는다. 필요한 사건은 PICK 70(S2/C1 −70/−70, S3/C2 +70/+70) + 부족 10에 대한 처리다. 선택지는 (a) S2 −10 재고조정(ADJUST_OUT, 확보 −10, 주문 재확보) 또는 (b) S2 할당만 해제(DEALLOCATE, 확보 C1 −10 → C0 +10)다. 어느 쪽인지 정해져 있지 않다. `ADJUST_OUT`이 확보를 함께 바꾸는 경우는 `02_event_checks.sql`의 진단 SQL이 "ADJUST_OUT에서 확보 증감 금지"로 막는다. 즉 (a)는 현재 규약상 한 사건으로 표현할 수 없다.
- **반례 2 (출고 후 취소)**: STEP 15에서 30개 반출확정 후 고객이 취소한다. `REVERSE`는 `ORIGINAL_EVENT_ID`만 요구한다. 부분 역분개(30 중 10), 원 사건의 구획이 이미 다른 상태로 바뀐 경우, `OUTBOUND_LINE.ISSUED_QTY` 캐시 되돌림 규칙이 없다.
- **반례 3 (반출지시 감량)**: 할당 80 후 주문이 60으로 줄면 `REQUEST_QTY`를 바꿀지 `CANCELLED_QTY`를 올릴지, 어느 확보를 먼저 줄일지가 없다. `R5_ORDER_LIMIT`는 위반만 탐지한다.
- **개선 방안**: 예외 시나리오 EX-008(피킹 부족, 할당 후 취소, 부분 역분개, 반출 후 반품, 재고조정)을 EX-007과 같은 형식으로 먼저 만든다. 사건 유형별 허용 delta 부호 행렬을 ADR로 확정한 뒤 진단 SQL을 그 행렬에서 생성한다.
- **변경 시 영향도**: 높음. 업무 규칙 확정 전에는 반출 엔진 구현을 시작하지 않는 것이 맞다.

### H-4. 통합원장의 무결성이 대부분 서비스 코드에 의존하고, DB가 수정·삭제를 막지 않는다

- **대상**: `db003/A7-v2.6/01_schema.sql` `STOCK_LEDGER`, `WORK_EVENT`, `02_event_checks.sql`
- **SQLite 반례 실행 결과 (`ddl_counter.py`)**:

| ID | 시도 | 결과 | 탐지 |
|---|---|---|---|
| X3 | SLICE NULL + ALLOCATED 확보(C110)에 −5 | 수용 | NULL-safe 진단 SQL만 탐지 |
| X5 | RECEIPT 사건에 확보 증감 +7 | 수용 | 진단 SQL만 탐지 |
| X6 | 한 행에 보유 −30, 확보 −20 | 수용 | PICK/SHIP일 때만 진단 |
| X9 | 확정된 원장 행 `UPDATE ON_HAND_DELTA=999` | 수용 | 없음 |
| X11 | `EVENT_TYPE='FOO'` | 수용 | 없음 |

- **문제점**: "원장행은 사건별 확정 후 불변"(설계서 §5)이 DB 차원에서 보장되지 않는다. 진단 SQL은 사후 탐지이며 대량 환경에서 주기적으로 전수 실행하기 어렵다(C-3). 운영 DB에서 SQL 클라이언트로 원장을 고치면 아무것도 막지 못한다.
- **개선 방안**:
  1. 애플리케이션 계정에서 `STOCK_LEDGER`, `WORK_EVENT`, `COMMAND_RECEIPT`(결과 컬럼 제외)의 UPDATE·DELETE 권한을 회수한다. 정정은 REVERSE 사건으로만 한다.
  2. `WORK_EVENT.EVENT_TYPE`에 CHECK 목록을 둔다.
  3. 사건 유형별 delta 부호 규칙은 원장에 `EVENT_TYPE`을 반정규화(불변 복사)하면 행 단위 CHECK로 일부를 DB에 내릴 수 있다. 예: `CHECK (EVENT_TYPE NOT IN ('RECEIPT','PUTAWAY','MOVE') OR COMMITMENT_DELTA = 0)`. 이 반정규화는 파티션 키(H-7)와도 함께 쓸 수 있다.
- **변경 시 영향도**: 중간. 컬럼 1~2개 추가와 권한 정책. 서비스 로직은 그대로 유지한다.

### H-5. SQLite 검증으로는 NULL 유일성·잠금 동작을 증명할 수 없다 (SQLite와 Oracle의 차이)

- **대상**: `STOCK_SLICE UNIQUE(K, LOCATION_ID, LOT_ID, STOCK_STATUS)`, `STOCK_COMMITMENT UNIQUE(OUTBOUND_LINE_ID, SLICE_ID)`, `engine_test.rb`의 SQLite 변환
- **SQLite 실행 결과**: X1 — LOT_ID NULL인 같은 K·위치·상태 구획 2행 **수용**. X2 — 같은 반출상세의 UNALLOCATED 확보 2행 **수용**.
- **Oracle 예상 (미확인)**: Oracle은 복합 UNIQUE에서 NULL이 아닌 컬럼 값이 같으면 NULL 컬럼이 있어도 중복으로 본다. 따라서 X1·X2는 Oracle에서 ORA-00001이 나야 한다. 설계 의도("미할당 확보는 주문상세당 1행")는 **Oracle에서만** 성립한다.
- **문제점**: (1) SQLite 테스트 통과가 Oracle 동작을 보장하지 않는다. 반대로 Oracle에서만 생기는 UK 위반 경로(예: LOT 없는 상품의 동시 구획 생성)는 SQLite에서 재현되지 않는다. (2) SQLite에서 `lock`은 `FOR UPDATE`를 만들지 않고 쓰기가 DB 전체로 직렬화되므로, 동시성·교착 테스트 결과는 0건이며 "통과"가 아니라 **미실행**이다. (3) PostgreSQL로 갈 가능성(ADR-001 draft)이 있다면 PostgreSQL은 SQLite처럼 NULL을 서로 다르게 본다(15 이상은 `NULLS NOT DISTINCT` 필요).
- **개선 방안**: LOT 없는 상품은 NULL 대신 상품별 기본 LOT(예: `LOT_NO='-'`)를 둬서 LOT_ID를 NOT NULL로 만든다. DB 종류와 관계없이 UK가 같은 의미를 갖는다. 미할당 확보는 `UNIQUE(OUTBOUND_LINE_ID, NVL(SLICE_ID,0))` 함수 기반 인덱스로 의도를 명시한다. 결과서에서 SQLite 통과와 Oracle 통과를 다른 열로 기록한다.
- **변경 시 영향도**: 중간. LOT NOT NULL화는 LOT 마스터 생성 규칙과 반입 처리에 영향이 있다.

### H-6. 전역 단일 시퀀스 `NOCACHE`

- **대상**: `BusinessEngine/be/db/02_lab.sql:2` `CREATE SEQUENCE be_seq START WITH 1000 NOCACHE;`, `business_engine.rb:84`
- **현재 설계**: 모든 테이블 ID를 한 시퀀스에서 받는다. 반입확정 1건이 명령·사건·전표·상세·실물이동(+신규 구획) = 5~6회 `NEXTVAL`을 쓴다.
- **문제점**: NOCACHE는 `NEXTVAL`마다 데이터 딕셔너리(SEQ$) 갱신을 일으킨다. 일 100만 거래 × 5~6회 = 500만~600만 회이며, 피크에 `enq: SQ - contention`과 `row cache lock` 대기가 예상된다(실측 아님). RAC라면 더 심하다.
- **개선 방안**: 테이블별 시퀀스에 `CACHE 1000` 이상(RAC면 `NOORDER`)을 쓴다. 번호 공백은 허용 정책으로 문서화한다. Oracle 12c 이상이므로 `GENERATED BY DEFAULT AS IDENTITY (CACHE 1000)`도 고려한다. 사건 순서가 필요하면 ID가 아니라 별도 커밋 순번(H-8)으로 해결한다.
- **변경 시 영향도**: 낮음. DDL만 바뀐다.

### H-7. 파티션·보존 정책이 없고, 원장에 파티션 키가 없다

- **대상**: `STOCK_LEDGER`, `WORK_EVENT`, `COMMAND_RECEIPT`, DDL 전체, `docs/20-spec/Scale.md`
- **현재 설계**: DDL에 파티션이 없다. 원장에는 일자·K·LOT가 없고 `WORK_EVENT.EFFECTIVE_DATE`를 조인해야 한다. `COMMAND_RECEIPT`는 영구 보관이다. 전역 UK `WORK_EVENT(SOURCE_KEY)`, `COMMAND_RECEIPT(SOURCE_SYSTEM, REQUEST_KEY)`가 있다.
- **규모 추정**: EX-007 기준 사건당 원장 약 1.3행 → 일 사건 100만이면 원장 130만 행, 명령 100만 행, 1년이면 원장 약 4.7억 행.
- **문제점**: 기간 삭제·아카이브가 DELETE로만 가능하다. 일자·상품별 수불 조회(ERP 대사의 기본 질의)가 대형 조인이 된다. 전역 UK 인덱스는 파티션 DROP 때 `UPDATE INDEXES`가 필요하다.
- **개선 방안**:
  1. `WORK_EVENT`: `EFFECTIVE_DATE` 기준 interval(일 또는 월) range 파티션.
  2. `STOCK_LEDGER`: `EVENT_ID` FK를 이용한 **reference partitioning**(Oracle 12c+, interval-reference 지원)으로 사건과 같은 파티션에 둔다. 또는 `EFFECTIVE_DATE`를 원장에 불변 반정규화해 독립 range 파티션을 둔다(H-4의 EVENT_TYPE 반정규화와 함께).
  3. `COMMAND_RECEIPT`: `CREATED_AT` 파티션 + 멱등 보장 기간(예: 90일)을 계약으로 정하고 이후 파티션 DROP. 그 기간이 지난 재전송은 `SOURCE_KEY` UK가 계속 막는다.
  4. 일자·K별 수불 집계 테이블(일 마감 시 생성)로 ERP 대사와 C-3 체크포인트를 함께 해결한다.
  5. 현재고 500만 건 `STOCK_SLICE`는 파티션보다 K 선두 UK(이미 있음)와 `LOCATION_ID` 인덱스(M-6)가 우선이다.
- **변경 시 영향도**: 중간. 물리 설계 문서와 DDL이 바뀐다. 논리 모델은 반정규화 컬럼 1~2개만 추가된다.

### H-8. `POSTED_AT DEFAULT SYSTIMESTAMP`는 커밋 순서가 아니다 — ERP 증분 추출에서 누락이 생긴다

- **대상**: `WORK_EVENT.POSTED_AT`, `V_STOCK_LEDGER`(POSTED_AT 노출), "향후 ERP 확장"
- **현재 설계**: 사건 시각은 INSERT 시점의 `SYSTIMESTAMP`다. ERP 전송 엔터티는 범위 밖이다.
- **반례**: 트랜잭션 T1이 10:00:00.100에 사건을 INSERT하고 C-2 잠금 대기 등으로 10:00:02에 커밋한다. T2는 10:00:01에 INSERT하고 즉시 커밋한다. ERP 추출이 10:00:01.5에 `POSTED_AT > 마지막 기준` 방식으로 T2까지 가져가고 기준을 10:00:01로 올린다. T1(10:00:00.100)은 다음 추출에서 기준보다 작아 **영구 누락**된다. `EVENT_ID`(시퀀스, CACHE 사용 시)도 커밋 순서가 아니므로 같은 문제가 있다.
- **개선 방안**: (a) 트랜잭션 안에서 `ERP_OUTBOX(OUTBOX_ID, EVENT_ID, STATUS)`에 쓰고 별도 전송기가 미전송 행을 처리하는 Outbox 패턴을 쓴다. (b) 또는 Oracle CDC(GoldenGate·XStream·LogMiner)를 쓴다. 시각 기준 증분 추출은 쓰지 않는다.
- **변경 시 영향도**: 중간. 엔터티 1개 추가. ERP 연계 설계 전에 결정해야 한다.

---

## 4. Medium

### M-1. 반입확정 헤더가 상세마다 하나씩 생긴다

- **대상**: `business_engine.rb:203-204`(`Receipt.create!` 후 `line_no: 1` 상세 1행), ERD V2.3 `RECEIPT` "인수 승인 묶음"
- **문제점**: 설계상 RECEIPT는 여러 상세를 묶는 문서다. 하지만 구현은 RECEIPT:RECEIPT_LINE이 항상 1:1이다. 트럭 한 대 20품목이면 헤더도 20개가 된다. ERP 입고문서(GR) 1건과 대응하지 않는다.
- **개선 방안**: 헤더 생성(문서 시작)과 상세 확정(사건)을 서로 다른 명령으로 나누거나, 한 명령에 여러 상세를 받고 상세별 사건을 만든다. 여러 K를 다루면 K를 정렬해서 잠근다.
- **영향도**: 중간. 명령 계약과 테스트가 바뀐다.

### M-2. 통합원장 Grain — 허용할 수 있지만 이득이 작고 비용은 계속 남는다

- **대상**: A7 §2 Grain, `STOCK_LEDGER(SLICE_ID?, COMMITMENT_ID?, ON_HAND_DELTA, COMMITMENT_DELTA, REASON_CODE?, COMMITMENT_RECORDED_AT?)`
- **평가**: 보유와 확보를 같은 사건 안에서 한 행으로 기록하는 것은 피킹·출고처럼 두 값이 함께 움직일 때 자연스럽다. 하지만 EX-007에서 실제로 합쳐진 행은 20행 중 6행(테이블 1개, 6행 감소)이다. 대신 다음 비용이 영구히 남는다.
  - 행마다 "보유 행인지, 확보 행인지, 둘 다인지"를 해석해야 한다. 보유 조회는 항상 `ON_HAND_DELTA<>0` 필터가 필요하다(`V_STOCK_LEDGER`).
  - NULL 허용 FK 2개와 조건부 CHECK 5개, 복합 FK의 NULL 우회(X3)를 막기 위한 서비스 검증이 필요하다.
  - `COMMITMENT_RECORDED_AT`은 사실상 사건 시각과 같은데 별도로 저장한다(이관 보존용). 신규 데이터에서는 중복 컬럼이다.
  - 할당·예약처럼 보유가 변하지 않는 사건이 재고 수불 원장에 섞여, ERP 재고 수불(수량·금액) 추출 시 걸러내야 한다.
- **판단**: 지금 되돌릴 필요는 없다. 다만 "통합"의 근거를 테이블 수 감소가 아니라 "한 사건의 보유·확보 변경을 원자적으로 한 행에 귀속"으로 다시 적고, 신규 데이터의 `COMMITMENT_RECORDED_AT`은 사용하지 않거나 이관 전용으로 표시한다. ERP 수불은 `ON_HAND_DELTA<>0` 투영만 쓴다고 명시한다.
- **영향도**: 낮음(문서와 규약).

### M-3. 승인 상태 체계가 지켜지지 않는다

- **대상**: `AGENTS.md`(approved/draft/review/generated/superseded/rejected), `docs/10-study/Guide.md`(study→draft→approved→implemented/deprecated), A7 관련 문서 머리말
- **현황**: `verified-local`, `proposed-integrated-baseline`, `design-revised-pending-oracle-validation`, `accepted`, `accepted-design-direction`, `review-proposal`처럼 정의되지 않은 상태값이 쓰였다. `ADR-INV-003-A7-v2.6.md`와 `ADR-OUT-013.md`에는 `status` 머리말이 없다. `CLAUDE.md`는 "ADR-002(반입 V1.2)가 현재 유일한 approved 설계"라고 적는다. 기술 스택 ADR-001은 `draft`다(이번 요청의 Oracle 19c + Rails 8 전제와 다름).
- **문제점**: AGENTS.md 규칙대로라면 A7 V2.6, ERD V2.3, 반출 V1.4는 모두 승인 전 입력이다. 그런데 문서 표현("채택", "적용")은 승인된 것처럼 읽힌다.
- **개선 방안**: A7을 정식 승인하려면 ADR-INV-003에 `status: approved`, 승인자, 승인일, 범위를 남긴다. ADR-001에서 Oracle 19c + Rails 8을 확정한다. 정의되지 않은 상태값은 Guide의 값으로 바꾼다.
- **영향도**: 낮음(문서). 하지만 구현 착수 조건이다.

### M-4. ERD 28개 중 DDL이 있는 것은 일부이고, DDL 대역이 ERD와 다르다

- **대상**: ERD V2.3 §3, `db003/A7-v2.6/01_schema.sql`, `BusinessEngine/be/db/02_lab.sql`

| 항목 | ERD V2.3 | db003 DDL | BE lab DDL |
|---|---|---|---|
| 정의된 업무 테이블 | 28 | 엔진 7 + 대역 6 | A8 9 + 반입·작업 간이 7 |
| `OUTBOUND_LINE` | OUTBOUND_ID, LINE_NO, REQUIRED_LOT_ID, (OUTBOUND_ID,LINE_NO) UK | 대역: 세 컬럼과 UK 없음 | 같음 |
| `WORK_EVENT.TASK_LINE_ID` | 있음(0..1) | **없음** | `ALTER TABLE`로 추가 |
| `INSPECTION` | PORTION_NO, REVISION_NO, UK, ACTIVE 1건 | 없음 | 두 컬럼·UK 없음, ACTIVE 유일성 없음 |
| `ARRIVAL`/`INBOUND_*` | 있음 | 없음 | `arrival_line`에 센터·도크를 직접 저장(헤더 없음) |
| `SHIPMENT`, `SHIPMENT_LINE`, `OUTBOUND_CHECK`, `SHIP_CHECK_USE`, `OUTBOUND_ORDER` | 있음 | 없음 | 없음 |
| `WAREHOUSE_TASK_LINE` | (TASK_ID,LINE_NO), COMMITMENT_ID? | 없음 | `task_id UNIQUE`(작업당 1행) |
| `LOCATION.ALLOCATABLE`, `LOT.LOT_NO/EXPIRY_DATE` | 있음 | 없음 | 없음 |

- **문제점**: "28개 테이블 78행 일치"는 문서상의 표 기준이다. 실제 DDL로 만들 수 있는 테이블은 그보다 적다. 반출·검수 영역의 PK/FK/UK는 DDL로 컴파일된 적이 없다.
- **개선 방안**: ERD 사전을 단일 원본(YAML 등)으로 두고 DDL, 문서 표, 검사 스크립트를 생성한다. 반입 V1.2에서 이미 쓰는 `tools/inbound.py` 방식(핀 + 생성본 대조)을 A7·ERD V2.3에 확장한다.
- **영향도**: 중간.

### M-5. 공통 업무처리 엔진 — 추상화의 비용은 있고 확장성은 아직 없다

- **대상**: `business_engine.rb:26-39`(CONTRACT, ACTIONS), `config/scenarios/*.yml`, BE-001 문서 §2
- **현재 설계**: YAML이 입력 목록과 단계 목록을 선언한다. 하지만 코드의 `CONTRACT`가 같은 입력·단계 목록과 SHA-256을 하드코딩하고 `plan == {...}`로 완전 일치를 요구한다. 즉 YAML은 코드의 사본이며, YAML만 바꿔서 할 수 있는 일이 없다(BE-001 문서도 "YAML만 추가해 새 업무를 등록할 수 없다"고 인정).
- **Primitive 범용성 평가**:
  - `POST_STOCK`과 `TRANSFER_STOCK`은 같은 메서드 `post`의 별칭이다.
  - `scope`, `lock_resources`, `create_event`가 `@receipt ? ... : ...` 분기를 품고 있다. Primitive가 업무를 알고 있으므로 세 번째 업무(예: 피킹)를 넣으면 모든 Primitive에 분기가 늘어난다.
  - 정말 공통인 부분은 "명령 멱등 → 잠금 → 사건 + 원장 + 현재고 원자 반영 → 결과 저장"이다. 이 부분은 YAML 없이도 하나의 `post_event(legs:)`로 표현된다(설계서가 말한 `apply_stock_change`가 이것이다).
- **판단**: 현재 두 업무 기준으로는 **과도한 추상화**다. 선언적 구성의 이점(배포 없이 업무 추가)은 없고, 해시 갱신·계약 동기화라는 절차 비용만 있다.
- **개선 방안**: 업무별 Ruby 서비스 객체(`ReceiptConfirm`, `PutawayExecute`, `Pick` …)가 검증과 leg 목록을 만든다. 공통 커널 `StockPosting.apply(event_type:, legs:, ...)`가 잠금 순서, 원장, 현재고, 확보, 검산을 책임진다. 커널 API를 사건 유형별 delta 부호 행렬(H-3)로 검증한다. YAML은 세 번째 업무 이후 실제 반복이 확인되면 다시 검토한다.
- **영향도**: 중간. 코드 구조 변경. 데이터 모델 영향 없음.

### M-6. Oracle 미색인 FK와 이력 합산 질의

- **대상**: `STOCK_SLICE` FK `(LOCATION_ID, WAREHOUSE_ID)`, `(LOT_ID, PRODUCT_ID)`, `STOCK_COMMITMENT` FK `(OUTBOUND_LINE_ID, K)`, `OUTBOUND_LINE` FK K, BE lab `receipt_line.inspection_id`, `custody_movement.arrival_line_id`
- **문제점**: Oracle은 FK 컬럼으로 시작하는 인덱스가 없으면 부모 행 DELETE·PK UPDATE 때 자식 테이블 전체에 TM 잠금을 건다. 이 모델은 부모 삭제가 드물어 직접 위험은 낮다. 하지만 위치 폐기·LOT 정리 같은 마스터 작업이 500만 행 `STOCK_SLICE`를 잠글 수 있다. 또 `check_receipt`의 `ReceiptLine.where(inspection_id:).sum`, `custody`의 `CustodyMovement.where(arrival_line_id:)` 합산은 인덱스가 없으면 전체 스캔이다.
- **개선 방안**: `STOCK_SLICE(LOCATION_ID)`, `STOCK_SLICE(LOT_ID)`, `RECEIPT_LINE(INSPECTION_ID)`, `CUSTODY_MOVEMENT(ARRIVAL_LINE_ID)` 인덱스를 추가한다. 위치별 재고 조회(실사·보충)에도 `STOCK_SLICE(WAREHOUSE_ID, LOCATION_ID)`가 필요하다.
- **영향도**: 낮음(DDL).

### M-7. Oracle 실행 경로가 그대로는 실행되지 않는다

- **대상**: `BusinessEngine/be/test/oracle_lab.rb:5`, `Gemfile`
- **문제점**: `oracle_lab.rb`는 `Rails.env.test?`를 호출하지만 Rails를 로드하지 않는다(`active_record`만 요구). 단독 실행하면 `NameError`가 난다. 연결 설정(`establish_connection`)도 없다. `Gemfile`에는 Oracle 어댑터와 `ruby-oci8`가 없다. 레이스 시나리오(`RACE=B`)는 두 프로세스를 사람이 동시에 띄우는 방식이라 재현성이 없다.
- **개선 방안**: Rails 8 앱 골격(또는 `establish_connection` + `activerecord-oracle_enhanced-adapter` 8.0.x) 위에서 Minitest로 두 스레드·두 커넥션 경합을 자동화한다. 동일 요청 재전송, 서로 다른 키의 합격량 초과, 신규 구획 동시 생성, 보류 vs 할당을 포함한다. 복합 PK 모델의 어댑터 동작도 이때 확인한다.
- **영향도**: 중간. 시험 인프라.

### M-8. K 제어행이 없으면 첫 거래가 실패한다

- **대상**: `business_engine.rb:111` `StockAvailCtrl.lock.find_by!(@scope)`, ERD "K 선생성"
- **문제점**: 새 화주·상품의 첫 반입확정이 `RecordNotFound`로 실패한다. 상품 마스터 등록 시 센터 × 화주 수만큼 K 행을 미리 만들어야 하는데, 이 책임이 어느 업무에 있는지 정의되지 않았다.
- **개선 방안**: 반입예정 등록이나 상품-화주 계약 등록 시 K 행을 `MERGE`로 생성한다. 또는 엔진에서 "없으면 INSERT, UK 충돌 시 재조회"를 하고 그 뒤 잠근다.
- **영향도**: 낮음.

---

## 5. Low

| ID | 대상 | 현재 | 문제와 개선 |
|---|---|---|---|
| L-1 | `COMMAND_RECEIPT.RESULT_DATA VARCHAR2(1000)` | JSON 결과 저장 | 다건 상세 결과에서 넘친다. `CLOB` 또는 `VARCHAR2(4000)` + 핵심 키만 저장. |
| L-2 | `business_engine.rb` `collision` | 같은 `source_id`를 새 `request_key`로 보내면 `DUPLICATE_EVENT` 오류 | 클라이언트가 재시도 키를 새로 만들면 성공한 업무를 실패로 인식한다. 같은 내용이면 원래 결과를 돌려주는 편이 안전하다. |
| L-3 | `WORK_EVENT.EVENT_TYPE` | 값 목록 CHECK 없음(X11 수용) | CHECK 추가(H-4). |
| L-4 | `STOCK_SLICE` 식별 속성 | `STOCK_STATUS`, `LOCATION_ID` UPDATE 가능(X8 수용) | 구획 속성 불변 원칙을 DB로 강제(트리거 또는 권한). 상태 변경은 구획 간 이동 사건으로만. |
| L-5 | `custody_movement.move_type`, `inspection.status` | CHECK 없음 | 코드값 CHECK 추가. |

---

## 6. 업무 시뮬레이션 EX-007 검증 결과

### 6.1 20단계 중 실제로 엔진이 실행한 단계

| 단계 | 업무 | 엔진 실행 (SQLite) | 문서 재생 (Python) | Oracle |
|---|---|---|---|---|
| 00~03 | 초기, 예정, 도착, 검수 | 시드 SQL로 대체 | PASS | 미확인 |
| **04** | 반입확정 90 | **실행, PASS** (A8 스키마) | PASS | 미확인 |
| 05~06 | 반송 10, 적치지시 | `04_bridge.sql`로 대체 | PASS | 미확인 |
| **07** | 1차 적치 60 | **실행, PASS** | PASS | 미확인 |
| **08** | 2차 적치 30 | **실행, PASS** | PASS | 미확인 |
| 09~20 | 반출지시, 예약, 할당, 피킹, 반출검수, 반출확정, 보류, 해제 | **엔진 없음** | PASS | 미확인 |

즉 엔진 실행으로 확인한 것은 20단계 중 3단계이고, 그것도 A7이 아니라 A8 스키마에서다.

### 6.2 수량 정합성 (독립 재계산)

EX-007 V2.3 요약표를 직접 다시 계산했다. 수치는 서로 맞는다.

- STEP 13: S2 90 → 40, S3 0 → 50, C1 80 → 30, C2 0 → 50. 총보유 90 불변. 가용 = S2 자유(40 − 30) − 보류 0 − 미할당 0 = 10.
- STEP 16: S2 보유 40, 할당 30, 보류 5 → 가용 5.
- STEP 19: S3 50 → 0, C2 50 → 0, 총보유 10, 출고누계 80 = 지시 80.
- 미인수: 도착 100 − 인수 90 − 반송 10 = 0.

### 6.3 부분 반입·분할 반출·부족·취소

| 시나리오 | EX-007 포함 여부 | 엔진 테스트 | 판단 |
|---|---|---|---|
| 부분 반입 (100 중 90 인수) | 포함 | `test_split`: 30.125 + 59.875, 초과 60 거절 | 반입 측 **SQLite 확인** |
| 분할 적치 60 + 30 | 포함 | `test_ex007`, `test_task` | **SQLite 확인** |
| 분할 반출 30 + 50 | 포함 | 없음 | 문서상 일치, **엔진 미검증** |
| 분할 피킹 50 + 30 | 포함 | 없음 | 문서상 일치, **엔진 미검증** |
| 재고 부족 (피킹 부족, 예약 부족) | **없음** | 없음 | **미검증**, 규칙 없음 (H-3) |
| 할당 후 취소, 지시 감량 | **없음** | 없음 | **미검증** (H-3) |
| 반출 후 역분개, 반품 | **없음** | 없음 | **미검증** (H-3) |
| 동일 요청 재전송 | 해당 없음 | `test_retry` (반입) | **SQLite 확인**. 동시 재전송은 미확인 |
| 실패 롤백 | 해당 없음 | `test_fault` (반입·적치) | **SQLite 확인** |
| 동시성 (합격량 초과 경쟁, 보류 vs 할당) | 해당 없음 | 없음 | **미확인** (SQLite로는 불가) |

참고: `CLAUDE.md`의 수량 검산 기준인 `INV-001`(예정 100, 확정 30·25·40·5)은 EX-007과 다른 시나리오다. 이 보고서는 둘을 섞지 않았다.

---

## 7. 설계서·ERD·DDL·소스 불일치 목록

| # | 항목 | 설계서 | ERD V2.3 | DDL (db003) | 소스 (BusinessEngine) |
|---|---|---|---|---|---|
| 1 | 원장 구조 | 통합원장 ON/COMMITMENT_DELTA | 통합원장 | 통합원장 | **A8 QTY_DELTA + STOCK_COMMITMENT_TXN** |
| 2 | 엔진 범위 | BE-001~006, 20단계 | — | — | **BE-001, 2개 업무** |
| 3 | 테스트 결과 | 74건/514 | — | — | **16건/82** |
| 4 | 실행 파일 | crosswalk.rb, a8_sample.json, 14_event_checks.sql, README | — | — | **없음** |
| 5 | WORK_EVENT.TASK_LINE_ID | 사용 | 있음 | **없음** | ALTER로 추가 |
| 6 | OUTBOUND_LINE | 지시상세 | OUTBOUND_ID, LINE_NO, REQUIRED_LOT_ID | **대역(누락)** | 대역 |
| 7 | INSPECTION | PORTION/REVISION, ACTIVE 1건 | 있음 | 없음 | **간이(UK 없음)** |
| 8 | RECEIPT | 인수 묶음 | 묶음 | 없음 | **상세당 헤더 1개** |
| 9 | 테이블 수 | 28 (실습 30) | 28 | 13 | 16 + 시퀀스 대역 |
| 10 | RECEIPT_LINE.INSPECTION_ID | 선택 관계 유지 | 0..1 | — | 필수 |
| 11 | 승인 상태 | "채택", "verified-local" | proposed | "candidate" | prototype |
| 12 | 기술 스택 | Oracle 19c + Rails 8 | Oracle 19c + Rails 8 | Oracle 문법 | SQLite만 실행, ADR-001은 draft |

---

## 8. 데이터 모델 총평 (중점 1·2에 대한 답)

- **엔터티 도출**: 재고 코어 7개(명령, 사건, 원장, 구획, 확보, 가용제어, 보류)는 대용량 WMS의 표준 구성에 가깝다. 반입 8개는 미인수 실물(`CUSTODY_MOVEMENT`)과 검수 분할·재검을 분리한 점이 좋다. 불필요한 후보는 `STOCK_HOLD`(H-2: 상태 구획과 역할 중복)와 BE 구현의 1:1 `RECEIPT`(M-1)다. 반대로 빠진 엔터티는 기초잔액·체크포인트(C-3), ERP Outbox(H-8), 마감(`BE_PERIOD`의 정식 모델)이다.
- **PK/FK/UK**: 대리키 + 업무 UK + 복합 참조 UK(`(SLICE_ID, K)`)로 K 일치를 DB가 보장하는 방식은 좋다. NULL 컬럼이 포함된 UK·FK가 DBMS마다 다르게 동작한다는 점(H-5, X3)이 가장 큰 약점이다.
- **정규화·반정규화**: `STOCK_SLICE.ON_HAND_QTY/ALLOCATED_QTY`, `STOCK_AVAIL_CTRL.UNALLOC_RESERVED_QTY`, `OUTBOUND_LINE.ISSUED/CANCELLED_QTY`는 의도된 캐시이며 대용량에서 필요하다. 반면 원장에는 파티션·제약을 위해 오히려 `EFFECTIVE_DATE`, `EVENT_TYPE` 반정규화가 필요하다(H-4, H-7).
- **WORK_EVENT ↔ 통합원장**: 1:0..N 헤더-상세 구조와 사건 유형별 필수 여부는 맞다. 단 "필수 1..N"은 진단 SQL로만 확인된다. 커밋 시점 강제가 없다.
- **STOCK_SLICE 설계**: 구획 = (K, 위치, LOT, 상태)이고 속성 불변 + 이동은 -/+ 원장이다. 원칙은 옳다. LOT NULL(H-5)과 속성 UPDATE 미차단(L-4)만 보완하면 된다.
- **예약·할당·피킹·보류**: 예약(K 단위 미할당) → 할당(구획 지정) → 피킹(출고장 구획으로 확보 이동) 흐름은 일관된다. LOT 조건(H-1), 보류 경합(H-2), 부족·취소(H-3)가 빠져 있다.
- **원장으로 현재고 복원**: 0에서 시작한 실습 데이터에서만 가능하다. 운영에서는 체크포인트가 필요하고, 보류는 원장이 아닌 `WORK_EVENT`에서 따로 복원해야 한다(C-3, H-2).

---

## 9. 권장 진행 순서

1. **기준선 정리 (C-1, M-3)**: A7 실행 소스와 로그를 커밋하거나, 문서 상태를 `draft`로 낮춘다. ADR-001(스택)과 ADR-INV-003(A7)을 명시적으로 승인하거나 보류한다.
2. **예외 시나리오 EX-008 작성 (H-3)**: 부족, 취소, 역분개, 조정. 사건 유형별 delta 부호 행렬을 ADR로 확정한다.
3. **잠금·검산 재설계 (C-2, C-3)**: 마감은 공유 잠금으로, K 잠금은 필요한 거래로 한정한다. 거래 내 검산은 delta 기준으로 바꾸고 체크포인트를 둔다.
4. **DDL 보강 (H-4~H-7, M-6)**: LOT NOT NULL, EVENT_TYPE CHECK, 권한 회수, 시퀀스 CACHE, 파티션, 인덱스.
5. **Oracle 19c 실측 (M-7)**: 독립 스키마에서 DDL 컴파일, 두 세션 경합 4종, 일 100만 건 부하(피크 초당 100건 목표)를 실행하고 AWR로 대기 이벤트를 확인한다.
6. **엔진 구조 단순화 (M-5)**: 업무 서비스 + 공통 posting 커널로 바꾼 뒤 반출 업무를 붙인다.

---

## 부록 A. 재현 명령

```bash
# 1) 기존 엔진 테스트 (A8 스키마, SQLite)
cd BusinessEngine/be && bundle install && bundle exec ruby test/engine_test.rb
#   → 16 runs, 82 assertions, 0 failures

# 2) 같은 엔진을 A7 DDL에 연결 (저장소 밖 사본에서 실행)
bundle exec ruby -I. a7_on_engine.rb
#   → 16 runs, 30 assertions, 2 failures, 7 errors (unknown attribute 'qty_delta')

# 3) 재생 도구를 EX-007 V2.3에 적용
LANG=C.UTF-8 ruby -E UTF-8 test/replay.rb docs/50-results/PRJ-001-EX-007-Full-Data-Simulation-v2.3.md
#   → STEP 03까지 PASS, STEP 04에서 TypeError (QTY_DELTA 없음)

# 4) A7 DDL 반례
python3 -I ddl_counter.py db003/A7-v2.6/01_schema.sql

# 5) 문서 재생 검증 (기존)
python3 -I docs/50-results/verify_a7_v26.py      # PASS (Markdown 표 산술)
python3 -I tools/inbound.py check                  # PASS 11 sources / 8 entities
```

## 부록 B. 확인하지 못한 항목

- Oracle 19c에서의 DDL 컴파일, 복합 UK의 NULL 처리, 함수 기반 UK(`UK_EVENT_HOLD_TYPE`), 잠금 대기·교착, 실행계획, 시퀀스 경합: **미확인** (Oracle 환경 없음, 컨테이너 이미지 다운로드가 네트워크 정책으로 막힘).
- Rails 8 + `activerecord-oracle_enhanced-adapter` 8.0.x에서 복합 PK 모델 동작: **미확인**.
- BE-002~BE-006 소스, `bin/crosswalk.rb`, `test/a8_sample.json`, `db/14_event_checks.sql`: **저장소에 없음**. 다른 브랜치·로컬 PC에 있을 가능성은 확인하지 못했다(원격에는 `main` 브랜치만 있음).
- `docs/90-reference`의 Java·Rails ZIP 예제와 `PRJ-001-Outbound-v1.3.pdf`: 참고 자료로 보고 검토 대상에서 제외했다.
- 성능 수치는 SQLite 메모리 DB 실측이거나 추정이다. Oracle 수치가 아니다.

## 출처

- [activerecord-oracle_enhanced-adapter (RubyGems)](https://index.rubygems.org/gems/activerecord-oracle_enhanced-adapter?locale=en)
- [activerecord-oracle_enhanced-adapter 8.0.0.rc1](https://index.rubygems.org/gems/activerecord-oracle_enhanced-adapter/versions/8.0.0.rc1)
- [Rails Guides — Composite Primary Keys](https://guides.rubyonrails.org/active_record_composite_primary_keys.html)
