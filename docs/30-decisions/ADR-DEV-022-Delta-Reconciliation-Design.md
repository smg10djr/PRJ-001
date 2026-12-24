---
id: ADR-DEV-022
project: PRJ-001
status: draft
date: 2026-12-19
scope: SV-04 변경분 대사의 변경 포착·최소 객체·작업자 규칙·허용 지연·복귀·차단 방향 (ADR-DEV-019 후속)
---
# SV-04 기존 이력을 직접 읽는 대사로 방향 변경

## SV-07 적용 결정 · 2026-12-19

[SV-07 V1.1](../25-model/PRJ-001-SV-07.md) · [개정 결과](../50-results/PRJ-001-SV-07-R1-result.md) · [PG19 재검증](../40-tasks/PRJ-001-SV-07.md). 사용자가 D-1~D-8을 채택했다. 신규 3표 유지, 일·월 구획 FK 대신 집합 검사, D만 잠금, 현재일 정정, 경량 지문 비교, 월 전체 저장, 재관측·승인자 기록, 마감 PG19 전용과 SQLite 기존 회귀 유지, 이관 최초일 NULL 허용 및 신규 업무일 필수다. 구현 착수는 재검토 후 별도 승인한다. 아래 과거 초안과 충돌할 경우 마감 범위에서는 V1.1을 우선한다. ADR 전체 승인으로 확대하지 않는다.

**2026-12-19 최신 결정** 사용자는 별도 변경 대상 관리 없이 WORK_EVENT·STOCK_LEDGER 이력을 직접 조회하도록 결정했다. 프로토타입에서 별도 선점 표도 제외하는 단일 배치를 우선 검토한다. [변경안과 재현 결과](../50-results/PRJ-001-SV-04-History-Reconciliation.md)를 우선 적용한다. 검증이 완료된 마감 경계부터 다시 읽으며 마지막 사건 번호만으로 자르지 않는다. 기존 실시간 검산을 유지한다. 영구 표 신설과 엔진 변경은 승인되지 않았다.

### 일마감과 월마감 분리

사용자 결정으로 [STOCK_DAILY와 STOCK_MONTHLY](../25-model/PRJ-001-SV-04-Daily-Monthly.md)를 분리한다. 일마감은 변동 구획, 월마감은 월말 전체 구획을 저장하며 STOCK_DISCREPANCY를 유지한다. 단일 STOCK_CLOSE 안은 이전 기록이다. [SQLite 분리 시험](../50-results/PRJ-001-SV-04-Daily-Monthly-result.md)을 확인했으며 영구 변경은 별도 검토한다.

[분리 마감 V1.1 실험](../50-results/PRJ-001-SV-04-Daily-Monthly-PG.md)에서 PostgreSQL 16 단일 세션 집계와 정정 모형을 확인했다. [인수 기준](../40-tasks/PRJ-001-SV-04-DM-Acceptance.md)에 따라 분리형 경합을 별도로 검증한다. 이전 통합안 실험과 구분한다.

## 이전 4표 제안 보존

아래는 변경 전 검토 기록이다. D1~D3의 명단·선점, D5의 명단 기반 산정, D6의 선점 관련 조건 및 부록 A는 현행 구현 지시에서 제외한다. 마감 기준과 불일치 정책은 새 방식에서 재검토한다.

[SV-03 결과](../50-results/PRJ-001-SV-03-result.md) 13·14절 · [SV 작업서](../40-tasks/PRJ-001-SQL-Verification-Plan.md) SV-04 · [ADR-DEV-019](ADR-DEV-019-SQL-Verification.md) · [ADR-DEV-021](ADR-DEV-021-Stale-Scope-Recheck.md) · [ADR-DEV-005](ADR-DEV-005-Quantity-Rounding.md) · [ADR-DEV-003 POL-09](ADR-DEV-003-WMS-Policies.md) · [SQL 원칙](../20-spec/PRJ-001-SQL-Principles.md) · [지시 기록](../40-tasks/PRJ-001-ADR-DEV-022-prompt.md)

## 배경

SV-03(PR 45, main 876b3c3)은 `app/labs/sql_verification/`의 `lab_` 객체로 변경 등록·선점·기준점·차이 기록을 실험하고 SV-04로 넘길 사용자 질문 7건을 남겼다. 핵심 근거는 다음과 같다.

