---
id: SV-04-CLOSE-001
project: PRJ-001
status: draft
date: 2026-12-19
baseline: 0b21d94a1c17d54c09beefc168056c7d6a61875b
---
# A7 재고 엔진과 공통 마감재고·불일치 관리

> 이전 통합안의 기록이다. 현재 기준은 [일·월마감 분리 모델](../25-model/PRJ-001-SV-04-Daily-Monthly.md)과 [분리 시험](../50-results/PRJ-001-SV-04-Daily-Monthly-result.md)이다.

**구조 결정** A7에서 업무를 처리하고 공통 마감자료를 일재고·월말재고·과거 조회·대사의 기초로 공유한다. 불일치 처리는 별도로 추적한다. [이력 직접 대사](../50-results/PRJ-001-SV-04-History-Reconciliation.md)를 유지한다. **구현 제안**은 기존 BE_PERIOD 재사용과 신규 STOCK_CLOSE, STOCK_DISCREPANCY 두 표다. 희소 저장, 열과 인덱스, 마감 순서와 오류 차단 범위는 물리 승인 전이다. [실험과 재현 코드](../50-results/PRJ-001-SV-04-Common-Close-result.md)

## 1. 책임과 데이터 흐름

```mermaid
flowchart TD
  A[COMMAND_RECEIPT] --> B[WORK_EVENT]
  B --> C[STOCK_LEDGER]
  B --> D[STOCK_HOLD 보류와 해제]
  C --> E[기초와 이후 증감 집계]
  D --> E
  F[STOCK_CLOSE 직전 검증 잔량] --> E
  G[STOCK_SLICE · STOCK_COMMITMENT] --> H[동일 시점 대조]
  I[STOCK_AVAIL_CTRL] --> H
  E --> H
  H -->|불일치| J[STOCK_DISCREPANCY]
  H -->|마감 검증 통과| K[BE_PERIOD와 마감 상세 동시 확정]
  K --> L[일별 잔량 · 월말 잔량 · 다음 대사 기초]
```

화살표는 처리 흐름이다. BE_PERIOD는 기존 업무일 통제 표다. A7 7개와 신규 2개는 이 설계 범위의 수이며 전체 WMS 테이블 수와 다르다. 별도 변경 명단, 선점, 검증 전용 기준점, 월별 복사본은 만들지 않는다. 실시간 명령에 마감 상세 INSERT를 추가하지 않는다.

## 2. 관계와 식별자

```mermaid
erDiagram
    BE_PERIOD ||--o{ STOCK_CLOSE : contains
    STOCK_SLICE o|--o{ STOCK_CLOSE : physical
    STOCK_COMMITMENT o|--o{ STOCK_CLOSE : commitment
    BE_PERIOD ||--o{ STOCK_DISCREPANCY : detected
    WORK_EVENT o|--o{ STOCK_DISCREPANCY : correction
    STOCK_CLOSE {
        date close_day FK
        bigint slice_id FK
        bigint commitment_id FK
        decimal on_hand_qty
        decimal hold_qty
        decimal open_qty
        bigint close_id PK
    }
    STOCK_DISCREPANCY {
        bigint discrepancy_id PK
        date business_day FK
        string target_type
        string rule_code
        decimal expected_qty
        decimal actual_qty
        string status
        bigint correction_event_id FK
    }
```

### STOCK_CLOSE · 검증된 기말 잔량

|항목|제안 및 제약|
|---|---|
|저장 단위|업무일의 재고구획 1개 또는 확보 1개의 기말 잔량. 두 FK 중 정확히 하나만 채운다.|
|PK·FK|close_id PK, close_day → BE_PERIOD.business_day, slice_id → STOCK_SLICE, commitment_id → STOCK_COMMITMENT. 과거 키 삭제·다른 의미로 재사용 금지.|
|구획 행|on_hand_qty와 hold_qty 필수, open_qty NULL. 보류량은 해당 구획 미해제 합계다.|
|확보 행|open_qty 필수, 나머지 수량 NULL. 미할당 예약도 commitment_id로 저장한다. 확보 단계나 소속 구획을 바꿀 때는 이력을 보존하는 식별자가 필요하다.|
|자료형·중복 방지|수량 numeric(18,3), 음수 금지. slice_id가 있는 행에 UNIQUE(slice_id,close_day), commitment_id가 있는 행에 UNIQUE(commitment_id,close_day). 날짜별 대량 접근 인덱스는 실측 후 정한다.|
|보관 규칙|최초 검증 때 알려진 키 전부를 저장한다. 이후에는 직전 기말과 달라진 값 및 신규 키만 저장한다. **0으로 바뀐 행도 저장**한다. 오늘 증감이 있었어도 기말이 같으면 상세를 생략할 수 있다. 수불 내역은 원장에 남는다.|

기존 BE_PERIOD의 CLOSED는 쓰기 통제 상태다. 별도 검증 완료 시각, 직전 검증일, 예상 상세 수와 검증 지문을 같은 표에 추가하는 안을 제안한다. 상세와 표식을 원자적으로 공개한다. 거래 없는 날도 검증 완료와 상세 0행을 기록한다. 헤더 유실, 상세 누락, 이전 원장 재작성은 [P03-04-A](../50-results/PRJ-001-P03-04-A-result.md)의 기준점 무결성 원칙에 따라 검증 실패로 다룬다. 매 조회에서 전체 지문을 재계산하는 비용은 별도 측정한다.

### STOCK_DISCREPANCY · 규칙별 불일치 한 건