| 근거 | 내용 | 출처 |
|---|---|---|
| 원장 번호 이후 읽기(후보 a) | 두 세션 역순 커밋에서 먼저 번호를 받은 명령의 키를 영구히 놓쳤다(PostgreSQL) | SV-03 §5, SV-T05-01 |
| 같은 트랜잭션 등록(후보 b) | 역순 커밋·같은 키 동시 변경에서 누락·이중 처리 0. 업무 21단계 SQL 737→748(+11, 재고 변경 `:command`당 1건, +1.5%) | §5, §8 |
| 대사 읽기량 | 변경 키 20개 대사 1회 SQL 5건·읽은 행 386. 전수 재합산은 140,072행(구획 1만) → 1,400,073행(10만) | §8 |
| 놓치는 것 | 목록 밖 키 변조, 기준일 이전 재작성(R1·R4·R5)은 전수만 잡음. 같은 사건 안 상쇄 leg는 두 검사 모두 놓침. 구획 `allocated_qty`·`stock_avail_ctrl` 변조는 오류 뷰만 잡음 | §6 |
| 등록 위치 | 실험은 정책 훅 `record_success!`(`business_engine.rb:269`)를 빌렸다. 정책 객체를 넘기지 않는 호출은 등록을 조용히 건너뛴다 | §13 질문 1 |

2026-12-19 02:39 KST 사용자가 SV-03 결과서 13절 질문 7건에 "추천대로"라고 답했다. **이 답은 방향 승인이다.** 아래 "별도 승인 대상"은 이 ADR이 승인돼도 만들거나 바꾸지 않는다. 이 문서는 그 방향을 받아 SV-04 물리 설계 초안으로 쓴 것이며 `status: draft`다. 본문 승인은 독립 검토 뒤 사용자가 따로 한다.

## 결정 (방향, 사용자 "추천대로" 2026-12-19)

### D1. 변경 포착: 엔진 트랜잭션 안 등록(A)을 주 경로로 한다

1. 재고를 바꾸는 명령은 같은 트랜잭션에서 바뀐 키(구획, 예약, 보류 대상 구획)를 변경 명단에 한 번씩 등록한다. 등록 실패는 업무 명령 전체 롤백이다(SV-T04-10과 같은 성질).
2. 등록 위치는 **엔진 트랜잭션 안**이다. 후보 지점은 `BusinessEngine::Executor#execute`(`business_engine.rb`)에서 결과 저장(`RESULT` 가드) 뒤, `@policy.record_success!` 앞이다. 앱 정책 객체(`Wms::ExecutionPolicy`)나 legacy Proc에 맡기지 않는다. 등록 키는 실행한 사건의 원장 leg와 보류 변경에서 엔진이 직접 계산한다.
3. 원장 번호 이후 읽기(B)는 역순 커밋 누락으로 **기각**한다.
4. PostgreSQL xmin 기반 점검(D, 실험의 c′)은 독립 전수 검증 쪽 **보조 점검 후보**로만 검토한다. 단독 포착 방식(C)으로 쓰지 않는다(PostgreSQL 전용, 가장 오래 열린 트랜잭션만큼 지연, xid 순환 한계).
5. 규칙: **"재고 변경은 `:command` 자원 경로로만 한다."** 현재 `documents.rb`의 `:document` 경로는 재고를 바꾸지 않는다. 쓰기 대상 목록(`Documents::CATALOG`)에 재고 표가 없고, SV-03 §9에서 EX-007 범위로 확인했다. 구현 단계에서 `:document` 경로가 재고 표를 바꾸면 실패하는 시험을 둔다. ADR 문구와 시험이 함께 규칙을 지킨다.
6. 같은 사건 안 상쇄 leg 진단 SQL ①(반대 부호 leg 쌍)과 ②(사건 종류별 leg 계약 대조)는 영구 객체 없이 SV-05에서 측정한 뒤 독립 전수 검증 편입을 판단한다. ③(전표 수량 대조)은 사건 종류별 전표 대응표가 생긴 뒤 다시 본다.

### D2. 최소 추가 객체는 4표, 대상 통제는 불일치 OPEN 행으로 표시한다

기존 `WORK_EVENT`·`STOCK_LEDGER`는 커밋 순서와 완료 표시를 담지 못해 재사용하지 않는다. 기존 업무 표에 컬럼을 넣는 안은 변경 범위가 커서 채택하지 않는다.

| 표 | 역할 | 키·인덱스(초안) |
|---|---|---|
| `STOCK_CHANGE` | 변경 명단. 명령이 바꾼 키 한 행 | PK `change_id`(IDENTITY). `UNIQUE(command_id,key_type,key_id)`. 부분 인덱스 `(key_type,key_id) WHERE done_at IS NULL` |
| `STOCK_CHECK_CLAIM` | 담당 배정(선점). 키당 1행, 만료 시각·시도 횟수·상태(`ACTIVE`/`STUCK`) | PK `(key_type,key_id)` |
| `STOCK_BASELINE` | 확인된 잔액. 키당 마지막으로 검증된 수량과 기준일 | PK `(key_type,key_id)` |
| `STOCK_DISCREPANCY` | 불일치 장부. 기대·실제·차이·근거·지문·상태 | PK `discrepancy_id`(IDENTITY). 부분 유일 `(key_type,key_id) WHERE status='OPEN'` |

별도 통제 표(5번째)는 두지 않는다. "대상 통제 중"은 해당 키의 `STOCK_DISCREPANCY` OPEN 행 존재로 판단한다. DDL 초안은 부록 A다.

### D3. 담당 배정 규칙

- 선점 순서는 `(key_type,key_id)` 오름차순, 한 번에 100키(교착 방지).
- 선점 만료는 5분. 만료된 선점은 다른 작업자가 가져간다. 완료·실패 저장은 선점이 아직 내 것이고 만료 전일 때만 성공한다(펜싱, SV-T05-03과 `t05_own_expired_lease_cannot_complete`).
- 살아 있는 선점(만료 전)이 있거나 `STUCK`인 키는 선점 대상에서 뺀다. 그래야 대기 150키에서 작업자 1이 100키를 잡은 뒤 작업자 2가 나머지 50키를 가져간다.
- 같은 키의 선점 시도가 5회에 이르러 만료되면 선점 행의 상태를 `STUCK`으로 바꾸고 더 이상 자동 선점하지 않는다. 사람이 원인을 보고 상태를 풀어야 한다. `STUCK`은 "대사를 끝내지 못함"이고 불일치 장부에는 올리지 않는다. 불일치 장부는 "수량이 틀렸다"만 담는다. 한 키에 `STUCK`과 `MISMATCH`가 함께 있을 수 있다.
- 대사를 완료하면 해당 선점 행을 삭제한다(시도 횟수가 다음 회차로 넘어가지 않게).
- 읽은 변경 행만 완료로 표시한다. 처리 중 새로 들어온 같은 키 행은 다음 회차에 남는다(워터마크 없음).

### D4. 확인된 잔액(기준점)은 마감된 업무일 기준으로만 만든다

- 기준점은 `be_period.status='CLOSED'`인 업무일 경계에서만 만든다. 마감된 날에는 효력일이 그 이하인 새 사건이 생기지 않으므로 기준이 흔들리지 않는다.
- 기준점 생성은 전수 누적 검산이 통과한 키에 한해 한 문장으로 한다(P03-04 `save_close`와 같은 조건). 그 뒤 효력일의 변경은 변경 명단에 쌓인다.
- 남은 확인: 기준점 생성 중 열린 업무일 명령과의 겹침(P08 업무일 잠금 방식과 함께), 기준점 세대 교체 주기. 구현 전 시험으로 확인한다.

### D5. 허용 지연: 시작값 15분 대사, 30분 경보 (업무 한도 확정 대기)

- 시작값: 변경 커밋 뒤 15분 이내 대사, 가장 오래된 미처리 변경 행이 30분을 넘으면 경보.
- **업무상 한도는 사용자 확정 대기다.** 근거 규모: 일 100만 건이면 분당 약 700건, 15분이면 명단에 최대 약 1만 건이 쌓인다. 실제 처리 여유는 SV-05에서 측정한다.