|항목|제안 및 제약|
|---|---|
|대상|discrepancy_id PK. business_day는 최초 탐지 업무일 FK. SLICE와 HOLD는 slice_id, COMMIT은 commitment_id, CTRL은 warehouse_id·owner_id·product_id 전체를 참조한다. 대상별 열 조합을 CHECK로 제한한다.|
|원인과 증거|rule_code, base_day, expected_qty, actual_qty, 차이=실제−기대, found_at, found_by, last_seen_at, 원인·관련 사건·검사 시점과 지문. 행 누락은 수량 0과 분리한다.|
|중복 방지|대상 종류별 미해결 부분 유일키에 대상 전체와 rule_code를 포함한다. 업무일을 넘겨도 같은 미해결 건은 재사용한다. 최초 증거를 유지하고 재탐지·조치 내역은 기존 감사 체계의 보존 능력을 확인한 뒤 연결한다.|
|조치|OPEN → 원인 분석 → 승인 → 정정 근거 확인 → 재검산 성공 → RESOLVED. 승인자·시각, correction_event_id FK, 전후 값, 해제자·시각을 남긴다. 실물 차이는 실사로 보낸다. 승인 없는 자동 수정 금지.|

[POL-07·09](../30-decisions/ADR-DEV-003-WMS-Policies.md)를 적용한다. 대사 실패·잠금 시간 초과는 배치 실패로 구분한다. 미해결 건이 있으면 해당 범위의 마감 확정을 보류하는 안이며 전체 출하 차단은 별도 결정이다. 마감 실패 롤백으로 불일치 증거가 사라지지 않게 오류 등록을 커밋하고 마감은 미확정으로 두는 경로가 필요하다.

## 3. 일재고·월말재고·수불부·대사

- 검증 완료일 D의 잔량은 대상별 D 이하 최신 상세 한 건이다. 일자별 SUM을 하지 않는다. 첫 행 이전이거나 키가 없으면 생성 이력과 기초를 확인한다. 검증되지 않은 날짜는 확정값으로 표시하지 않는다.
- 월말도 같은 조회에 월말일을 넣는다. 월말에 거래가 없어도 직전 값을 이어받는다. 별도 회계 월마감 승인·결산 잠금은 이 구조로 자동 충족되지 않는다.
- 수불부의 기초는 시작일 직전 확정 잔량, 입출고·이동·조정은 해당 기간의 사건 유형과 원장 부호별 합계다. 내부 이동은 출발·도착 구획에 각각 표시하고 창고 전체 순증감에서 상계한다. 미할당 예약은 물리 수불에서 제외한다.
- 대사는 연속 검증일 D를 정한 뒤 같은 스냅샷에서 최신 기초와 D 이후 전체 증감을 합친다. 구획 현재고는 on_hand_delta, 확보별 잔량은 commitment_delta를 쓴다. 보류는 WORK_EVENT.hold_qty_delta와 STOCK_HOLD를 연결한다. 현재고와 확보를 한 번에 조인해 중복 합산하지 않는다. 할당은 구획에 연결된 전체 유효 확보, 미할당은 창고·화주·상품별 미할당 확보 합계와 대조한다. 할당량과 미할당 통제량은 별도의 마감 잔량으로 중복 저장하지 않는다.
- 다음 SQL은 검증된 요청일의 단일 구획 조회 예다. 상태·무결성 확인을 통과한 범위에서 사용한다. 전체 500만 키는 집합 조회와 실행계획 비교가 필요하다.

```sql
SELECT close_day, on_hand_qty, hold_qty
  FROM stock_close
 WHERE slice_id = :slice_id AND close_day <= :verified_day
 ORDER BY close_day DESC
 LIMIT 1;
```

## 4. 마감 경계와 복구

1. 단일 배치 실행을 보장한다. D일 거래가 끝날 때까지 업무일 통제와 진행 중 거래를 조율한다. 최초안에서는 D+1 반영 전에 D를 검증한다. 이미 이후 실적이 있다면 현재고를 D로 복사하지 않고 중단한다. 이력 기반 재구축은 별도 시험 후 적용한다.
2. 같은 시점의 원장·보류·현재값을 대조한다. 변경 키 이외의 직접 수정은 별도 전수 검산을 유지한다. 번호 최댓값을 처리 경계로 삼지 않는다. 오류 시 증거를 보존하고 검증일은 전진시키지 않는다.
3. 정상일 때만 상세와 검증 완료 표식을 함께 커밋한다. 재시작 시 완료·지문이 맞으면 재사용하고 미완료는 직전 검증점부터 다시 계산한다. 소급 정정이 허용되면 영향을 받는 이후 기준점도 무효화한다.
4. 최초 전환은 복구 가능한 시험 DB에서 기초·누계·잔량과 이전 마감 이력을 검증한다. 실제 마이그레이션·복구 SQL은 승인 뒤 작성한다. 검증 실패 시 기존 실시간 검산을 유지하고 불완전한 기준점은 조회에서 제외한다.

## 5. 남은 검증

[기존 일별 실험](../../app/labs/p03_04/daily.rb)의 구획·확보 별도 상세와 달리 한 표를 제안한다. 장점은 공통 기준과 단일 마감 절차다. 비용은 대상별 제약, 희소 상세의 최신행 검색, 마감 중 잠금 시간이다. 월말 전체 조회가 느리면 같은 표에 월말 전체 기준점을 두는 후보를 비교한다. 창고별 달력, 이력 불변성, 500만 구획과 일 신규 통합원장 100만 행에서의 시간·저장량, 마감 중 새 거래, 실제 감사 경로와 정정 권한은 미검증이다. [기존 데이터 정의](../../app/prj001/db_pg/01_schema.sql)와 승인 범위를 대조한 뒤 확정한다.