### D6. 기존 실시간 검산 유지와 복귀 조건

1. 변경분 대사가 구획 `allocated_qty`와 통제키(`stock_avail_ctrl`)까지 덮기 전에는 엔진 `verify`, STAGE_DRIFT·CLAIM_HISTORY·BALANCE 차단, 오류 뷰(`v_invariant_errors` 등)를 줄이거나 끄지 않는다. 지금은 두 값의 변조를 오류 뷰만 잡는다(SV-03 §6).
2. 병행 기간에는 기존 판정이 업무 결과를 정하고, 새 판정은 비교 기록만 남긴다(SV 작업서 SV-04).
   독립 전수 검증은 변경 명단과 무관하게 주기적으로 돌린다. 주기 값은 SV-05 측정(전수 시간, 부하)으로 정하며, 정하기 전에는 마감일 전수 검산(`close_day`)을 그 역할로 유지한다.
3. 대체가 승인된 경로라도 다음 중 하나면 그 경로는 기존 실시간 검산으로 복귀하고 미처리 키와 불일치 기록을 보존한 채 영향 기간을 재대사한다.
   - ① 가장 오래된 미처리 변경이 허용 지연 초과
   - ② 선점 표에 `STUCK` 상태 키가 있음
   - ③ 독립 전수 검증이 변경 명단에 없던 불일치를 발견(등록 누락 신호)

### D7. 불일치 처리: 자동 기록, 차단은 나중, 해제는 재고관리자 승인

- 불일치는 대사 작업자가 자동으로 `STOCK_DISCREPANCY`에 기록한다. 같은 실행·대상·규칙의 결과는 중복 등록하지 않는다(같은 결과는 재생, 다른 결과는 충돌).
- 출하·피킹 차단이나 전체 변경 차단은 SV-05 측정과 차단 정책 승인 뒤에 엔진 거절 코드로 연결한다. 그 전에는 표시만 한다.
- 해제는 재고관리자 승인으로만 한다(POL-09: 불일치 등록 → 원인 분석 → 승인 → 정정 사건 → 재대사 통과). 작업자나 대사 작업자는 원장·현재량을 직접 고치지 않는다.

## 승인 전 정리 항목 (SV-05·06 독립 검토 반영 · 2026-12-20)

[검토서](../70-review/claude/PRJ-001-SV-05-06-Design-Review-001.md) 기준이다. 이 절은 승인 조건의 점검표이며 결정이나 구현 승인이 아니다. ADR 상태는 `draft`로 둔다.

| # | 정리 항목 | 상태 | 승인 전 필요한 것 |
|---|---|---|---|
| 1 | **본문이 두 방향을 섞고 있다.** 맨 위 "최신 결정"은 이력 직접 대사, D1~D7·부록 A는 이전 4표(명단·선점) 안이다("현행 구현 지시에서 제외"로 표시만 됨) | 미정리 | D1~D7을 현행 방향(이력 직접 대사, 공통 마감, 일·월 분리)으로 다시 쓰고 사용자 검토. [SV-06 합계 검산 설계](../25-model/PRJ-001-SV-06-Balance-Check-Design.md)도 "이력 직접 대사 방향으로 정리해 승인한 뒤"를 조건으로 적었다 |
| 2 | 불일치 해소 규칙(R-01): 해소 판정이 사건 없는 키를 못 봐 고치지 않고 해소됨 | **수정 완료**(lab, `resolve_diffs!`가 `:full` 범위로 재검사) | D7에 "해소 = 그 키의 전체 범위 재검산 통과"를 명시. 엔진·영구 표 구현 때 같은 규칙으로 시험 |
| 3 | 마감 차단의 범위(R-04): 마감 단독은 I3~I7을 통과시키고 마감+독립 전수만 막는다 | **사용자 확인 필요**(SV-06 Q6) | "마감 차단"에 독립 전수를 포함하는지와 그 주기 확정 |
| 4 | 독립 전수 주기와 `:keys` 범위의 한계: 사건 없는 키의 직접 변경은 운영형 대사가 못 본다 | 주기 미확정(SV-06 Q2는 "주기 합의"까지) | 전수 주기와 비용 한도 확정. 규모 비용은 P08 |
| 5 | 소급 사건 판정이 서로 다른 시계를 비교한다(R-06) | **미시험**(코드 분석) | 한 시계로 통일하거나 마감 시점 스냅샷 근거를 쓰는 안과 PostgreSQL 두 세션 시험 |
| 6 | 마감 전체 경로(`close!`: 검증 + 저장 + 지문 + 소급 판정) 규모 비용(R-07) | **미측정** | P08에서 같은 입력 가정표로 측정 |
| 7 | 합계 검산 대체안의 기준 수치(R-03) | **정리 완료**([재측정](../50-results/PRJ-001-SV-06-Balance-Remeasure.md)): 절댓값 대신 비율(A=1, A′ 0.63, B′ 0.54, C 0.49)로 인용 | 대체는 별도 승인·그림자 병행 후. 비교 기준 데이터에 구획 비중·VACUUM 상태·웜/콜드·반복 분포를 함께 기록 |
| 8 | 검증 환경 사전 점검(R-02) | **추가 완료**(xmin 시험 3건이 외부 열린 트랜잭션을 밝히며 실패) | 공유 서버 시험 시 이 점검 사용 |
| 9 | R3(⑥ 대체) 표에 반입 문서 경로가 빠짐(R-05) | 미반영 | R3 채택 시 문서 경로(`receipt_document.rb`)의 ⑥과 `BASIS` 선행 방어를 표에 추가 |
| 10 | 규모(현재고 500만·콜드 읽기·PostgreSQL 16 Linux) | 미실행 | P08과 함께 |

승인할 때의 범위: 이 ADR을 승인해도 영구 표·인덱스, 엔진 등록 코드, 검산 대체, 차단 연결은 아래 "별도 승인 대상"에서 각각 따로 승인한다.

## 별도 승인 대상 (이 ADR 승인과 무관하게 각각 승인이 필요)

| 항목 | 지금 상태 | 승인 뒤 할 일 |
|---|---|---|
| 영구 표 4개와 인덱스(부록 A) | 초안만. `app/prj001/db`, `db_pg`에 넣지 않음 | 물리 설계 승인 → DDL·EX-007 영향 표·복구 SQL 확정 |
| 엔진 안 변경 등록 코드(D1-2) | 없음. 엔진 소스 불변 | 엔진 변경 승인 → 등록·`:command` 규칙 시험·SQL 수 회귀 |
| 기존 실시간 검산을 변경분 대사로 대체 | 하지 않음. 현행 검산 유지 | D6-1 충족, SV-05 측정, 경로별 승인 |
| 차단 연결(D7) | 표시만 | 차단 범위·거절 코드·해제 절차 승인 |
| 허용 지연 한도 확정(D5) | 시작값만 | 사용자 업무 한도 결정 |

## 바뀌지 않는 것

엔진(`app/prj001/lib`), DDL(`app/prj001/db`, `db_pg`), `app/wms`, CI, `harness.yml`, 기존 시험, `app/labs/p03_04`, `app/labs/sql_verification`. 트리거를 쓰지 않는다(ADR-DEV-004). ADR-DEV-019의 세 단계 구조와 ADR-DEV-021의 STALE_SCOPE 규약은 그대로다.

## 기각한 대안

| 대안 | 기각 이유 |
|---|---|
| B 원장 번호 이후 읽기 | 역순 커밋 누락(SV-T05-01 실제 재현) |
| C xmin 단독 | PostgreSQL 전용, 장기 트랜잭션 하나가 전체 대사를 늦춤, xid 순환·동결 한계 |
| 정책 객체 훅에 등록 | 정책 객체를 넘기지 않는 호출(legacy Proc, 엔진 직접 호출, 배치)이 등록을 조용히 건너뜀 |
| 기존 업무 표 컬럼 추가 | 업무 표 변경 범위가 커지고 완료 표시 갱신이 업무 행 잠금과 겹침 |
| 통제 전용 5번째 표 | OPEN 불일치 행으로 같은 정보를 표현할 수 있음 |

## 경계 / 알려진 결과

- **업무 경로 비용**: 재고 변경 명령마다 INSERT 1건(키 수만큼 행). SQLite EX-007 기준 +1.5%. PostgreSQL 부하 영향은 SV-05·P08에서 측정한다.
- **놓치는 범위가 남는다**: 변경 명단 밖 직접 변조와 기준일 이전 재작성은 독립 전수 검증만 잡는다. 같은 사건 안 상쇄 leg는 진단 SQL 편입 전까지 어느 검산도 잡지 못한다. 엔진 밖 직접 SQL 변경은 등록되지 않는다(POL-10이 임의 SQL을 금지).
- **통제키 키 모양**: `stock_avail_ctrl`은 (창고, 화주, 상품) 복합키라 `key_id` 단일 열에 담기지 않는다. 통제키를 대사 대상에 넣는 방법(열 추가 또는 대리키)은 D6-1 충족을 위한 후속 설계 항목이다.
- **CI**: CI의 PostgreSQL 작업은 `pg_engine,pg_rails`만 실행해 `sv03_pg`가 돌지 않는다(SV-03 Low). SV-04 구현 PR에서 편입 여부를 정한다.
- **SQLite와 PostgreSQL 차이**: SQLite는 쓰기 직렬이라 역순 커밋이 생기지 않는다. 누락·선점 경합 판정은 PostgreSQL 두 세션 시험으로만 한다. 부분 인덱스는 둘 다 지원한다.
- 다시 검토할 조건: SV-05에서 등록 비용이나 대사 적체가 기준을 넘을 때, 진단 SQL 오탐이 EX-007 밖에서 나올 때, P08 업무일 잠금 방식이 바뀔 때.

## 부록 A. DDL 초안 (PostgreSQL 16, 적용하지 않음)

번호는 [ADR-DEV-018](ADR-DEV-018-P07-PostgreSQL.md) Q4에 따라 자동 PK 표만 IDENTITY로 둔다. 수량은 `numeric(18,3)`(ADR-DEV-005). SQLite판은 IDENTITY 대신 `INTEGER PRIMARY KEY AUTOINCREMENT`, `timestamptz` 대신 `text`를 쓰고 부분 인덱스 구문은 같다. 키 종류 값은 SV-03 실험(`sv03_lab.rb`)과 같은 `SLICE`, `COMMIT`, `HOLD`(보류 대상 구획)로 시작하고 네 표가 같은 체크 제약을 쓰며 통제키는 위 경계 항목에서 정한다.

```sql
-- 초안: app/prj001/db*, 마이그레이션에 넣지 않는다. 물리 설계 승인 뒤 확정.
create table stock_change (
  change_id   bigint generated always as identity primary key,
  command_id  bigint not null references command_receipt(command_id),
  key_type    text   not null check (key_type in ('SLICE','COMMIT','HOLD')),
  key_id      bigint not null,
  captured_at timestamptz not null default current_timestamp,
  done_at     timestamptz,
  done_by     text,
  constraint uk_stock_change unique (command_id, key_type, key_id));
create index ix_stock_change_pending on stock_change (key_type, key_id) where done_at is null;

create table stock_check_claim (
  key_type    text not null check (key_type in ('SLICE','COMMIT','HOLD')), key_id bigint not null,
  claimed_by  text not null,
  lease_until timestamptz not null,           -- 선점 + 5분
  attempts    integer not null default 1 check (attempts >= 1),
  status      text not null default 'ACTIVE' check (status in ('ACTIVE','STUCK')),
  primary key (key_type, key_id));

create table stock_baseline (
  key_type   text not null check (key_type in ('SLICE','COMMIT','HOLD')), key_id bigint not null,
  as_of_day  date not null references be_period(business_day),  -- CLOSED 업무일만(작업자가 확인)
  qty        numeric(18,3) not null,
  hold_qty   numeric(18,3),                    -- HOLD 키만
  primary key (key_type, key_id));

create table stock_discrepancy (
  discrepancy_id bigint generated always as identity primary key,
  key_type    text not null check (key_type in ('SLICE','COMMIT','HOLD')), key_id bigint not null,
  base_day    date,
  cause       text not null,                   -- MISMATCH, BASELINE_MISSING, BASELINE_STALE 등(대사 미완료 STUCK은 선점 표)
  expected    numeric(18,3), actual numeric(18,3), delta numeric(18,3),
  evidence    text,                            -- 근거 사건 번호 목록
  fingerprint text not null,
  status      text not null default 'OPEN' check (status in ('OPEN','RESOLVED')),
  found_at    timestamptz not null default current_timestamp,
  found_by    text not null,
  resolved_at timestamptz, resolved_by bigint, resolution_event_id bigint references work_event(event_id));
create unique index uk_stock_discrepancy_open on stock_discrepancy (key_type, key_id) where status = 'OPEN';
```

선점 SQL 골격(SV-03 `lab_claim`과 같은 규칙. PostgreSQL 16에서 대기 150키, 작업자 w1→w2→w3 순서로 실행해 100/50/0키 선점, `STUCK` 키는 다른 작업자가 가져가지 않음을 확인):

```sql
insert into stock_check_claim (key_type, key_id, claimed_by, lease_until)
select p.key_type, p.key_id, :worker, now() + interval '5 minutes'
  from (select distinct c.key_type, c.key_id from stock_change c
         where c.done_at is null
           and not exists (select 1 from stock_check_claim k
                            where k.key_type = c.key_type and k.key_id = c.key_id
                              and (k.lease_until >= now() or k.status = 'STUCK'))
         order by c.key_type, c.key_id limit 100) p
 where true   -- on conflict 구문 해석 모호성 방지(SQLite 필수, PostgreSQL 무해)
on conflict (key_type, key_id) do update
   set claimed_by = excluded.claimed_by, lease_until = excluded.lease_until,
       attempts = stock_check_claim.attempts + 1
 where stock_check_claim.lease_until < now() and stock_check_claim.status = 'ACTIVE';

-- 시도 5회째가 만료된 선점은 STUCK으로 올린다(별도 문장, 작업자 주기 시작 때)
update stock_check_claim set status = 'STUCK' where attempts >= 5 and lease_until < now() and status = 'ACTIVE';
-- 대사 완료 시 같은 트랜잭션에서
delete from stock_check_claim where key_type = :k and key_id = :i and claimed_by = :worker and lease_until >= now();
```

SQLite판은 `now()` 대신 SV-03처럼 바인드한 시각 문자열을 쓰고, 위 `where true`는 `INSERT … SELECT … ON CONFLICT`의 구문 해석 때문에 필수다.

복구: 네 표는 업무 표를 참조만 하고 업무 표가 이 표를 참조하지 않는다. 대사를 멈추면 업무는 기존 실시간 검산으로 계속된다. 표 삭제는 역순(`stock_discrepancy`, `stock_baseline`, `stock_check_claim`, `stock_change`)으로 한다. 마이그레이션·복구 SQL 확정본은 물리 설계 승인 뒤 작성한다.

## 부록 B. 사용자 질문과 답 (SV-03 결과서 13절)

| # | 질문 | 답(2026-12-19 "추천대로") | 이 ADR |
|---|---|---|---|
| 1 | 변경 포착 방식 | A를 엔진 안에, D 보조 검토, B 기각, `:command` 규칙은 ADR·시험, 진단 ①② SV-05 측정 | D1 |
| 2 | 기존 표 재사용·최소 객체 | 새 표 4개, 차단 표시는 불일치 OPEN 행 | D2, 부록 A |
| 3 | 선점 순서·만료·재시도 | 번호순 100개, 5분 만료, 5회 실패 시 STUCK | D3 |
| 4 | 최초 기준점 | 마감된 업무일 기준으로만 | D4 |
| 5 | 허용 지연 | 15분 대사, 30분 경보(시작값, 업무 한도 확정 대기) | D5 |
| 6 | 기존 검산 복귀 | 할당량·통제키를 덮기 전 기존 검산 유지, 복귀 조건 ①②③ | D6 |
| 7 | 차단·해제 권한 | 자동 기록, 차단은 SV-05 뒤, 해제는 재고관리자 승인 | D7 |

2026-12-25 사용자 결정: 대용량 테스트는 지금 하지 않는다. 개발이 전부 완료되고 일반 테스트를 마친 뒤에 실시한다. 미실행으로 남긴 규모(현재고 500만·콜드 읽기) 시험에 적용한다.
