# PRJ-001 재고 데이터 모델 독립 검토

Dec 13, 2026 · @송명근

## 검토 범위와 표기 규칙

이 검토는 첨부된 요약 v0.1(약 630줄)만을 근거로 한다. BR-001\~371 원문과 약 60개 엔터티 전체 ERD는 받지 못했으므로, 요약에 없는 규칙은 "있다/없다"를 단정하지 않는다.

| 표기 | 뜻 |
| --- | --- |
| **\[확인불가\]** | 요약에 근거가 없어 BR 원문이나 원본 ERD 확인이 필요한 사항 |
| **\[정책미정\]** | 데이터 모델이 아니라 업무·회계 정책이 결정해야 하는 사항 |
| **\[미측정\]** | 성능·용량 판단으로, 실측 전에는 가설일 뿐인 사항 |
| **\[문서\]** | Oracle 19c 공식 문서에서 직접 확인한 동작 (링크 첨부) |
| **\[추론\]** | 문서에 근거하지 않은 검토자의 판단 또는 일반적 경험 |
| **\[실행\]** / **\[미실행\]** | 제시한 SQL을 실제 DB에서 실행했는지 여부 |

심각도는 원문 체계를 따른다. **P0**는 재고 수량이 틀리거나 이중 반영될 수 있는 결함, **P1**은 업무 모델·확장성 결함, **P2**는 물리 설계·운영 문제다.

이 검토는 이 프로젝트의 학습용 한빛몰/이천 1센터 22테이블 모델과는 별개다. 비교가 도움이 되는 곳에서만 짧게 언급한다.

## 핵심 결론

**판정: 원장 중심 사고방식과 업무 규칙의 방향은 맞지만, 재고를 식별하는 구조가 과하게 쪼개져 있고 소유권(화주)·단위·핸들링유닛처럼 재고의 정체성을 바꾸는 차원이 빠져 있다.** 학습 모델로서는 수준이 높고, 운영 모델로서는 V1에서 걷어낼 것이 많다.

**그대로 가져갈 강점**

- 이벤트(WORK\_EVENT)와 원장 행(STOCK\_LEDGER)의 분리, (EVENT\_ID, LEG\_NO) 복합키, 원장 INSERT 전용과 역수불 정정.
- 현재고를 원장과 같은 트랜잭션에서 `qty = qty + :delta`로 갱신한다는 원칙.
- 예약과 할당을 이중 차감하지 않는다는 규칙, 이동 중 재고를 회사 보유에 포함하고 가용에서 빼는 규칙.
- 공식 마감본과 계산용 기준점을 구분해야 한다는 문제 인식, 0 재고와 미집계의 구분.

**바꿔야 할 핵심 6가지**

| # | 심각도 | 문제 | 권장 |
| --- | --- | --- | --- |
| 1 | P0 | 재고 업무키에 소유자(화주/법인)가 없음 | STOCK\_SLICE 업무키에 OWNER\_ID를 V1부터 포함 |
| 2 | P0 | 원장 조회가 EVENT\_POSTING 상태 조인에 의존 (V\_POSTED\_MOVEMENT) | 원장에는 반영 완료된 효과만 INSERT, 상태로 원장을 거르지 않음 |
| 3 | P0 | 마감 승인과 과거 귀속 수불이 동시에 커밋되는 경쟁 미해결 | 센터별 수불 게이트(공유/배타 잠금)와 귀속일 결정 규칙 |
| 4 | P1 | IDENTITY·SLICE·RECEIPT\_LAYER·RESTRICTION\_SET·POOL 5단 구조 | SLICE 하나(소유자+위치+상품+LOT+재고상태)로 통합, 제한은 HOLD 행, 반입층은 정책형 옵션 |
| 5 | P1 | Serial을 재고 식별 단위로 둠 | Serial은 SERIAL\_UNIT이 현재 구획을 1개만 가리키는 구조로 분리 |
| 6 | P1 | 일재고 파생 테이블 6종(FULL·SPARSE·HIST·CARRY·CHECKPOINT·SUMMARY) | 상태(기말)가 아니라 흐름(수불)을 저장: 월 기준점 + 일별 수불요약(방식 D), V1은 월 기준점 + 원장(방식 C) |

가장 중요한 설계 원칙 하나를 꼽자면, **파생 테이블은 상태(잔량)보다 흐름(증감)을 저장하라**는 것이다. 흐름은 더하기가 되므로 소급 정정이 들어와도 해당 일자 한 행만 고치면 되고, 상태를 저장한 희소 일재고는 그 이후 모든 행을 다시 써야 한다. 8번·9번 항목의 결론이 모두 이 원칙에서 나온다. \[추론\]

**확인할 수 없는 것:** BR 원문이 없어서 예약 우선순위, 음수재고 허용, 검수 불합격품의 소유권, 재마감 회계정책은 판단하지 않았다. 모든 성능 비교는 행 수 기반 추정이며 \[미측정\]이다.

## 1. 업무 요구사항과 규칙의 누락·오류

요약에 담긴 규칙(반입 분할, 예약/할당 비이중차감, 이동 중 재고, 재실사 비합산, 제한 복수사유)은 대부분 타당하다. 문제는 **틀린 규칙보다 빠진 차원**이다. 아래 다섯 가지는 나중에 추가하면 재고 업무키가 바뀌어 원장·마감 전체를 이관해야 하므로 V1 전에 결정해야 한다.

### F-01 재고 소유자(화주·법인) 차원 누락 — P0

- **기존 설계:** STOCK\_SLICE UK = 식별+위치+반입층+품질+제한집합. 소유 주체 없음. R14에서 질문으로만 제기.
- **문제점:** 같은 위치·상품·LOT에 서로 다른 소유자의 재고가 섞이면 수량을 구분할 수 없다. 3PL 화주, 공급사 위탁재고, 검수 불합격품(아직 공급사 소유), 법인 간 이동이 모두 여기에 걸린다. 회사 보유재고 합계(문서의 "총보유 105")가 소유권 기준으로 틀린다.
- **샘플:** 인천 A01, P005, L001에 자사 30개와 공급사 S01 위탁 20개가 있다. 현 모델은 구획 하나 50개. 출고 30개를 할당할 때 위탁분을 쓰면 매입 전표 없이 공급사 재고를 판매한 것이 된다.
- **개선안:** STOCK\_SLICE 업무키에 `OWNER_ID`(PARTY FK, NOT NULL)를 넣는다. 단일 화주 센터는 기본 소유자 1건으로 운영하면 비용이 거의 없다. 소유권 변경(위탁→매입)은 이동 없이 `OWNER_CHANGE` 이벤트의 -Q/+Q 두 레그로 표현한다.
- **개선 ERD:** `PARTY ||--o{ STOCK_SLICE : owns` (12장 V1 ERD에 반영).
- **개선 SQL:** 3번 항목 F-12의 STOCK\_SLICE DDL에 포함. \[실행 결과는 해당 장에 표기\]
- **장단점:** 구획 수가 소유자 수만큼 늘 수 있다(단일 화주면 동일). 대신 3PL·위탁·ERP 법인 확장 시 업무키 재설계가 없다.
- **검증:** 같은 위치·LOT에 소유자 2명 반입 → 구획 2개, 할당 시 다른 소유자 재고가 선택되지 않는지 테스트.

### F-02 단위(UOM)와 수량 정밀도 미정 — P1

- **기존 설계:** SIGNED\_QTY NUMBER(18,3). 기준단위·포장단위는 R19 질문으로만 존재.
- **문제점:** 원장 수량의 단위가 정해지지 않으면 BOX로 입고하고 EA로 출고할 때 같은 원장에 다른 단위가 섞인다. Serial 상품에 0.5 같은 수량이 들어가도 막을 장치가 없다.
- **샘플:** P005 1BOX=12EA. 입고 +10(BOX), 출고 -30(EA)을 같은 구획에 기록하면 잔량 -20이 된다.
- **개선안:** 원장·현재고·마감은 항상 **상품의 기준단위(BASE\_UOM)** 로만 저장한다. 업무 전표는 입력단위와 환산계수를 별도로 보관한다. PRODUCT에 `QTY_SCALE`(소수 자리수)를 두고 엔진에서 검증한다. Catch Weight(중량 변동 상품)는 \[정책미정\]으로 V2에 둔다.
- **SQL:** `PRODUCT.BASE_UOM VARCHAR2(10) NOT NULL`, `PRODUCT_UOM(PRODUCT_ID, UOM, FACTOR_TO_BASE)` PK (PRODUCT\_ID, UOM). 수량 단위 검증은 행 단위 CHECK로 불가능하므로 엔진 책임이다. \[미실행\]
- **장단점:** 원장 해석이 단순해진다. 환산 반올림 규칙은 별도로 확정해야 한다.
- **검증:** BOX 입고/EA 출고 혼합 시나리오에서 원장 합계와 기준단위 현재고가 일치하는지.

### F-03 음수재고 허용 정책 미정 — P1 \[정책미정\]

- **문제점:** 현장에서는 전산 입고보다 실물 출고가 먼저 처리되는 경우가 흔하다. 허용 여부에 따라 STOCK\_BALANCE의 CHECK(`ONHAND_QTY >= 0`) 유무, 실사 조정 방식, 일재고 0 전환 의미가 모두 달라진다.
- **개선안:** 기본값은 **불허**(CHECK 제약)로 하고, 허용이 필요하면 상품·센터 단위 정책 테이블로 엔진에서 판정한다. DB CHECK를 넣으면 허용 정책을 켤 수 없으므로, CHECK 대신 엔진 검증 + 일일 정합성 쿼리로 감시하는 것도 선택지다.
- **검증:** 보유 10에 출고 15 요청 → 불허 정책은 거부, 허용 정책은 -5 기록과 경보.

### F-04 핸들링유닛(LPN·팔레트·박스) 차원 미결정 — P1 \[정책미정\]

- **문제점:** WMS에서는 "팔레트 하나를 통째로 이동"이 기본 작업이다. LPN을 재고 키에 넣느냐에 따라 STOCK\_SLICE의 Grain이 달라진다. 요약에는 언급이 없다. \[확인불가: BR-057\~105에 있을 수 있음\]
- **개선안:** V1은 LPN 없이 시작하되, STOCK\_SLICE에 `HU_ID NULL` 컬럼을 예약해 두고 업무키에 포함할지 V1 착수 전에 결정한다. 나중에 넣으면 기존 구획을 모두 분할해야 한다.

### F-05 반품·검수 불합격·RTV 흐름의 재고 위치 미정의 — P1

- **문제점:** "검수 불합격은 자사 보유재고에 포함하지 않는다"고 했지만 그 실물이 어디에, 누구 소유로, 어떤 상태로 존재하는지 모델이 없다. 공급사 반품출고(RTV)와 고객 반품입고의 상태(검사대기 → 정상/불량)도 빠져 있다.
- **개선안:** 불합격품을 `OWNER_ID = 공급사`, `STOCK_STATUS = REJECTED` 구획으로 받으면 실물 추적과 자사 보유 제외가 동시에 된다(F-01과 연결). 고객 반품은 `RETURN_QC` 상태로 입고 후 상태전환 이벤트로 정상/불량에 배분한다.

### F-06 업무일 경계와 타임존 — P1

- **문제점:** 업무일 마감시각(예: 익일 02:00까지 전일 귀속)과 센터별 타임존이 없으면 `POSTING_BUSINESS_DATE`를 결정할 근거가 없다. 해외 센터·ERP 법인 확장 시 날짜 귀속이 흔들린다.
- **개선안:** WAREHOUSE에 `TIME_ZONE`, `DAY_CUTOFF_TIME`을 두고, 엔진이 `OCCURRED_AT`(TIMESTAMP WITH TIME ZONE)에서 업무일을 계산한다. 계산 결과는 이벤트에 저장하고 불변으로 한다.

**원문에 대한 사소한 교정**

- "원장 100만 행/일"과 "수불 100만 건"을 구분한 점은 맞다. 이동·상태전환은 이벤트당 2레그이므로, 성능 계획은 레그 수(원장 행)를 기준으로 잡아야 한다.
- "동시 예약 시 총 예약량이 출고가능재고를 초과하지 않는다"는 규칙은 제한(HOLD)이 나중에 걸리는 순간 깨질 수 있다. 6번 항목 F-20에서 다룬다.

## 2. 엔터티, PK·FK·후보키, 관계, 정규화

원칙(Grain 우선, 대리키+업무 UK, 복합 FK로 소속 보장)은 정확하다. 하지만 원칙을 적은 곳과 실제 키 정의 사이에 틈이 있다. 아래 SQL은 모두 Oracle Database 23ai Free 컨테이너에서 **\[실행\]** 했다. 19c 운영 DB에서는 실행하지 않았으며, 사용한 문법(복합 FK, 가상 컬럼, 인터벌 파티션, STANDARD\_HASH)은 19c 이전부터 있는 기능이다. 전체 DDL은 'V1 최소 재고 엔진 ERD' 절과 첨부 SQL 파일에 있다.

### F-07 소속 일치 제약이 개별 FK로만 걸려 있음 — P0

- **기존 설계:** STOCK\_SLICE → POSITION, LOT 각각 단일 FK. ALLOCATION → 확보, 구획 각각 단일 FK. 원문 12장 끝에서 문제를 인지했으나 키 정의에 반영하지 않았다.
- **문제점:** 각 부모는 존재하지만 서로 맞지 않는 조합이 저장된다. 수량은 맞는데 엉뚱한 센터·상품·소유자의 재고가 줄어드는 유형의 오류라 발견이 늦다.
- **샘플:** (1) 구획 WAREHOUSE=서울인데 POSITION=인천 A01. (2) 상품 P006 구획에 P005의 LOT L001. (3) 자사 소유 예약 501을 공급사 위탁 구획 90005에 할당.
- **개선안:** 부모에 "자기 ID + 소속 컬럼" UK를 추가하고 자식이 복합 FK로 참조한다. 소속 컬럼(WAREHOUSE\_ID, PRODUCT\_ID, OWNER\_ID)은 자식에 반정규화되지만, FK가 일치를 강제하므로 갱신 이상이 생기지 않는다.
- **개선 ERD:** `LOCATION(LOCATION_ID, WAREHOUSE_ID) ← STOCK_SLICE`, `LOT(LOT_ID, PRODUCT_ID) ← STOCK_SLICE`, `STOCK_SLICE(SLICE_ID, WAREHOUSE_ID, PRODUCT_ID, OWNER_ID) ← ALLOCATION → RESERVATION(같은 4컬럼)`.
- **개선 SQL \[실행\]:**

```sql
ALTER TABLE LOCATION ADD CONSTRAINT UK_LOCATION_WH UNIQUE (LOCATION_ID, WAREHOUSE_ID);
ALTER TABLE LOT      ADD CONSTRAINT UK_LOT_PRODUCT UNIQUE (LOT_ID, PRODUCT_ID);
-- STOCK_SLICE 안에서
CONSTRAINT FK_SLICE_LOC_WH FOREIGN KEY (LOCATION_ID, WAREHOUSE_ID)
  REFERENCES LOCATION (LOCATION_ID, WAREHOUSE_ID),
CONSTRAINT FK_SLICE_LOT_PRODUCT FOREIGN KEY (LOT_ID, PRODUCT_ID)
  REFERENCES LOT (LOT_ID, PRODUCT_ID),
CONSTRAINT UK_STOCK_SLICE_SCOPE UNIQUE (SLICE_ID, WAREHOUSE_ID, PRODUCT_ID, OWNER_ID)
-- ALLOCATION 안에서: 예약과 구획이 같은 센터·상품·소유자임을 DB가 보장
CONSTRAINT FK_ALLOC_RES_SCOPE FOREIGN KEY (RESERVATION_ID, WAREHOUSE_ID, PRODUCT_ID, OWNER_ID)
  REFERENCES RESERVATION (RESERVATION_ID, WAREHOUSE_ID, PRODUCT_ID, OWNER_ID),
CONSTRAINT FK_ALLOC_SLICE_SCOPE FOREIGN KEY (SLICE_ID, WAREHOUSE_ID, PRODUCT_ID, OWNER_ID)
  REFERENCES STOCK_SLICE (SLICE_ID, WAREHOUSE_ID, PRODUCT_ID, OWNER_ID)
```

- **실행 결과:** 위 샘플 (1)(2)(3)이 각각 `ORA-02291 FK_SLICE_LOC_WH`, `FK_SLICE_LOT_PRODUCT`, `FK_ALLOC_SLICE_SCOPE`로 거부됐다.
- **장단점:** 인덱스가 테이블당 1\~2개 늘고 행이 약간 넓어진다. 대신 교차 불일치를 애플리케이션이 아니라 DB가 막는다.
- **검증:** 위 3개 거부 테스트를 회귀 테스트로 고정한다.

### F-08 NULL 허용 키 컬럼의 처리 — P1

- **기존 설계:** STOCK\_IDENTITY에 LOT·Serial이 선택(o|) 관계. NULL 처리 방식 미기술.
- **\[문서\] Oracle 동작:** 복합 UNIQUE에서 "모든 키 컬럼이 NULL인 행은 제약을 만족하지만, 일부 컬럼이 NULL이고 나머지 값이 같은 두 행은 제약을 위반한다". 복합 FK는 "컬럼 중 하나라도 NULL이면" 만족한다. ([SQL Language Reference, constraint](https://docs.oracle.com/en/database/oracle/oracle-database/19/sqlrf/constraint.html))
- **의미:** Oracle에서는 `LOT_ID` NULL을 업무 UK에 넣어도 LOT 없는 구획의 중복이 막힌다 **\[실행: T4에서 ORA-00001 확인\]**. 반면 PostgreSQL(이 프로젝트의 Rails 학습 경로)은 기본적으로 NULL끼리 다르다고 보므로 같은 DDL이 중복을 허용한다 \[추론, PostgreSQL 15+의 `NULLS NOT DISTINCT`로 대응 가능\].
- **실제 함정 \[실행\]:** `MERGE ... ON (S.LOT_ID = K.LOT_ID ...)`는 LOT\_ID가 NULL이면 절대 매칭되지 않아, 이미 있는 구획을 다시 INSERT하려다 ORA-00001이 난다. ON 절에는 `DECODE(S.LOT_ID, K.LOT_ID, 1, 0) = 1`처럼 NULL을 같다고 보는 비교를 써야 한다.
- **개선안:** Oracle 전용이면 NULL 허용 + 위 비교 규칙. DB 이식성이 필요하면 LOT 미관리를 뜻하는 대체값을 쓰되, 이 경우 `FK(LOT_ID, PRODUCT_ID)`가 상품별 더미 LOT를 요구하므로 비용이 크다. 권장은 NULL 허용이다.

### F-09 DAILY\_STOCK의 키와 종속성 — P1

- **기존 설계:** DAILY\_ID(대리키) + UK(SLICE\_ID, BUSINESS\_DATE, RUN\_SCOPE\_ID). KNOWLEDGE\_CUTOFF, STATUS를 행마다 저장. CLOSING\_QTY 저장.
- **문제점:** (1) 같은 구획·일자에 실행 범위별 결과가 여러 개 생겨, "지금 유효한 일재고"를 찾으려면 공개 상태와 범위를 매번 조인해야 한다. (2) KNOWLEDGE\_CUTOFF와 STATUS는 RUN\_SCOPE\_ID에 종속(이행 종속, 3NF 위반)이다. 원문도 이를 인지했다. (3) CLOSING\_QTY는 파생 속성이다.
- **샘플:** 12월 3일 구획 90001에 1차 실행(잠정) 0, 2차 실행(정정 후) 10이 공존. 화면이 STATUS 필터를 빠뜨리면 같은 날의 증가·감소가 두 실행분만큼 두 번 더해져 기간 수불부가 부풀려진다.
- **개선안:** 8번 항목의 결론대로 일재고 상태 테이블 자체를 두지 않고 흐름 요약(DAILY\_MOVEMENT\_SUM, PK = BUSINESS\_DATE+SLICE\_ID)만 둔다. 실행 이력은 배치 메타(PROCESS\_RUN)에만 남긴다. 기말은 Oracle 가상 컬럼(`GENERATED ALWAYS AS (OPENING_QTY + INC_QTY - DEC_QTY) VIRTUAL`)으로 정의한다 **\[실행: STOCK\_MONTH\_BALANCE·CLOSE\_BALANCE에서 생성 확인\]**.

### F-10 "최신 공식 마감본"을 가리키는 방법 — P1

- **기존 설계:** CLOSE\_PERIOD 1:N CLOSE\_VERSION. 원문이 "최신 공식 마감은 MAX(VERSION\_NO)와 같지 않을 수 있다"고 지적했지만 해법은 없다.
- **개선안:** CLOSE\_PERIOD에 `CURRENT_VERSION_ID`를 두고 `FK (PERIOD_ID, CURRENT_VERSION_ID) → CLOSE_VERSION (PERIOD_ID, VERSION_ID)`로 "자기 기간의 버전만 가리킬 수 있음"을 보장한다. CLOSE\_VERSION에는 기초를 가져온 전월 확정본 `PREV_PERIOD_VERSION_ID`를 둔다. 이것이 CLOSE\_DEPENDENCY의 V1 대체다.
- **실행 결과 \[실행\]:** 12월 기간이 11월 버전을 가리키도록 갱신하자 `ORA-02291 FK_CP_CURRENT_VERSION`으로 거부됐다.

### F-11 WORK\_EVENT와 EVENT\_POSTING의 1:1 분리 — P1

- **기존 설계:** EVENT\_POSTING(EVENT\_ID PK/FK, STATUS, POSTED\_AT). 원장 조회 뷰가 `STATUS = 'POSTED'`로 필터.
- **문제점:** 원장 행이 반영 트랜잭션 안에서만 생긴다면 "원장은 있는데 미반영"인 상태는 존재하지 않아야 한다. 상태 컬럼이 있으면 누군가 상태를 바꾸는 순간 과거 원장이 조회에서 사라진다(원문 9.3의 이중 제거 위험). 상세는 5번 항목 F-18.
- **개선안:** 두 테이블을 합쳐 WORK\_EVENT에 POSTED\_AT만 둔다. 비동기 수신이 필요하면 별도 수신함(EVENT\_INBOX: 원천키, payload, 처리상태)을 두고, 반영이 끝난 결과만 WORK\_EVENT·STOCK\_LEDGER로 들어가게 한다.

### 유지할 키 설계

- STOCK\_LEDGER PK (EVENT\_ID, LEG\_NO)와, 파티션을 위해 앞에 BUSINESS\_DATE를 붙이고 `FK (EVENT_ID, BUSINESS_DATE) → WORK_EVENT UK(EVENT_ID, BUSINESS_DATE)`로 날짜 일치를 강제하는 방식. **\[실행: 원문 9.1 DDL과 동일 구조가 오류 없이 생성됐고, 날짜가 다른 원장 행은 ORA-02291로 거부\]**
- STOCK\_BALANCE를 STOCK\_SLICE와 1:1로 분리하는 것. 구획은 거의 불변이고 잔량은 초당 갱신되므로 갱신 대상 행을 좁게 유지하는 이점이 있다 \[추론, 실측 아님\].
- DOC\_LINE\_LINK(선후행 연결과 연결수량). 분할·병합 추적에 필요하다.

## 3. STOCK\_IDENTITY·STOCK\_SLICE·RECEIPT\_LAYER·RESTRICTION\_SET 분리 필요성

**결론: 네 개 중 STOCK\_SLICE 하나만 남기고 나머지는 없애거나 성격을 바꾼다.** 기준은 하나다. "이 값이 바뀌면 실물을 다른 재고로 따로 세어야 하는가?" 그렇다면 구획 키, 아니라면 속성이나 별도 행이다.

| 구성 | 기존 | 권고 | 근거 |
| --- | --- | --- | --- |
| STOCK\_IDENTITY | 별도 테이블 (상품/LOT/Serial) | **제거**, PRODUCT\_ID·LOT\_ID를 SLICE 컬럼으로 | 독립 속성이 없는 조합 테이블. 조인·동시 생성 경쟁만 늘림 |
| STOCK\_SLICE | 식별+위치+반입층+품질+제한 | **유지·단순화**: 소유자+위치+상품+LOT+재고상태 | 실물을 따로 세는 단위만 키로 |
| RECEIPT\_LAYER | 구획 키 | **키에서 제거**, 필요한 상품만 LOT 속성(입고일)으로 | FIFO는 LOT·입고일로 충분, 원가층은 ERP 원가 모듈 책임 |
| RESTRICTION\_SET | 구획 키 | **STOCK\_HOLD 행으로 변경** | 제한은 수량이 아니라 가용성의 문제. 키에 넣으면 제한 변경마다 수불이 발생 |
| 품질상태 | 구획 키 | **유지**(STOCK\_STATUS) | 불량·검사대기는 물리적으로 따로 관리되고 수불부에도 따로 나타남 |
| Serial | IDENTITY의 일부 | **SERIAL\_UNIT이 구획을 가리킴** | 아래 F-15 |

### F-12 STOCK\_IDENTITY 계층 제거 — P1

- **기존 설계:** PRODUCT/LOT/SERIAL → STOCK\_IDENTITY → STOCK\_SLICE → STOCK\_BALANCE.
- **문제점:** IDENTITY는 (상품, LOT, Serial) 조합에 ID를 붙인 것 외에 독립 속성이 없다. 그런데도 신규 반입마다 IDENTITY→SLICE→BALANCE 세 테이블을 "없으면 생성"해야 하므로 R02(동시 생성) 경쟁 지점이 세 곳이 된다. 상품별 재고 조회도 항상 IDENTITY를 거쳐야 한다.
- **샘플:** P005/L002 첫 반입이 두 도크에서 동시에 들어오면 IDENTITY 충돌 → 재조회 → SLICE 충돌 → 재조회가 연쇄된다.
- **개선안:** SLICE에 PRODUCT\_ID, LOT\_ID를 직접 둔다. 구획 업무키 = (OWNER\_ID, LOCATION\_ID, PRODUCT\_ID, LOT\_ID, STOCK\_STATUS). WAREHOUSE\_ID는 LOCATION에서 결정되지만 가용재고 집계와 복합 FK를 위해 복제하고 `FK (LOCATION_ID, WAREHOUSE_ID)`로 일치를 강제한다.
- **개선 ERD:**

```mermaid
erDiagram
  PARTY ||--o{ STOCK_SLICE : owns
  LOCATION ||--o{ STOCK_SLICE : at
  PRODUCT ||--o{ STOCK_SLICE : of
  LOT |o--o{ STOCK_SLICE : batch
  STOCK_SLICE ||--|| STOCK_BALANCE : qty
  STOCK_SLICE ||--o{ SERIAL_UNIT : holds
  STOCK_SLICE ||--o{ STOCK_HOLD : restricts
  LOT ||--o{ STOCK_HOLD : recall
```

- **개선 SQL \[실행\]:**

```sql
CREATE TABLE STOCK_SLICE (
  SLICE_ID      NUMBER(15)   NOT NULL,
  OWNER_ID      NUMBER(15)   NOT NULL,
  WAREHOUSE_ID  NUMBER(15)   NOT NULL,
  LOCATION_ID   NUMBER(15)   NOT NULL,
  PRODUCT_ID    NUMBER(15)   NOT NULL,
  LOT_ID        NUMBER(15),
  STOCK_STATUS  VARCHAR2(10) NOT NULL,
  CREATED_AT    TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
  CONSTRAINT PK_STOCK_SLICE PRIMARY KEY (SLICE_ID),
  CONSTRAINT UK_STOCK_SLICE_BIZ UNIQUE (OWNER_ID, LOCATION_ID, PRODUCT_ID, LOT_ID, STOCK_STATUS),
  CONSTRAINT UK_STOCK_SLICE_SCOPE UNIQUE (SLICE_ID, WAREHOUSE_ID, PRODUCT_ID, OWNER_ID),
  CONSTRAINT FK_SLICE_OWNER FOREIGN KEY (OWNER_ID) REFERENCES PARTY,
  CONSTRAINT FK_SLICE_LOC_WH FOREIGN KEY (LOCATION_ID, WAREHOUSE_ID)
    REFERENCES LOCATION (LOCATION_ID, WAREHOUSE_ID),
  CONSTRAINT FK_SLICE_PRODUCT FOREIGN KEY (PRODUCT_ID) REFERENCES PRODUCT,
  CONSTRAINT FK_SLICE_LOT_PRODUCT FOREIGN KEY (LOT_ID, PRODUCT_ID)
    REFERENCES LOT (LOT_ID, PRODUCT_ID),
  CONSTRAINT CK_SLICE_STATUS CHECK (STOCK_STATUS IN
    ('AVAILABLE','QC','DEFECT','REJECTED','RETURN_QC'))
);
CREATE INDEX IX_SLICE_WH_PRODUCT ON STOCK_SLICE (WAREHOUSE_ID, PRODUCT_ID, OWNER_ID);
```

- **장단점:** 테이블 하나와 경쟁 지점 하나가 줄고 조회가 단순해진다. 재고 식별 차원을 늘릴 때(예: 저장 품목 등급) SLICE 컨럼과 UK를 바꿔야 한다. 그런 변경은 어차피 재고 업무키 변경이라 IDENTITY가 있어도 비용이 비슷하다 \[추론\].
- **검증:** 동일 신규 구획 동시 생성 테스트(6번 항목 F-21)에서 구획 1개만 생기는지.

### F-13 RECEIPT\_LAYER를 구획 키에서 제거 — P1

- **기존 설계:** 모든 구획이 반입출처층을 가짐. 원문 R13에서 스스로 의문 제기.
- **문제점:** 구획 수가 "위치×LOT×입고회차"로 늘어난다. 같은 선반의 같은 LOT도 입고 회차별로 따로 관리되므로, 출고·실사·이동의 레그 수가 함께 늘어난다. 현장 작업자는 입고 회차를 구분해 집을 수 없으므로 실사도 회차별로 맞출 수 없다.
- **샘플:** P006(LOT 미관리)을 한 달에 30번 입고해 A01에 쌓으면 구획 30개. 출고 100개는 4\~5개 구획에서 차감되어 레그 4\~5행, 할당 4\~5행. 실사에서 A01에 95개를 세면 어느 회차에서 5개가 빠졌는지 알 수 없다.
- **개선안:** FIFO가 필요한 상품은 LOT을 관리하거나, LOT이 없는 상품에 "입고일 LOT"(LOT\_NO = 입고일자)을 자동 발번한다. 이렇게 하면 추적 단위가 상품 정책(PRODUCT.LOT\_CONTROL)으로 제어되고 구획 키는 그대로다. 회계 원가층(FIFO 원가)은 ERP 확장의 COST\_LAYER가 원장 레그를 참조해 따로 관리한다(11번 항목).
- **장단점:** 구획·레그 수가 줄고 실사가 현장과 맞아진다. 대신 "이 재고가 어느 반입 전표에서 왔는가"는 LOT 단위까지만 추적된다. 전표 단위 추적이 법적 요구사항이면 \[정책미정\] LOT=입고전표로 발번하면 같은 효과를 얻는다.
- **검증:** BR-166\~237에서 "반입 출처별 추적"이 어느 상품군에 요구되는지 확인한다 \[확인불가\].

### F-14 RESTRICTION\_SET을 STOCK\_HOLD로 교체 — P1

- **기존 설계:** 제한사유의 집합을 정규화한 RESTRICTION\_SET을 구획 키에 포함.
- **문제점:** 제한을 걸거나 푸는 것만으로 구획이 바뀌므로, 수량이 그대로인데 원장에 -Q/+Q 레그가 생긴다. 예약·할당도 새 구획으로 옮겨야 한다. 사유 조합마다 집합이 늘어나고 집합의 동시 생성 경쟁도 있다.
- **샘플:** 리콜로 LOT L001을 막는데, L001이 2,000개 구획에 흩어져 있다. 기존 모델은 원장 4,000행 + 신규 구획 2,000개 + 할당 이전. 리콜 해제 시 똑같은 양이 다시 발생한다.
- **개선안:** STOCK\_HOLD(사유, 범위: SLICE 또는 LOT, 수량 또는 전체, 상태)를 둔다. 리콜은 LOT 범위 행 1개다. 복수 사유는 행이 여러 개일 뿐이고, 하나를 RELEASED로 바꿔도 나머지 ACTIVE가 남아 원문 규칙(한 사유만 해제해도 출고 불가)이 자연스럽게 성립한다. 물리적으로 격리해야 하는 경우만 STOCK\_STATUS 전환(원장 발생)을 쓴다.
- **개선 SQL \[실행\]:**

```sql
CREATE TABLE STOCK_HOLD (
  HOLD_ID     NUMBER(15)   NOT NULL,
  HOLD_REASON VARCHAR2(20) NOT NULL,   -- RECALL/EXPIRED/QC_BLOCK/LEGAL
  SCOPE_TYPE  VARCHAR2(10) NOT NULL,   -- SLICE/LOT
  SLICE_ID    NUMBER(15),
  LOT_ID      NUMBER(15),
  HOLD_QTY    NUMBER(18,3),            -- NULL = 범위 전체
  STATUS      VARCHAR2(10) NOT NULL,   -- ACTIVE/RELEASED
  CREATED_AT  TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
  RELEASED_AT TIMESTAMP,
  CONSTRAINT PK_STOCK_HOLD PRIMARY KEY (HOLD_ID),
  CONSTRAINT FK_HOLD_SLICE FOREIGN KEY (SLICE_ID) REFERENCES STOCK_SLICE,
  CONSTRAINT FK_HOLD_LOT FOREIGN KEY (LOT_ID) REFERENCES LOT,
  CONSTRAINT CK_HOLD_SCOPE CHECK (
       (SCOPE_TYPE = 'SLICE' AND SLICE_ID IS NOT NULL AND LOT_ID IS NULL)
    OR (SCOPE_TYPE = 'LOT' AND LOT_ID IS NOT NULL AND SLICE_ID IS NULL AND HOLD_QTY IS NULL)),
  CONSTRAINT CK_HOLD_STATUS CHECK (STATUS IN ('ACTIVE','RELEASED'))
);
```

- **장단점:** 제한 변경이 원장을 오염시키지 않고 리콜 대량 적용이 1행이 된다. 대신 가용재고 계산에 HOLD 조인이 들어가고, "일자별 제한재고 수불부"를 원장만으로 만들 수 없다. 제한재고의 과거 시점 조회는 HOLD의 CREATED\_AT/RELEASED\_AT으로 가능하다. 이것이 공식 보고 요구라면 \[정책미정\] 상태 전환 방식을 쓴다.
- **검증:** 리콜+기한경과 두 HOLD → 리콜만 해제 → 가용 0 유지. LOT HOLD 적용 시 원장 행 수 0.

### F-15 Serial을 재고 식별 단위에서 분리 — P1 (원문 R04의 구조적 해법)

- **기존 설계:** SERIAL\_UNIT → STOCK\_IDENTITY. Serial마다 IDENTITY·SLICE·BALANCE가 생김.
- **문제점:** Serial 100만 개면 구획 100만 개가 되고, 같은 Serial이 두 구획에 각각 1개씩 존재하는 상황(R04)을 수량 제약으로는 막기 어렵다.
- **샘플:** SN-0001이 인천 A01 구획에 1, 이동 오류로 서울 B01 구획에도 1. 합계 2.
- **개선안:** 수량은 LOT 단위 구획에서 관리하고, SERIAL\_UNIT에 `CURRENT_SLICE_ID`(단일 컬럼) 하나만 둔다. 한 행이 한 값만 가질 수 있으므로 **같은 Serial이 두 곳에 있는 상태가 구조적으로 불가능**하다. Serial 이동은 원장 레그와 같은 트랜잭션에서 CURRENT\_SLICE\_ID를 바꾸고, 이력은 SERIAL\_MOVE(EVENT\_ID, LEG\_NO, SERIAL\_ID)로 남긴다. 구획 수량 = 그 구획을 가리키는 Serial 수는 엔진 검증 + 일일 대사로 보장한다.
- **개선 SQL \[실행\]:** `SERIAL_UNIT(SERIAL_ID PK, UK(PRODUCT_ID, SERIAL_NO), CURRENT_SLICE_ID FK NULL)`. Serial 상품은 `CK_PRODUCT_SERIAL_SCALE CHECK (SERIAL_CONTROL = 'N' OR QTY_SCALE = 0)`으로 소수 수량을 막는다(T11에서 ORA-02290 확인).
- **대사 SQL \[실행: 오류 없이 수행, Serial 상품이 없는 테스트 데이터라 0행\]:**

```sql
SELECT B.SLICE_ID, B.ONHAND_QTY, COUNT(U.SERIAL_ID) SERIAL_CNT
  FROM STOCK_BALANCE B JOIN STOCK_SLICE S ON S.SLICE_ID = B.SLICE_ID
  JOIN PRODUCT P ON P.PRODUCT_ID = S.PRODUCT_ID AND P.SERIAL_CONTROL = 'Y'
  LEFT JOIN SERIAL_UNIT U ON U.CURRENT_SLICE_ID = B.SLICE_ID
 GROUP BY B.SLICE_ID, B.ONHAND_QTY
HAVING B.ONHAND_QTY <> COUNT(U.SERIAL_ID);
```

- **장단점:** 구획 수가 Serial 수가 아니라 LOT·위치 수에 비례한다. 대신 "Serial 단위 원장"은 SERIAL\_MOVE로 따로 조회해야 한다.
- **검증:** T07(동일 Serial 중복 반입) → UK\_SERIAL\_BIZ 또는 "이미 보유 중"(CURRENT\_SLICE\_ID NOT NULL) 검사로 거부.

## 4. 과잉 설계 엔터티와 추가할 엔터티

**결론: 요약에 나온 약 40개 엔터티 중 재고 엔진 V1에 필요한 것은 14개 안팎이다.** 나머지는 통합하거나 WMS 업무 모듈(V1.1 이후)로 넘기거나 없앤다. 전체 60개 중 나머지 20여 개는 원본이 없어 판단하지 않았다 \[확인불가\].

### F-16 과잉 설계 엔터티 — P1

| 기존 엔터티 | 문제 | 권고 | 시점 |
| --- | --- | --- | --- |
| STOCK\_IDENTITY | 독립 속성 없는 조합 테이블 | 제거, SLICE에 흡수 (F-12) | V1 |
| RECEIPT\_LAYER | 구획 폭증, 실사 불일치 | 구획 키에서 제거, LOT 정책으로 (F-13) | V1 |
| RESTRICTION\_SET | 제한 변경마다 수불 발생 | STOCK\_HOLD로 교체 (F-14) | V1.1 |
| STOCK\_POOL / RESERVE\_COVERAGE | 예약 범위를 동적 집합으로 정의. 풀의 겹침·가변 소속을 검증할 수단이 없음(R03, R18) | 제거. 예약 범위 = (센터, 소유자, 상품) + 선택적 LOT 조건. 직렬화는 STOCK\_AVAIL\_CTRL 행 (F-19) | V1.1 |
| RESERVATION\_CHANGE / ALLOCATION\_CHANGE | 잔량 산식이 변경이력 합계에 의존하면 잔량 조회마다 집계 | 잔량은 컬럼(RESERVED/ALLOCATED/ISSUED)으로, 이력은 감사용 로그로 격하 | V1.1 |
| EVENT\_POSTING | 원장의 유효성을 상태값에 의존시킴 | WORK\_EVENT에 통합, 필요시 EVENT\_INBOX 별도 (F-11) | V1 |
| DAILY\_STOCK\_FULL / SPARSE / HIST, DAILY\_CARRY, STOCK\_CHECKPOINT | 같은 사실의 파생본 5종. 각각 재생성·정정 책임이 있음 | STOCK\_MONTH\_BALANCE(계산 기준점) 1개로 시작, 필요시 DAILY\_MOVEMENT\_SUM 추가 (8번 항목) | V1 / V1.2 |
| CLOSE\_DEPENDENCY | 단일 회사·센터 월마감에는 "전월 확정본" 하나면 충분 | CLOSE\_VERSION.PREV\_PERIOD\_VERSION\_ID로 대체. 회사 전체 마감이 센터 마감의 합성이 될 때 부활 | V2 |
| COUNT\_OBSERVATION / COUNT\_RESULT / DISCREPANCY / ISSUE\_OBSERVATION / ISSUE\_ACTION / ADJ\_DECISION | 실사에 8개 엔터티. 원인 조사 워크플로까지 엔진에 포함 | V1.1: COUNT\_TASK, COUNT\_LINE(기준 수량 스냅샷, 계수치, 차수), ADJUSTMENT(승인 → WORK\_EVENT). 불일치 사건 관리는 V2 | V1.1 / V2 |
| PROCESS\_RUN / PROCESS\_SCOPE | Spring Batch 메타 테이블(BATCH\_JOB\_EXECUTION 등)과 역할 중복 | 업무적 범위(센터·기간)와 결과 상태만 갖는 BATCH\_SCOPE 하나로, 실행 기록은 Spring Batch에 맡김 \[추론\] | V1.2 |
| 공통 DOC / DOC\_LINE | 입고·출고·이동·실사·조정을 하나의 전표로. 유형별 필수 속성과 상태 전이를 CHECK로 표현하기 어렵고 테이블이 비대해짐(R16) | 엔진은 전표를 모른다. WORK\_EVENT는 (SOURCE\_DOC\_TYPE, SOURCE\_DOC\_ID, SOURCE\_LINE\_NO)만 남기고, 업무 전표는 모듈별 테이블(INBOUND\_ORDER, OUTBOUND\_ORDER, TRANSFER\_ORDER...)로 | V1.1 |

### F-17 추가할 엔터티 — P0\~P1

| 추가 | 이유 | 심각도 | 시점 |
| --- | --- | --- | --- |
| OWNER (PARTY 역할) + SLICE.OWNER\_ID | 소유권·화주·위탁 (F-01) | P0 | V1 |
| STOCK\_AVAIL\_CTRL | 센터·소유자·상품 단위 예약 직렬화와 미할당 예약량 보관 (F-19) | P0 | V1.1 |
| STOCK\_HOLD | 제한을 수량과 분리 (F-14) | P1 | V1.1 |
| STOCK\_MONTH\_BALANCE | 계산용 월 기준점. 공식 마감과 분리된 가산형 테이블 (9번 항목) | P0 | V1 |
| TRANSFER\_ORDER / TRANSFER\_SHIPMENT | 출발 레그와 인수 레그를 같은 이동회차로 묶어 R05(이동 양쪽 일치)와 "미도착 2개" 추적을 가능하게 함. 이동 중 구획의 LOCATION은 출발 센터의 TRANSIT 위치로 고정 \[추론\] | P1 | V1.1 |
| SERIAL\_MOVE | Serial 이동 이력 (F-15) | P1 | V1.1 |
| PRODUCT\_UOM | 단위 환산 (F-02) | P1 | V1 |
| EVENT\_INBOX / OUTBOX | 외부 수신 멱등성과 ERP 연계 이벤트 발행(트랜잭셔널 아웃박스) | P1 | V1.1 |
| HANDLING\_UNIT (LPN) | 팔레트 단위 작업. 구획 키 포함 여부는 결정 필요 (F-04) | P1 | 결정은 V1 전, 구현은 V1.1+ |

### 이동 중 위치에 대한 의견 (원문 R17)

원문 ERD는 "센터가 없는 운송 중 위치"를 허용(WAREHOUSE o|..o{ STOCK\_POSITION)했다. 이렇게 하면 WAREHOUSE\_ID가 NULL인 구획이 생겨 복합 FK가 무력화되고(F-08의 "하나라도 NULL이면 만족" 규칙), 센터별 마감 범위에서도 빠진다. **모든 위치는 반드시 한 센터에 속하고, 이동 중 재고는 출발 센터의 TRANSIT 위치에 둔다**를 권고한다. 월말 이동 중 재고는 출발 센터 마감에 포함되고 가용에서는 LOCATION\_TYPE = 'TRANSIT'로 빠진다. 운송 책임 주체에 따라 도착 센터에 귀속해야 한다면 \[정책미정\] 도착 센터의 INBOUND\_TRANSIT 위치를 쓴다. 판단은 회계의 소유권 이전 시점에 달려 있다.

## 5. 재고수불원장, 현재고, 일재고, 월마감

**결론: "원장=사실, 현재고=상태, 일재고=계산, 월마감=승인"이라는 역할 구분은 정확하다.** 고칠 것은 세 가지다. 원장의 유효성을 상태값에 맡기지 말 것, 계산용 기준점과 공식 마감을 물리적으로 다른 테이블로 나눌 것, 그리고 월마감 단위를 단순화된 구획으로 두는 것이다.

### F-18 원장 유효성을 상태 조인에 의존 (V\_POSTED\_MOVEMENT) — P0

- **기존 설계:** `STOCK_LEDGER JOIN EVENT_POSTING WHERE STATUS = 'POSTED'`. 원문도 이중 제거 위험을 언급했다.
- **문제점:** 원장이 "언제든 상태로 숨길 수 있는 행"이 되면 불변성이 깨진다. 취소를 상태 변경으로 처리하는 개발자와 역분개로 처리하는 개발자가 섞이면 수량이 두 번 빠진다. 현재고는 이미 감소된 채로 남아 대사가 깨진다. 또 원장 집계마다 1:1 조인이 붙어 월 3천만 행 집계에 비용이 더해진다 \[미측정\].
- **샘플:**

| 단계 | 원장 | EVENT\_POSTING | 뷰 합계 | 현재고 |
| --- | --- | --- | --- | --- |
| 반입 7001 +100 | 7001:+100 | 7001 POSTED | 100 | 100 |
| 오류 발견, 역분개 7101 -100 | +100, -100 | 7001 POSTED, 7101 POSTED | 0 | 0 |
| 다른 개발자가 7001을 CANCELLED로 변경 | +100, -100 | 7001 CANCELLED, 7101 POSTED | **-100** | 0 |

- **개선안:** (1) 원장은 반영 트랜잭션 안에서만 INSERT되고, 존재하면 유효하다. 상태 필터는 없다. (2) 취소·정정은 항상 새 이벤트다. 전체 취소는 `REVERSAL_OF_EVENT_ID`를 가지며 UK로 한 번만 가능하다. 부분 정정은 별도 `CORRECTS_EVENT_ID`(UK 아님)로 연결한다. (3) DB 권한으로 앱 계정에서 STOCK\_LEDGER의 UPDATE/DELETE를 회수한다.
- **개선 SQL \[실행\]:**

```sql
-- 역분개: 새 이벤트 + 원 레그 부호 반전 + 구획별 순증감 반영 (한 트랜잭션)
INSERT INTO WORK_EVENT (EVENT_ID, SOURCE_SYSTEM, SOURCE_KEY, PAYLOAD_HASH, EVENT_TYPE,
       OCCURRED_AT, BUSINESS_DATE, ORIGINAL_BUSINESS_DATE, REVERSAL_OF_EVENT_ID)
SELECT :newid, 'WMS', 'REV-'||E.EVENT_ID, STANDARD_HASH('REV|'||E.EVENT_ID, 'SHA256'),
       'REVERSAL', SYSTIMESTAMP, :corrDate, E.BUSINESS_DATE, E.EVENT_ID
  FROM WORK_EVENT E WHERE E.EVENT_ID = :orig;

INSERT INTO STOCK_LEDGER (BUSINESS_DATE, EVENT_ID, LEG_NO, SLICE_ID, SIGNED_QTY, MOVEMENT_TYPE)
SELECT :corrDate, :newid, L.LEG_NO, L.SLICE_ID, -L.SIGNED_QTY, 'REVERSAL'
  FROM STOCK_LEDGER L
  JOIN WORK_EVENT E ON E.EVENT_ID = L.EVENT_ID AND E.BUSINESS_DATE = L.BUSINESS_DATE
 WHERE L.EVENT_ID = :orig;            -- 원 업무일자 조인으로 파티션 범위 축소

MERGE INTO STOCK_BALANCE B
USING (SELECT SLICE_ID, SUM(SIGNED_QTY) DELTA FROM STOCK_LEDGER
        WHERE BUSINESS_DATE = :corrDate AND EVENT_ID = :newid GROUP BY SLICE_ID) D
ON (B.SLICE_ID = D.SLICE_ID)
WHEN MATCHED THEN UPDATE SET B.ONHAND_QTY = B.ONHAND_QTY + D.DELTA,
     B.REVISION_NO = B.REVISION_NO + 1, B.LAST_EVENT_ID = :newid;
```

- **실행 결과:** 역분개 후 현재고 50 → 10, 원장 재구성 값 10으로 일치. 같은 이벤트 재역분개는 `ORA-00001 UK_EVENT_REVERSAL`로 거부.
- **장단점:** 원장 조회가 단순해지고 이중 제거가 구조적으로 불가능하다. "취소된 거래 제외" 화면은 원본과 역분개를 모두 빼는 뷰로 따로 만든다.
- **검증:** 매일 "월 기준점 + 당월 원장 = 현재고" 대사(아래 SQL)가 차이 0행인지. 앱 계정으로 `UPDATE STOCK_LEDGER` 시 ORA-01031이 나는지.

```sql
-- 원장 ↔ 현재고 대사 [실행]
SELECT B.SLICE_ID, B.ONHAND_QTY, NVL(M.OPENING_QTY,0) + NVL(L.SUM_QTY,0) REBUILT
  FROM STOCK_BALANCE B
  LEFT JOIN STOCK_MONTH_BALANCE M
         ON M.SLICE_ID = B.SLICE_ID AND M.PERIOD_MONTH = TRUNC(SYSDATE,'MM')
  LEFT JOIN (SELECT SLICE_ID, SUM(SIGNED_QTY) SUM_QTY FROM STOCK_LEDGER
              WHERE BUSINESS_DATE >= TRUNC(SYSDATE,'MM') GROUP BY SLICE_ID) L
         ON L.SLICE_ID = B.SLICE_ID
 WHERE B.ONHAND_QTY <> NVL(M.OPENING_QTY,0) + NVL(L.SUM_QTY,0);
```

주의: 이 대사는 당월 기준점이 당월 이전에 귀속된 소급 원장까지 반영하고 있어야 맞는다. 그래서 기준점은 가산형으로 유지해야 한다(9번 항목). 또 미래 일자 귀속 원장을 허용하면 어긋난다. 엔진에서 `BUSINESS_DATE <= 오늘 업무일`을 강제한다.

### F-18-2 계산용 기준점과 공식 마감의 물리적 분리 — P0

- **기존 설계:** CLOSE\_BALANCE(공식)와 STOCK\_CHECKPOINT(계산용, 업무키 미정)가 개념적으로만 분리. 원문 10장의 "이전 확정본 100을 계속 기준으로 쓰면 12월을 40으로 잘못 계산" 문제의 해법이 확정되지 않음.
- **개선안:**

| 테이블 | 성격 | 갱신 규칙 | 용도 |
| --- | --- | --- | --- |
| STOCK\_MONTH\_BALANCE (PERIOD\_MONTH, SLICE\_ID) | 계산용 기준점, 가산형 | 원장이 들어올 때마다(또는 일배치) 귀속월의 INC/DEC와 이후 모든 월의 OPENING에 델타 가산 | 현재고·일재고 계산의 기준. 항상 "지금까지 알려진 사실" |
| CLOSE\_VERSION + CLOSE\_BALANCE | 공식 확정본, 불변 | 승인 시 스냅샷. 수정 없음. 재마감 = 새 버전 | 보고·회계 연계·감사 |

- **샘플:** 11월 확정 100, 12월 8일에 11월 28일 귀속 +20 발견. STOCK\_MONTH\_BALANCE: 11월 INC +20 → 기말 120, 12월 OPENING +20 → 120. CLOSE\_BALANCE(11월 v1)는 100 그대로. "공식 100 / 최신 사실 120"을 둘 다 보여줄 수 있고 현재고는 어느 쪽에도 이중 반영되지 않는다.
- **개선 SQL \[실행: 원문 10장 사례로 공식 11월 100, 계산 11월 기말 120, 12월 기초 120, 12월 기말 60 = 현재고 60 확인\]:**

```sql
-- 귀속월: 수불 가산
UPDATE STOCK_MONTH_BALANCE
   SET INC_QTY = INC_QTY + GREATEST(:delta, 0), DEC_QTY = DEC_QTY + GREATEST(-:delta, 0)
 WHERE SLICE_ID = :slice AND PERIOD_MONTH = TRUNC(:bizDate, 'MM');
-- 이후 월: 기초 가산 (보통 0~2개 월)
UPDATE STOCK_MONTH_BALANCE
   SET OPENING_QTY = OPENING_QTY + :delta
 WHERE SLICE_ID = :slice AND PERIOD_MONTH > TRUNC(:bizDate, 'MM');
```

- **장단점:** 소급 정정 비용이 "영향 월 수"에 비례하고 날짜 수에는 무관하다. 대신 반영 트랜잭션에서 갱신하면 월 기준점 행이 핫스팟이 될 수 있다. 권고는 일배치 갱신(배치가 읽은 원장 범위는 9번 항목의 게이트로 고정)이다. \[미측정\]
- **검증:** 원문 10장 사례를 그대로 테스트로 만들어, 공식 11월 = 100, 계산 11월 기말 = 120, 12월 현재고 = 60을 확인한다.

### F-18-3 월마감 Grain — P2

- **기존 설계:** CLOSE\_BALANCE = (VERSION\_ID, SLICE\_ID). 기존 SLICE에는 반입층·제한집합이 포함되어 월 500만 행.
- **문제점:** 공식 마감의 소비자(회계·경영)는 위치·반입층 단위를 보지 않는다. 반면 구획 단위가 아니면 다음 달 계산의 기준점으로 쓸 수 없다.
- **개선안:** 단순화된 구획(F-12)이면 구획 단위 마감을 유지해도 행 수가 크게 줄어든다 \[미측정: 실제 분포 필요\]. 보고용은 (센터, 소유자, 상품, LOT, 상태) 집계 뷰로 만든다. 원가 마감은 ERP의 품목 단위로 별도 수행한다.

### 일재고

일재고 방식 선택은 8번 항목에서 비교한다. 결론만 미리 말하면, 일재고를 테이블로 저장해야 한다면 기말(상태)이 아니라 일별 수불(흐름)을 저장하고 기초·기말은 월 기준점에서 누적해 계산한다.

### 실사 기준수량 (원문 2.5)

"계수 시점과 기준시점의 수불 차이 보정"은 COUNT\_LINE에 **기준 수량과 기준 원장 위치(마지막 EVENT\_ID 또는 STOCK\_BALANCE.REVISION\_NO)** 를 스냅샷으로 저장하면 구현된다. 승인 시점의 조정수량 = 계수치 − (기준 수량 + 기준 이후 그 구획의 원장 합). 이렇게 하면 실사 중 입출고를 막지 않아도 된다. 단, 계수자가 세는 시점과 입출고 커밋 순서가 어긋나는 문제는 여전히 남아, 로케이션 단위 계수 중 동결(해당 위치 출고 금지 플래그)을 함께 쓰는 것이 일반적이다 \[추론\].

## 6. 재고예약, 할당, 가용재고, 동시성

**결론: 예약은 "동적 풀"이 아니라 (센터, 소유자, 상품) 제어행 하나에 집중시키고, 할당만 구획 단위로 내린다.** 이렇게 하면 "총 예약 ≤ 가용"을 행 잠금 하나로 보장할 수 있다. 아래 동시성 동작은 모두 Oracle 23ai Free에서 두 세션을 실제로 경합시켜 확인했다 \[실행\]. 19c에서도 같은 행 잠금 의미를 갖는다고 보지만 19c에서 실행하지는 않았다.

### F-19 풀 기반 예약 모델 → 제어행 + 잔량 컬럼 — P0

- **기존 설계:** RESERVATION → RESERVE\_COVERAGE → STOCK\_POOL, 할당은 COVERAGE → SLICE. 풀의 UK·격침 규칙 TBD. 별도 구현 학습에서는 구획별 RESERVED\_QTY를 사용(R03).
- **문제점:** (1) 풀이 겹치면("서울 센터 P005 전체" 풀과 "서울 센터 P005 LOT L001" 풀) 같은 재고가 두 풀에서 각각 예약될 수 있다. 이를 막으려면 풀 간 교집합을 잠가야 하는데 잠글 대상이 모호하다. (2) 구획별 RESERVED\_QTY는 예약 시점에 구획을 정해야 하므로 "예약은 상품 단위, 할당은 구획 단위"라는 원문 규칙과 충돌한다.
- **샘플:** 보유 100(전부 L001). 주문 A는 상품 풀에서 80, 주문 B는 L001 지정 풀에서 70을 동시에 예약. 각 풀의 가용은 100이므로 둘 다 성공, 총 150 > 100.
- **개선안:**
  1. 예약 범위는 항상 (WAREHOUSE\_ID, OWNER\_ID, PRODUCT\_ID)다. LOT 지정은 RESERVATION.REQUIRED\_LOT\_ID 조건으로 두고, 예약 시점에는 "조건을 만족하는 가용 ≥ 요청"도 함께 검사한다.
  2. STOCK\_AVAIL\_CTRL 행을 `SELECT ... FOR UPDATE`로 잠근 뒤 가용을 계산한다. 같은 상품의 예약·할당·감소 수불이 모두 이 행에서 직렬화된다.
  3. 가용 = Σ(구획 보유 − 구획 할당 − 보류) − 미할당 예약. 할당분은 구획에서, 미할당분은 제어행에서 빠지므로 이중 차감이 없다.
  4. 할당: 제어행 → 대상 구획 BALANCE(SLICE\_ID 오름차순 FOR UPDATE) → RESERVATION 순으로 잠근다. `BALANCE.ALLOCATED += a`, `CTRL.UNALLOC -= a`, `RESERVATION.ALLOCATED += a`, ALLOCATION INSERT.
  5. 출고 확정: `BALANCE.ONHAND -= q, ALLOCATED -= q`, `ALLOCATION.OPEN -= q`, `RESERVATION.RESERVED -= q, ALLOCATED -= q, ISSUED += q`, 원장 -q.
- **개선 SQL \[실행\]:**

```sql
CREATE TABLE STOCK_AVAIL_CTRL (
  WAREHOUSE_ID NUMBER(15) NOT NULL, OWNER_ID NUMBER(15) NOT NULL, PRODUCT_ID NUMBER(15) NOT NULL,
  UNALLOC_RESERVED_QTY NUMBER(18,3) DEFAULT 0 NOT NULL,
  REVISION_NO NUMBER(12) DEFAULT 0 NOT NULL,
  CONSTRAINT PK_STOCK_AVAIL_CTRL PRIMARY KEY (WAREHOUSE_ID, OWNER_ID, PRODUCT_ID),
  CONSTRAINT CK_AVAIL_UNALLOC CHECK (UNALLOC_RESERVED_QTY >= 0));

-- RESERVATION의 잔량 불변식을 행 단위 CHECK로
CONSTRAINT CK_RES_QTY CHECK (ALLOCATED_QTY BETWEEN 0 AND RESERVED_QTY
                         AND RESERVED_QTY + ISSUED_QTY <= REQUESTED_QTY
                         AND ISSUED_QTY >= 0)
-- STOCK_BALANCE
CONSTRAINT CK_BALANCE_ALLOC CHECK (ALLOCATED_QTY BETWEEN 0 AND ONHAND_QTY)

-- 가용재고 뷰 (요약)
CREATE OR REPLACE VIEW V_PRODUCT_AVAILABLE AS
SELECT C.WAREHOUSE_ID, C.OWNER_ID, C.PRODUCT_ID,
       NVL(SUM(F.ONHAND_QTY),0) ONHAND_QTY, NVL(SUM(F.ALLOCATED_QTY),0) ALLOCATED_QTY,
       NVL(SUM(F.HELD_QTY),0) HELD_QTY, C.UNALLOC_RESERVED_QTY,
       NVL(SUM(GREATEST(F.ONHAND_QTY - F.ALLOCATED_QTY - F.HELD_QTY, 0)),0)
         - C.UNALLOC_RESERVED_QTY AS AVAILABLE_QTY
  FROM STOCK_AVAIL_CTRL C
  LEFT JOIN V_SLICE_FREE F           -- AVAILABLE 상태, 픽킹 가능, TRANSIT 제외, 보류량 계산
         ON F.WAREHOUSE_ID = C.WAREHOUSE_ID AND F.OWNER_ID = C.OWNER_ID
        AND F.PRODUCT_ID = C.PRODUCT_ID
 GROUP BY C.WAREHOUSE_ID, C.OWNER_ID, C.PRODUCT_ID, C.UNALLOC_RESERVED_QTY;

-- 예약 처리 핵심 순서
SELECT REVISION_NO FROM STOCK_AVAIL_CTRL
 WHERE WAREHOUSE_ID = :wh AND OWNER_ID = :owner AND PRODUCT_ID = :prod FOR UPDATE;
SELECT AVAILABLE_QTY FROM V_PRODUCT_AVAILABLE      -- 잠금 획득 후 새 문장으로 계산
 WHERE WAREHOUSE_ID = :wh AND OWNER_ID = :owner AND PRODUCT_ID = :prod;
-- take = LEAST(req, avail) → RESERVATION INSERT, CTRL.UNALLOC_RESERVED_QTY += take, COMMIT
```

- **실행 결과 (원문 T03):** 보유 100에 세션 A가 80, 1초 뒤 세션 B가 70을 요청. B는 A가 커밋할 때까지 4초간 대기한 뒤 가용 20을 보고 20만 예약(PARTIAL). 총 예약 100, 가용 0. 원문 예시(보유 150, 예약 80, 할당 60)는 뷰에서 가용 70으로 나왔다.
- **\[문서\] 근거:** READ COMMITTED에서 "커밋되지 않은 다른 트랜잭션이 갱신한 행을 변경하려 하면 대기하고", 문장은 "문장이 열린 시점"에 일관된다 ([Data Concurrency and Consistency](https://docs.oracle.com/en/database/oracle/oracle-database/19/cncpt/data-concurrency-and-consistency.html)). 그래서 가용 계산은 반드시 잠금을 얻은 **다음** 문장에서 해야 한다. 가용을 먼저 읽고 잠그면 A의 커밋 전 값을 본다 \[추론, 문서 내용에서 도출\].
- **장단점:** 단순하고 증명 가능하다. 대신 제어행이 상품별 직렬화 지점이 되어 핫 SKU에서 초당 처리량이 제한된다. 한 건의 예약 트랜잭션이 수 ms이면 초당 수백 건이 상한이다 \[미측정, 추정\]. 핫 SKU가 문제가 되면 배치 예약(주문 묶음 단위로 한 번에 잠금)으로 완화한다.
- **검증:** T03 재현 테스트를 2세션이 아니라 50스레드로 돌려 "Σ RESERVED ≤ 가용 원천"을 확인. 핫 SKU 처리량과 대기 시간 p95/p99 측정.

### F-20 보류(HOLD)가 기존 예약·할당과 겹치는 경우 — P0 \[정책미정\]

- **기존 설계:** "출고제한과 예약이 겹치는 경우 교집합과 예약 해제/재할당 정책이 필요" (미확정).
- **문제점:** 보류는 예약 이후에도 걸린다. 예약 시점의 "총 예약 ≤ 가용"은 보류 순간 깨진다. 이미 구획에 할당된 수량이 리콜 LOT이면 그 할당은 출고하면 안 된다.
- **샘플 \[실행\]:** 보유 150(전부 L001), 예약 80 중 할당 60. L001 리콜 HOLD 후 뷰 결과: HELD 150, 미할당 예약 20, **가용 -20**. 할당 60은 리콜 LOT에 묶여 있다. 리콜와 기한경과를 동시에 건 뒤 리콜만 해제하면 HELD 150이 유지됐다(복수 사유 규칙 충족).
- **개선안:** (1) HOLD 등록도 감소 수불과 똑같이 STOCK\_AVAIL\_CTRL을 잠그고 수행한다. (2) 등록 후 가용 < 0이면 부족분만큼 예약을 "부족(SHORT)"으로 전환하거나 후순위 예약부터 해제한다. 어느 쪽인지는 BR-025\~056 확인이 필요하다 \[확인불가\]. (3) 보류 범위의 할당은 자동 해제하고 재할당 대상으로 돌린다. 피킹이 이미 끝난 수량은 출고 작업장 위치에 있으므로 그 구획에 별도 HOLD를 건다.
- **검증:** 위 샘플을 테스트로 고정하고, 처리 후 "가용 ≥ 0, 리콜 LOT에 OPEN 할당 0"을 확인.

### F-21 반영 트랜잭션의 멱등성·신규 구획·잠금 순서 — P0 (원문 R01, R02, T01\~T06)

- **기존 설계:** 의사코드 7장. 방향은 옳으나 구체적인 SQL과 충돌 처리가 없음.
- **개선안과 실행 결과:**

| 쟁점 | 설계 | 실행 결과 |
| --- | --- | --- |
| 멱등성 | `UK (SOURCE_SYSTEM, SOURCE_KEY)` + `PAYLOAD_HASH RAW(32)`. INSERT가 ORA-00001이면 기존 행의 해시를 비교해 같으면 이전 결과 반환, 다르면 CONFLICT | 같은 키 재전송 → DUPLICATE, 같은 키·다른 수량 → CONFLICT 판정 확인 |
| 멱등 키를 먼저 INSERT | 같은 키의 두 번째 요청은 첫 요청이 커밋/롤백할 때까지 유일 인덱스에서 대기한다. 그래서 "진행 중" 상태가 필요 없다 | 신규 구획 테스트와 같은 동작(아래)으로 확인 |
| 신규 구획 동시 생성 | 업무 UK가 유일한 방어선. INSERT(또는 MERGE) → ORA-00001이면 재조회. MERGE도 동시에는 ORA-00001을 낼 수 있으므로 재시도 로직은 필수 | 세션 A가 MERGE 후 미커밋, 세션 B가 같은 MERGE → B는 4초 대기 후 A 커밋 순간 ORA-00001. 구획은 1개 |
| 잔량 갱신 | `UPDATE ... SET ONHAND_QTY = ONHAND_QTY + :delta`, `SQL%ROWCOUNT = 0`이면 INSERT. 음수는 CHECK가 막음 | 보유 40에서 -50 → ORA-02290으로 거부, 원장·이벤트도 함께 롤백 |
| 잠금 순서 | 전역 순서: ① 수불 게이트(공유) → ② STOCK\_AVAIL\_CTRL(키 오름차순) → ③ STOCK\_BALANCE(SLICE\_ID 오름차순) → ④ RESERVATION/ALLOCATION → ⑤ 원장 INSERT. 증가만 하는 수불(입고)은 ②를 생략 가능 | 두 세션이 구획 90001↔90020을 역순으로 갱신 → 한쪽에 ORA-00060. 같은 순서로 갱신 → 두 번째가 2초 대기 후 정상 완료, 교착 없음 |
| 교착·재시도 | \[문서\] Oracle은 교착을 감지하면 **문장 하나만** 롤백하고 ORA-00060을 돌려주며, 보통 트랜잭션 전체를 명시적으로 롤백해야 한다. 엔진은 ORA-00060·ORA-00001(구획)에서 트랜잭션 전체를 롤백 후 제한 횟수 재시도한다. 멱등 키가 있으므로 재시도는 안전하다 | - |

- **샘플(신규 구획 함정) \[실행\]:** LOT 없는 상품에 `MERGE ... ON (S.LOT_ID = K.LOT_ID)`를 쓰면 NULL 비교가 항상 거짓이라 기존 구획을 못 찾고 매번 ORA-00001이 난다. ON 절은 `DECODE(S.LOT_ID, K.LOT_ID, 1, 0) = 1`.
- **장단점:** 모든 충돌이 DB 제약과 행 잠금으로 귀결되어 애플리케이션 분산 락이 필요 없다. 대신 엔진의 재시도 구현이 정확해야 하고, Spring의 트랜잭션 경계 밖에서 재시도해야 한다(10번 항목).
- **검증:** 원문 T01\~T06을 그대로 통합 테스트로. 특히 T06(역방향 이동 동시 실행)은 잠금 순서를 지키면 교착 0건, 일부러 역순으로 잠그면 ORA-00060이 나오는지 둘 다 확인해야 테스트가 의미 있다.

## 7. 현재고 500만 건, 일 수불 100만 건 환경의 물리 모델

**결론: 500만 행 현재고는 Oracle에서 큰 테이블이 아니다. 물리 설계의 핵심은 원장(5년 18억 행)과 WORK\_EVENT의 파티션·인덱스 전략, 그리고 핫 행 경합이다.** 아래 수치는 모두 행 수에서 계산한 추정이며 실측하지 않았다 \[미측정\].

### 용량 추정 (가정: 원장 100만 행/일, 이벤트 50만/일, 구획 500만)

| 테이블 | 행 수 | 파티션 | 비고 |
| --- | --- | --- | --- |
| STOCK\_SLICE / STOCK\_BALANCE | 각 500만 | 불필요 \[추론\] | 행당 수십 바이트. 버퍼 캐시에 대부분 상주 가능한 크기로 보이나 확인 필요 |
| STOCK\_LEDGER | 월 3,000만, 5년 18.25억 | BUSINESS\_DATE 월 단위 INTERVAL RANGE | 원문 9.1 구조 유지 |
| WORK\_EVENT | 월 1,500만, 5년 9억 (이벤트당 평균 2레그 가정) | BUSINESS\_DATE 월 단위 | 원문에 없던 항목. 아래 F-22 |
| STOCK\_MONTH\_BALANCE | 월 500만(0 재고 구획 제외 시 감소) | PERIOD\_MONTH | 활성 구획만 저장하는 규칙 검토 |
| DAILY\_MOVEMENT\_SUM (V1.2) | 일 50만, 5년 9.1억 | BUSINESS\_DATE 월 단위 | 희소 일재고와 행 수 동일 |

### F-22 파티션·인덱스 설계 — P2

- **기존 설계:** STOCK\_LEDGER만 월 파티션 + local PK + local (SLICE\_ID, BUSINESS\_DATE). WORK\_EVENT의 물리 설계는 없음.
- **문제점과 개선안:**
  1. **Local unique 인덱스 제약 \[문서\]:** "파티션 컨럼이 인덱스 컨럼의 부분집합일 때만 local 인덱스를 UNIQUE로 만들 수 있다" ([Index Partitioning](https://docs.oracle.com/en/database/oracle/oracle-database/19/vldbg/index-partitioning.html)). 원문이 PK 앞에 BUSINESS\_DATE를 넣은 이유가 이것이며 올바르다.
  2. **WORK\_EVENT의 멱등 UK는 파티션 키를 포함할 수 없다.** (SOURCE\_SYSTEM, SOURCE\_KEY)는 날짜와 무관하게 유일해야 하므로 global 인덱스가 된다. \[문서\] 테이블 파티션을 DROP/TRUNCATE/MOVE하면 "global 인덱스의 모든 파티션이 영향을 받는다". 따라서 5년 보존 후 파티션 삭제 시 인덱스 유지 절차(예: `UPDATE GLOBAL INDEXES`)가 필요하다 \[추론: 해당 절의 19c 동작은 이번에 문서로 확인하지 않음\]. 대안은 멱등 창(예: 90일)만 보관하는 별도 EVENT\_INBOX에 UK를 두고, WORK\_EVENT는 local 인덱스만 갖게 하는 것이다. 이 경우 90일이 지난 재전송은 중복 감지가 안 된다는 정책 합의가 필요하다 \[정책미정\].
  3. **이벤트 ID로 원장을 찾을 때는 항상 업무일자를 함께 준다.** EVENT\_ID만 주면 local 인덱스를 모든 파티션(5년이면 60개)에서 탐색한다 \[추론\]. 5번 항목의 역분개 SQL은 `JOIN WORK_EVENT E ON ... AND E.BUSINESS_DATE = L.BUSINESS_DATE`로 날짜를 전달한다.
  4. **압축과 라이선스 \[문서\]:** Oracle Partitioning과 Advanced Compression은 EE의 추가 비용 옵션이고 SE2에서는 파티션을 쓸 수 없다. Basic Table Compression은 EE에 포함된다 ([Licensing Information](https://docs.oracle.com/en/database/oracle/oracle-database/19/dblic/Licensing-Information.html)). 제품을 판매할 계획이라면 **고객사 에디션이 SE2일 때의 대안**(연도별 테이블 + UNION ALL 뷰, 또는 보존기간 삭제 배치)을 설계에 넣어야 한다. 이것은 범용 솔루션 목표에서 가장 현실적인 물리 설계 리스크다.
  5. **오래된 파티션의 소급 INSERT:** 소급 정정은 과거 월 파티션에 행을 넣는다. 과거 파티션을 읽기 전용 테이블스페이스로 옮기거나 압축하려면 "몇 개월 이전까지 소급 허용"을 정책으로 막아야 한다. 권고는 "직전 확정월까지만 소급, 그 이전은 당월 반영"(9번 항목)이다.
  6. **핫 행:** 인기 상품의 STOCK\_BALANCE·STOCK\_AVAIL\_CTRL 행에 갱신이 몰린다. 행 잠금은 피할 수 없으므로 트랜잭션을 짧게 유지(잠금 후 외부 호출 금지)하는 것이 유일한 근본 대책이다. 블록 단위 경합(ITL)이 관측되면 INITRANS·PCTFREE 조정을 검토한다 \[추론, 측정 후 결정\].
- **개선 SQL \[실행\]:**

```sql
-- 원장: 원문 9.1 + 이벤트 조회용 local 인덱스
CREATE INDEX IX_LEDGER_SLICE_DATE ON STOCK_LEDGER (SLICE_ID, BUSINESS_DATE) LOCAL;
CREATE INDEX IX_LEDGER_EVENT      ON STOCK_LEDGER (EVENT_ID) LOCAL;
-- 일별 수불요약(방식 D)도 같은 파티션 체계
CREATE TABLE DAILY_MOVEMENT_SUM (
  BUSINESS_DATE DATE NOT NULL, SLICE_ID NUMBER(15) NOT NULL,
  INC_QTY NUMBER(18,3) DEFAULT 0 NOT NULL, DEC_QTY NUMBER(18,3) DEFAULT 0 NOT NULL,
  LEG_COUNT NUMBER(9) DEFAULT 0 NOT NULL,
  CONSTRAINT PK_DAILY_MOVEMENT_SUM PRIMARY KEY (BUSINESS_DATE, SLICE_ID) USING INDEX LOCAL,
  CONSTRAINT FK_DMS_SLICE FOREIGN KEY (SLICE_ID) REFERENCES STOCK_SLICE,
  CONSTRAINT CK_DMS_FLOW CHECK (INC_QTY >= 0 AND DEC_QTY >= 0))
PARTITION BY RANGE (BUSINESS_DATE) INTERVAL (NUMTOYMINTERVAL(1, 'MONTH'))
(PARTITION P_BEFORE_2026 VALUES LESS THAN (DATE '2026-01-01'));
CREATE INDEX IX_DMS_SLICE_DATE ON DAILY_MOVEMENT_SUM (SLICE_ID, BUSINESS_DATE) LOCAL;
```

- **원문 SQL 검증:** 원문 9.1의 STOCK\_LEDGER DDL과 `UK_EVENT_DATE`, 복합 FK는 23ai Free에서 오류 없이 생성됐다 \[실행\]. 원문 9.5의 `LAST_VALUE(... IGNORE NULLS) OVER (... ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)` 이월 쿼리도 원문 표(12.02→130, 12.04→0, 12.07→40)와 같은 결과를 냈다 \[실행\]. 문법 오류는 찾지 못했다.
- **화면 페이징 (원문 R27):** "상품 100건 선조회 후 재고 계산"은 상품코드 정렬에는 맞지만 "재고 많은 순" 정렬·"가용 > 0" 필터에는 맞지 않는다. 이런 화면이 필수라면 (센터, 소유자, 상품) 단위 보유·가용 합계를 STOCK\_AVAIL\_CTRL에 컬럼으로 두고 반영 트랜잭션에서 함께 갱신하는 것을 검토한다. 단, 제어행 경합이 입고까지 늘어난다 \[미측정\].
- **REDO 추정 \[미측정\]:** 레그 1건당 원장 INSERT + 인덱스 3개 + 잔량 UPDATE + 이벤트 INSERT가 발생한다. 레그당 REDO를 수백 바이트\~수 KB로 가정하면 일 100만 레그에 수백 MB\~수 GB다. 범위가 넓어 실측이 없으면 의미가 없다. `V$MYSTAT`의 'redo size'를 1만 건 반영 전후로 측정해 레그당 값을 구한 뒤 계산한다.
- **검증:** `DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST +PARTITION')`로 원장 조회가 의도한 파티션만 읽는지(Pstart/Pstop) 확인. 원문 14장 벤치마크 목록은 그대로 유효하다.

## 8. 일재고 방식 비교: 전체(A)·희소(B)·월마감+원장(C)·월마감+일별 수불집계(D)

**결론: V1은 C(월 기준점 + 원장)로 시작하고, 센터 전체 과거일 조회가 느리다는 것이 측정되면 D(일별 수불요약)를 추가한다. 기존 제안인 B(희소 일재고)는 권하지 않는다.** 이유는 하나다. B와 A는 기말(상태)을 저장하므로 소급 정정이 들어오면 그 날 이후 행을 모두 다시 써야 하고, D는 수불(흐름)을 저장하므로 그 날 한 행만 고치면 된다. D는 B와 행 수가 같으면서(수불 있는 구획·일만 저장) DAILY\_CARRY·"0 전환 행"·직전 행 탐색이 필요 없다.

### 비교표

| 항목 | A 전체 일재고 | B 희소 일재고 | C 월 기준점 + 원장 | D 월 기준점 + 일별 수불요약 |
| --- | --- | --- | --- | --- |
| 저장하는 것 | 기말(상태), 모든 구획·일 | 기말(상태), 수불 있는 구획·일 | 없음(월 기준점만) | 증가·감소(흐름), 수불 있는 구획·일 |
| 일 생성 행 (가정) | 500만 | 약 50만 | 0 | 약 50만 |
| 5년 행 수 | 91.25억 | 9.1억 | 0 (+월 기준점 3억) | 9.1억 (+월 기준점 3억) |
| 보조 구조 | 없음 | DAILY\_CARRY, 0 전환 행, 초기 기준점 | 월 기준점 | 월 기준점 |
| 12.02 귀속 +10 소급 시 고칠 행 (원문 8.3 샘플, 12.07 기준) | 6행 (12.02\~12.07) | 4행 (12.02 신규, 12.03·12.05·12.06 수정) + CARRY | 0행 | **1행** \[실행\] |
| 소급이 전월이면 | 전월 남은 날 + 당월 전체 | 더 많음(이후 모든 희소 행) | 이후 월 기준점 델타 가산 | 1행 + 이후 월 기준점 델타 가산 |
| 특정 구획 30일 조회 | 최대 30행 직접 | 기간 내 행 + 직전 행 탐색 | 기준점 + 해당 구획 원장 행 | 기준점 + 최대 31행 누적 |
| 센터 전체 특정일 조회 | 그 날 파티션 읽기 | 구획마다 직전 행 탐색(가장 불리) | 기준점 500만 + 당월 원장 최대 3,000만 집계 | 기준점 500만 + 요약 최대 1,550만 집계 |
| 0 재고·무수불 구분 | 직접 기록 | 0 전환을 반드시 기록해야 함(누락 시 직전 양수 오조회) | 계산으로 자연스럽게 | 계산으로 자연스럽게 |
| 순증감 0인 날 | 기록 | 기록 필요 | 원장 보존 | LEG\_COUNT > 0으로 구분 |
| 재생성 | 원장에서 전체 재계산 | CARRY까지 순차 재구성 | 해당 없음 | 날짜 범위 GROUP BY 1회 (날짜 간 독립) |
| 복잡도 | 낮음 | 높음 | 낮음 | 낮음\~중간 |

용량·행 수는 원문 가정(500만 구획, 변경률 10%)에서 계산했고, 조회 비용 비교는 읽는 행 수 기준의 상대 비교다. 실제 응답 시간은 측정하지 않았다 \[미측정\]. 특히 "구획당 월 평균 원장 행 수"는 일 100만 ÷ 500만 × 30 ≈ 6행이지만, 실제로는 핫 구획에 몰려 분포가 크게 치우칠 것이다 \[추론\].

### 업무별 권고

| 업무 | 권고 방식 | 이유 |
| --- | --- | --- |
| 화면: 특정 상품·구획의 기간 수불부 | C (V1), D (V1.2) | 읽는 행이 적고 소급에 강함 |
| 월말 공식 재고 | CLOSE\_BALANCE | 승인된 불변 스냅샷 |
| 센터 전체 과거일 재고 보고 | D, 느리면 (센터, 상품) 단위 일별 수불요약을 추가 | 구획 단위보다 행 수가 크게 작음 \[미측정\] |
| 외부 재고대사(일 20만 대상) | D 또는 대사 시점의 STOCK\_BALANCE 스냅샷 | 대사 기준시각을 고정해야 함(9번 항목 게이트) |
| 법적으로 "매일의 전체 재고 기록"이 요구되는 경우 | A, 단 구획이 아니라 상품 단위 | 요구사항 존재 여부 \[확인불가\] |

### 방식 D의 조회 SQL \[실행\]

원문 8.3 샘플(11월 기말 100, 12월 1일 +50/-20, 3일 -130, 5일 +40, 6일 +25/-25)을 원장에 넣고 아래 SQL로 조회하자 원문 표와 같은 기말(130, 130, 0, 0, 40, 40, 40)이 나왔다. 12.02 귀속 +10 정정 후에는 요약 1행만 바뀌고 기말이 130, 140, 10, 10, 50, 50, 50으로 바뀌었다. 요약과 원장 재계산의 차이(MINUS)는 0행이었다.

```sql
-- 적재: 날짜 범위 단위, 재실행해도 같은 결과 (배치)
MERGE INTO DAILY_MOVEMENT_SUM D
USING (SELECT BUSINESS_DATE, SLICE_ID,
              SUM(CASE WHEN SIGNED_QTY > 0 THEN SIGNED_QTY ELSE 0 END) INC_QTY,
              SUM(CASE WHEN SIGNED_QTY < 0 THEN -SIGNED_QTY ELSE 0 END) DEC_QTY,
              COUNT(*) LEG_COUNT
         FROM STOCK_LEDGER
        WHERE BUSINESS_DATE >= :fromDate AND BUSINESS_DATE < :toDate
        GROUP BY BUSINESS_DATE, SLICE_ID) S
ON (D.BUSINESS_DATE = S.BUSINESS_DATE AND D.SLICE_ID = S.SLICE_ID)
WHEN MATCHED THEN UPDATE SET D.INC_QTY = S.INC_QTY, D.DEC_QTY = S.DEC_QTY, D.LEG_COUNT = S.LEG_COUNT
WHEN NOT MATCHED THEN INSERT (BUSINESS_DATE, SLICE_ID, INC_QTY, DEC_QTY, LEG_COUNT)
  VALUES (S.BUSINESS_DATE, S.SLICE_ID, S.INC_QTY, S.DEC_QTY, S.LEG_COUNT);

-- 조회: 달력 + 요약 LEFT JOIN + 월 기준점에서 누적
WITH CAL AS (SELECT :monthStart + LEVEL - 1 D FROM DUAL
             CONNECT BY LEVEL <= :baseDate - :monthStart + 1),
F AS (SELECT C.D, NVL(S.INC_QTY,0) INC_QTY, NVL(S.DEC_QTY,0) DEC_QTY, NVL(S.LEG_COUNT,0) LEGS
        FROM CAL C LEFT JOIN DAILY_MOVEMENT_SUM S
          ON S.BUSINESS_DATE = C.D AND S.SLICE_ID = :sliceId)
SELECT F.D BUSINESS_DATE,
       M.OPENING_QTY + SUM(F.INC_QTY - F.DEC_QTY) OVER (ORDER BY F.D)
                     - (F.INC_QTY - F.DEC_QTY)            AS OPENING_QTY,
       F.INC_QTY, F.DEC_QTY,
       M.OPENING_QTY + SUM(F.INC_QTY - F.DEC_QTY) OVER (ORDER BY F.D) AS CLOSING_QTY,
       F.LEGS
  FROM F CROSS JOIN STOCK_MONTH_BALANCE M
 WHERE M.SLICE_ID = :sliceId AND M.PERIOD_MONTH = :monthStart
 ORDER BY F.D;
```

### 주의할 점

- D는 STOCK\_MONTH\_BALANCE가 소급 원장까지 반영하고 있어야 맞다(5번 항목 F-18-2). 기준점과 요약을 같은 원장 범위에서 갱신하는 것이 정합성의 전제다.
- 구획이 월 중간에 처음 생기면 그 달 기준점 행이 없다. 구획 생성 시 OPENING 0인 기준점 행을 함께 만들거나, 조회에서 "기준점 없음 = 구획 생성 전 0"으로 해석한다. 후자는 "미집계"와 구분이 안 되므로 전자를 권한다. 원문의 "미집계·관리대상 아님을 0과 구분" 원칙과 같다.
- D의 "월 내 누적"은 최대 31행이므로 구획 단위 조회는 가볍다. 센터 전체 조회는 최대 1,550만 행 집계라 배치·보고서용이며 화면 응답용이 아니다 \[추론\].
- 원문의 "DAILY\_MOVEMENT\_SUMMARY(구획+일자+회차+수불유형)"처럼 수불유형을 Grain에 넣으면 수불부의 입고/출고/이동/조정 열을 바로 만들 수 있다. 행 수는 유형 수만큼 늘어난다. 보고서 요구가 확정되면 정한다 \[정책미정\]. "회차"는 넣지 않는다. 요약은 항상 원장의 현재 합이며 버전을 갖는 것은 공식 마감뿐이다.

## 9. 과거 수불 소급 정정과 월마감 이후 재처리

**결론: 소급 처리의 안전성은 "정책"보다 먼저 "게이트"에서 나온다.** 마감·집계 배치가 읽는 원장 범위를 고정하는 센터별 수불 게이트를 두면 원문 R07(집계 일관성), R08(마감 동시성), T13이 한 꺼번에 해결된다. 그 위에 소급 범위를 3단계로 나누는 정책을 얹는다.

### F-23 마감 승인과 과거 귀속 수불의 경쟁 — P0 (원문 R07, R08, T13)

- **기존 설계:** "마감 승인 도중 과거 귀속 업무가 커밋되는 race condition을 어떻게 차단/감지할지 미확정." POSTED\_AT cutoff는 커밋 가시성 기준으로 부족하다고 올바르게 지적.
- **문제점:** 반영 트랜잭션이 "기간 OPEN"을 확인한 뒤 커밋하기 전에 마감 배치가 집계를 끝내면, 그 원장은 마감에도 없고 다음 달에도 없는 "유령 수불"이 된다. 현재고에는 반영됐으므로 다음 달 대사가 원인 불명으로 어긋난다.
- **샘플:**

| 시각 | 반영 트랜잭션 T1 (11월 30일 귀속 출고 -5) | 마감 배치 T2 (11월) |
| --- | --- | --- |
| 23:59:58 | 11월 기간 OPEN 확인, 원장 INSERT |  |
| 23:59:59 |  | 상태 CLOSING, 11월 원장 집계(T1 미커밋이라 안 보임) |
| 00:00:01 | COMMIT |  |
| 00:00:05 |  | 11월 기말 100으로 확정. 실제는 95 |

- **개선안: 센터별 공유/배타 게이트**
  1. 반영 트랜잭션은 시작 시 `DBMS_LOCK.REQUEST(센터 게이트, S_MODE, release_on_commit => TRUE)`를 얻는다. S 모드끼리는 서로 막지 않는다.
  2. 그 다음 문장에서 `WAREHOUSE.CLOSED_THROUGH_DATE`를 읽어 `BUSINESS_DATE > CLOSED_THROUGH_DATE`인지 확인한다. 아니면 거부하거나 정책에 따라 귀속일을 바꾼다(아래 F-24).
  3. 마감·일배치는 `X_MODE`를 요청한다. 진행 중인 반영이 모두 커밋되면 X를 얻고, `CLOSED_THROUGH_DATE = D`로 갱신 후 COMMIT(잠금 해제).
  4. 이후 배치는 잠금 없이 `BUSINESS_DATE <= D` 원장을 집계한다. 이 범위에는 승인된 소급 정정 외에 더 이상 행이 들어오지 않는다. 소급 정정은 가산형 구조(월 기준점·일별 요약)를 스스로 갱신하므로 배치와 이중 반영되지 않는다.
  5. 센터 간 이동처럼 두 센터에 레그가 있는 이벤트는 두 게이트를 WAREHOUSE\_ID 오름차순으로 S 획득한다.
- **개선 SQL \[실행\]:**

```sql
-- 반영 트랜잭션 시작부 (PL/SQL 또는 MyBatis에서 CALL)
DECLARE r INTEGER;
BEGIN
  -- 주의: ALLOCATE_UNIQUE는 COMMIT을 수행한다(아래). 숫자 락 ID를 쓴다.
  r := DBMS_LOCK.REQUEST(id => 100000 + :warehouseId, lockmode => DBMS_LOCK.S_MODE,
                         timeout => 5, release_on_commit => TRUE);
  IF r NOT IN (0, 4) THEN RAISE_APPLICATION_ERROR(-20010, 'STOCK_GATE_BUSY:'||r); END IF;
END;
-- 게이트 획득 후 다음 문장에서 확인
SELECT CLOSED_THROUGH_DATE FROM WAREHOUSE WHERE WAREHOUSE_ID = :warehouseId;

-- 마감/일배치
DECLARE r INTEGER;
BEGIN
  r := DBMS_LOCK.REQUEST(id => 100000 + :warehouseId, lockmode => DBMS_LOCK.X_MODE,
                         timeout => 60, release_on_commit => TRUE);
  IF r <> 0 THEN RAISE_APPLICATION_ERROR(-20011, 'GATE_X_TIMEOUT:'||r); END IF;
  UPDATE WAREHOUSE SET CLOSED_THROUGH_DATE = :closeDate WHERE WAREHOUSE_ID = :warehouseId;
  COMMIT;   -- X 해제. 이후 집계는 잠금 없이 수행
END;
```

- **실행 결과:** 반영 세션 2개가 동시에 S를 얻었다(같은 초). 마감 세션은 11:04:01에 X를 요청해 두 반영이 커밋된 11:04:04에 획득했다. X 대기 중에 들어온 새 반영(S, timeout 1초)은 반환값 1(timeout)로 막혔다. 즉 X 요청이 대기하는 동안 뒤따라오는 S가 끼어들지 못했다. 이 대기열 순서는 23ai Free에서 관측한 것이며 19c 문서로 확인하지는 않았다.
- **실행으로 발견한 함정:** `DBMS_LOCK.ALLOCATE_UNIQUE`를 호출하자 진행 중이던 INSERT가 커밋됐다(ROLLBACK 후에도 행이 남음) \[실행\]. 반영 트랜잭션 안에서 호출하면 원자성이 깨지므로, 숫자 락 ID를 쓰거나 핸들을 기동 시 한 번만 구해 캐시해야 한다.
- **대안:** DBMS\_LOCK을 쓰지 않으려면 "마감 배치는 상태를 CLOSING으로 바꾼 뒤 일정 시간(최대 트랜잭션 시간 이상) 기다렸다가 집계"하는 방법이 있다. 구현은 쉽지만 대기 시간이 추측이라 보장이 아니다. 센터 행을 `SELECT FOR UPDATE`로 잠그면 반영끼리 직렬화되어 처리량이 무너진다.
- **장단점:** POSTED\_AT·SCN cutoff 없이 "날짜 D 이하는 닫혔다"가 정확히 성립한다. 대신 반영마다 락 호출 1회가 더해지고 \[미측정\], 마감 대기 중 반영이 잠시 멈춘다. DBMS\_LOCK 실행 권한이 필요하다.
- **검증:** 원문 T13을 위 샘플 표의 시간 순서대로 재현해 11월 마감이 95이거나, T1이 거부되어 12월로 귀속되는지 확인한다.

### F-24 소급 범위와 재마감 정책 — P1 \[정책미정, 회계 확인 필요\]

- **기존 설계:** "당월 반영 또는 승인된 소급 정정/재마감" 두 대안만 제시.
- **개선안: 3단계 규칙** (기본값 제안이며 회계 정책으로 확정해야 함)

| 발견 시점의 귀속일 | 처리 | BUSINESS\_DATE | ORIGINAL\_BUSINESS\_DATE | 공식 마감 |
| --- | --- | --- | --- | --- |
| 열린 기간(CLOSED\_THROUGH\_DATE 이후) | 일반 반영 | 실제 귀속일 | NULL | 영향 없음 |
| 직전 확정월, 재마감 허용 기한 이내 | 승인 후 소급 반영 + 재마감 | 실제 귀속일(과거) | NULL | 그 달 새 CLOSE\_VERSION, 이후 달이 닫혀 있으면 연쇄 재마감 |
| 그 이전 | 당월 반영(전기 오류 수정 성격) | 정정 처리일(현재) | 실제 귀속일 | 영향 없음, 보고서에 "전기 귀속 정정" 별도 표시 |

- **샘플(원문 10장):** 11월 확정 100, 12월 8일에 11월 28일 귀속 +20 발견. 재마감 허용 기한(예: 익월 10일) 이내이므로 2단계. 원장 +20(BUSINESS\_DATE 11-28), STOCK\_MONTH\_BALANCE 11월 INC +20·12월 OPENING +20, 현재고 60. 11월 CLOSE\_VERSION v2(기말 120) 생성·승인 후 CURRENT\_VERSION\_ID 교체, v1은 SUPERSEDED로 보존. 12월은 아직 OPEN이므로 연쇄 없음. **\[실행: v1 SUPERSEDED 기말 100, v2 APPROVED 기말 120이 CURRENT, 재마감 전후 현재고 60 불변\]**
- **이중 반영 방지 원칙:** 재마감은 **공식 스냅샷을 다시 찍는 일**이며 원장·현재고·기준점을 건드리지 않는다. 수량 변화는 정정 이벤트가 이미 한 번 반영했다. 원문의 "재마감 때 현재고 이중 증감"(R06) 위험은 이 역할 분리로 사라진다.
- **재마감 생성 SQL \[실행\]:**

```sql
-- 새 버전의 상세 = 게이트 획득 후 계산 기준점의 스냅샷
INSERT INTO CLOSE_BALANCE (VERSION_ID, SLICE_ID, OPENING_QTY, INC_QTY, DEC_QTY)
SELECT :newVersionId, M.SLICE_ID, M.OPENING_QTY, M.INC_QTY, M.DEC_QTY
  FROM STOCK_MONTH_BALANCE M JOIN STOCK_SLICE S ON S.SLICE_ID = M.SLICE_ID
 WHERE M.PERIOD_MONTH = :periodMonth AND S.WAREHOUSE_ID = :warehouseId;
-- 승인 시
UPDATE CLOSE_VERSION SET STATUS = 'SUPERSEDED'
 WHERE PERIOD_ID = :periodId AND VERSION_ID = :oldVersionId;
UPDATE CLOSE_VERSION SET STATUS = 'APPROVED', APPROVED_AT = SYSTIMESTAMP
 WHERE VERSION_ID = :newVersionId;
UPDATE CLOSE_PERIOD SET CURRENT_VERSION_ID = :newVersionId, STATUS = 'CLOSED'
 WHERE PERIOD_ID = :periodId;
```

- **장단점:** 소급 범위가 제한되어 연쇄 재마감이 드물고, 오래된 파티션을 읽기 전용으로 만들 수 있다. 대신 3단계의 수불부는 "실제 귀속월"과 "반영월"이 다르므로 보고서가 ORIGINAL\_BUSINESS\_DATE를 읽어 별도 표시해야 한다.
- **검증:** 원문 T11(월마감 이후 전월 소급) + "재마감 후 현재고 불변" + "CURRENT\_VERSION\_ID가 항상 APPROVED 버전" 점검 쿼리.

### 원문 질문에 대한 짧은 답

- **"다단계 집계가 동일 SCN을 읽는다고 가정할 수 없다" (원문 11장):** 맞다. \[문서\] READ COMMITTED는 문장 단위 일관성이다. 게이트로 범위를 닫으면 여러 문장이 같은 결과를 보므로 SCN 고정이 필요 없다. 게이트 밖의 조회(예: 현재고 대사)는 `AS OF SCN` 또는 한 문장 내 조인으로 해결한다.
- **"DAILY\_CARRY 정정 누락" (R06):** CARRY가 없으므로 문제 자체가 사라진다.

## 10. Java 기반 공통 재고관리 엔진 개발 방향

**결론: 엔진은 "레그 목록을 받아 원자적으로 반영하는 하나의 입구"만 가지고, 전표·업무 상태는 모르게 만든다.** 원문 7장의 의사코드 순서는 맞다. 여기서는 그것을 Spring/MyBatis 구조로 바꾸고, 실행에서 드러난 함정(재시도 위치, ALLOCATE\_UNIQUE 커밋, NULL MERGE)을 반영한다. 아래 Java 코드는 설계 스케치이며 컴파일하지 않았다 \[미실행\].

### 계층 구조

| 계층 | 책임 | 모르는 것 |
| --- | --- | --- |
| 업무 모듈 (입고·출고·이동·실사·조정) | 전표 상태 전이, 업무 규칙, StockCommand 생성 | 원장·잔량 테이블 |
| StockPostingService (엔진 입구) | 멱등성, 게이트, 구획 해결, 잠금 순서, 불변식 검증, 원장·잔량·예약 반영, 아웃박스 | 전표 종류와 화면 |
| Policy 인터페이스 | 음수재고 허용, 할당 전략(FIFO/FEFO), 업무일 계산, 소급 범위 | 트랜잭션 |
| Mapper (MyBatis) | 집합 SQL, 배치 INSERT | 비즈니스 규칙 |
| Batch (Spring Batch) | 월 기준점·일별 요약 갱신, 마감 스냅샷, 대사 | 개별 반영 로직 (엔진 호출 없음, SQL 집합 처리) |

### 엔진 인터페이스 스케치 \[미실행\]

```java
public record StockKey(long ownerId, long locationId, long productId,
                       Long lotId /* nullable */, StockStatus status) {}

public record StockLeg(StockKey key, BigDecimal signedQty, MovementType type,
                       Long allocationId /* 출고 시 */, List<Long> serialIds) {}

public record StockCommand(String sourceSystem, String sourceKey,
                           EventType eventType, OffsetDateTime occurredAt,
                           SourceDocRef sourceDoc, Long reversalOfEventId,
                           List<StockLeg> legs) {
  public byte[] payloadHash() { /* 정렬된 레그의 정규화 문자열 SHA-256 */ }
}

public sealed interface PostingResult {
  record Posted(long eventId) implements PostingResult {}
  record Duplicate(long eventId) implements PostingResult {}   // 같은 키·같은 내용
  record Conflict(long eventId) implements PostingResult {}    // 같은 키·다른 내용
  record Rejected(String code) implements PostingResult {}     // 재고 부족, 마감된 기간 등
}
```

### 트랜잭션 경계와 재시도 \[미실행\]

```java
@Service
public class StockPostingFacade {               // 트랜잭션 밖: 재시도 담당
  private final StockPostingTx tx;
  public PostingResult post(StockCommand cmd) {
    for (int attempt = 1; ; attempt++) {
      try {
        return tx.postOnce(cmd);                // 별도 Bean → 프록시를 거쳐 새 트랜잭션
      } catch (DeadlockLoserDataAccessException | SliceRaceException e) {
        if (attempt >= 3) throw e;              // ORA-00060, 신규 구획 ORA-00001
        backoff(attempt);                       // 멱등 키 덕분에 재시도는 안전
      }
    }
  }
}

@Component
class StockPostingTx {
  @Transactional(isolation = Isolation.READ_COMMITTED, timeout = 5)
  public PostingResult postOnce(StockCommand cmd) {
    gate.acquireShared(cmd.warehouseIdsSorted());            // DBMS_LOCK 숫자 ID, S_MODE
    var claim = events.tryInsert(cmd);                       // UK 충돌 → 해시 비교
    if (claim.isExisting()) return claim.asDuplicateOrConflict();
    policy.checkPeriodOpen(cmd);                             // CLOSED_THROUGH_DATE, 소급 규칙
    var slices = sliceResolver.resolveOrCreate(cmd.keys());  // 업무 UK, DECODE 비교
    ctrl.lockSorted(cmd.availScopesNeedingLock());           // 감소·예약·보류만
    balances.lockSorted(slices.ids());                       // SLICE_ID 오름차순 FOR UPDATE
    invariants.check(cmd, slices);                           // 부족, 이동 균형, Serial, 할당
    ledger.insertBatch(claim.eventId(), cmd.legs(), slices); // ExecutorType.BATCH
    balances.applyNetDelta(slices.netDeltas());              // qty = qty + :delta
    reservations.apply(cmd);                                 // 출고 시 예약·할당 차감
    serials.move(cmd);
    outbox.add(claim.eventId(), cmd);                        // ERP 연계용
    return new PostingResult.Posted(claim.eventId());
  }
}
```

### 구현 원칙

1. **재시도는 @Transactional 바깥에서.** 같은 클래스 내부 호출은 프록시를 거치지 않아 새 트랜잭션이 열리지 않는다(원문 11장의 "별도 Bean 경유"와 같은 이유). \[문서\] Oracle은 교착 시 문장 하나만 롤백하므로, 트랜잭션 전체를 롤백하고 처음부터 다시 해야 한다.
2. **잠금 후에는 외부 호출 금지.** HTTP·메시지 발행은 아웃박스 테이블에 쓰고 커밋 후 별도 프로세스가 전송한다. 핫 SKU 경합을 줄이는 가장 효과적인 방법이다.
3. **집계는 SQL, 판단은 Java.** 원문 11장의 권고대로 일배치·마감은 INSERT SELECT/MERGE 한두 문장으로 끝낸다. Spring Batch의 chunk 처리는 행별 업무 판단이 필요한 경우(외부 대사 결과 생성 등)에만 쓴다. 배치는 엔진을 호출하지 않는다. 재고 변동은 오직 엔진을 통해서만 일어난다.
4. **레그 수준 API를 노출하지 말고 업무 동사를 노출한다.** `receive`, `issue`, `move`, `changeStatus`, `changeOwner`, `adjust`, `reverse`가 레그 목록을 만들고, 이동·상태전환의 균형(상품·LOT·소유자별 합 0)을 여기서 보장한다. 5번 항목의 레그 균형 검사 SQL을 일일 대사로 돌려 이중으로 확인한다.
5. **멱등 키는 호출자가 만든다.** (SOURCE\_SYSTEM, SOURCE\_KEY)는 "업무적으로 한 번만 일어나야 하는 일"을 가리켜야 한다. 예: 반입 확정 행 ID + 확정 차수. "요청 마다 UUID"는 재전송을 구분하지 못한다. 원문의 "재전송과 새 분할업무의 구분"이 여기서 결정된다.
6. **테스트는 실제 Oracle로.** 이번 검토에서 쓴 `gvenzl/oracle-free` 컨테이너를 Testcontainers로 띄우면 제약·잠금·교착을 CI에서 재현할 수 있다. 단, Free는 23ai이므로 19c 전용 동작은 별도 19c 환경에서 확인해야 한다.
7. **속성 기반 테스트.** 무작위 명령 수천 개를 여러 스레드로 돌린 뒤 다음을 확인한다. ① Σ원장 + 기준점 = 현재고 ② 현재고 ≥ 0 ③ Σ할당 = 구획 ALLOCATED ④ 가용 ≥ 0(보류 없을 때) ⑤ 이동·전환 이벤트의 균형 ⑥ Serial당 보유 위치 ≤ 1. jqwik 같은 도구를 쓸 수 있다.

### 원문과의 차이

- 원문의 별도 구현 학습(STOCK\_MOVEMENT, ON\_HAND\_QTY, RESERVED\_QTY 등)은 구획별 RESERVED\_QTY를 쓴다. 이 검토의 권고는 구획에는 ALLOCATED\_QTY만, 미할당 예약은 제어행에 두는 것이다. 두 구현을 합칠 때 이 차이를 먼저 통일해야 한다.
- 원문의 InventoryCorrectionJob(정정 구획·최초 영향일 선정 후 후속 일재고 재계산)은 필요 없다. 가산형 구조에서는 정정 이벤트 자체가 영향을 끝낸다.

## 11. 범용 물류관리 솔루션과 ERP로의 확장성

**판정: 원장 중심 구조는 ERP 확장에 유리하지만, 현재 설계 그대로는 확장이 어렵다.** 이유는 세 가지다. 소유자·법인 차원이 재고 키에 없고(F-01), 회계 원가층의 역할을 RECEIPT\_LAYER가 재고 키 안에서 일부 떠맡고 있으며(F-13), 공통 DOC/DOC\_LINE이 구매·판매·생산 전표까지 흡수하려는 방향이다(F-16).

### 확장 원칙

1. **재고 엔진은 수량만, 금액은 원가 모듈이.** 원가 모듈은 아웃박스로 원장 레그를 받아 VALUATION\_ENTRY(EVENT\_ID, LEG\_NO, 금액, 원가층 ID)를 만든다. FIFO 원가층(COST\_LAYER)은 여기서 (법인, 품목, 입고레그) 단위로 관리한다. 물류 FIFO/FEFO 할당과 회계 원가 흐름이 달라도 서로 간섭하지 않는다. 원문의 "물리 할당 정책과 회계 원가평가 정책은 별개" 원칙을 구조로 구현하는 방법이다.
2. **재고 키의 소유자가 법인을 결정한다.** OWNER(PARTY) → LEGAL\_ENTITY(법인) 관계를 두면, 법인 간 이동은 `move` + `changeOwner` 이벤트로 표현되고 원가 모듈은 이를 내부거래로 처리한다. 3PL 화주는 같은 구조로 수용된다.
3. **업무 모듈은 엔진의 클라이언트다.** 구매 입고, 판매 출고, 생산 투입(소비)·산출, 반품은 각자의 전표 테이블을 갖고, 재고 변동은 StockCommand로만 요청한다. WORK\_EVENT는 (SOURCE\_DOC\_TYPE, SOURCE\_DOC\_ID, SOURCE\_LINE\_NO)로 되돌아가는 길만 갖는다. 새 모듈을 추가해도 엔진 스키마는 변하지 않는다.
4. **생산은 이벤트 유형으로 충분하다.** 원자재 투입(-Q, 여러 레그)과 제품 산출(+Q)을 한 이벤트로 묶으면 LOT 계보(어느 원자재 LOT이 어느 제품 LOT에 들어갔는가)를 원장에서 바로 추적할 수 있다. 이때는 레그 균형 검사가 상품별이 아니라 BOM 기준이므로 균형 규칙을 이벤트 유형별 Policy로 둔다.
5. **테넌트 전략은 지금 정한다 \[정책미정\].** 통합 스키마(TENANT\_ID 컬럼)이면 모든 UK·FK·파티션 키에 TENANT\_ID가 들어가고, 고객별 스키마/DB이면 모델은 그대로다. Oracle 상용 배포 제품이라면 고객사별 DB(또는 PDB)가 더 흔하다 \[추론\]. 통합 스키마를 고르면 V1 DDL 전체에 TENANT\_ID를 추가해야 하므로 V1 전에 결정해야 한다.
6. **에디션 독립성.** 범용 제품은 고객사 DB가 SE2일 수 있다. 7번 항목대로 파티션 없이도 동작하는 보존·삭제 경로를 두고, 파티션은 "있으면 쓰는 최적화"로 둔다. 이 프로젝트의 Rails/PostgreSQL 학습 경로까지 고려하면 NULL UK(F-08)·DBMS\_LOCK(F-23)·가상 컬럼은 DB별 대응이 필요한 지점이다. PostgreSQL은 대응 기능(advisory lock, generated column, NULLS NOT DISTINCT)을 갖는다 \[추론, 이번에 확인하지 않음\].

### 확장 단계별 영향

| 확장 | 엔진 스키마 변경 | 비고 |
| --- | --- | --- |
| 3PL 화주 | 없음 (OWNER\_ID가 V1에 있을 때) | 화주별 상품 마스터는 PRODUCT에 OWNER\_ID 추가 여부 결정 |
| 구매 입고·판매 출고 | 없음 | 전표 모듈 추가, SOURCE\_DOC\_TYPE 값만 추가 |
| 생산 | 없음 (이벤트 유형·균형 Policy 추가) | LOT 계보 뷰 |
| 원가·회계 | 없음 (아웃박스 구독) | VALUATION\_ENTRY, COST\_LAYER, GL 매핑은 별도 모듈 |
| 법인 간 거래 | 없음 (changeOwner 이벤트) | 내부거래 전표는 ERP 모듈 |
| LPN | **있음** (구획 키에 넣을 경우) | V1 전 결정 (F-04) |
| 통합 멀티테넌트 | **있음** (전체 키) | V1 전 결정 |
| Catch Weight | **있음** (보조 수량 컬럼) | V2, 요구 시에만 |

이 표에서 "있음"인 세 줄이 원문 13장의 주의(재고의 업무 정체성을 바꾸는 정책은 초기에 결정)에 해당한다. 원문 목록(멀티테넌트, 화주/소유권, 기본 단위, 음수재고)에 LPN을 더해야 한다.

## 최종 분류: 유지·수정·제거·추가

"영향 BR"은 요약의 인터뷰별 규칙 범위이며, 개별 규칙 번호는 원문이 없어 특정하지 못했다 \[확인불가\].

### 유지

| 항목 | 이유 |
| --- | --- |
| WORK\_EVENT / STOCK\_LEDGER 분리, PK (EVENT\_ID, LEG\_NO) | 이벤트 단위 원자성과 레그 단위 추적을 동시에 만족 |
| 원장 파티션 설계(원문 9.1): BUSINESS\_DATE 선두 PK + 복합 FK로 날짜 일치 강제 | Local unique 제약을 정확히 반영. 실행으로 확인 |
| 원장 INSERT 전용, 정정은 역분개 | 감사 가능성, 재구성 가능성 |
| STOCK\_BALANCE 1:1 분리, `qty = qty + :delta` 갱신 | lost update 방지, 핫 행 최소화 |
| 예약·할당 비이중차감, 이동 중 재고 규칙, 재실사 비합산, 복수 제한사유 규칙 | 업무적으로 타당 |
| 공식 마감 버전(CLOSE\_PERIOD / CLOSE\_VERSION / CLOSE\_BALANCE) | 최초 확정본 보존과 재마감 이력 |
| DOC\_LINE\_LINK(또는 업무 모듈별 연결 테이블) | 분할·병합 추적 |
| 데이터 모델링 원칙 8개(원문 3장), 검증 테스트 T01\~T16, 벤치마크 목록 | 그대로 유효 |

### 수정

| ID | 심각도 | 기존 | 수정 | 영향 엔터티 / BR | 검증 |
| --- | --- | --- | --- | --- | --- |
| F-01 | P0 | 구획 키에 소유자 없음 | OWNER\_ID 추가 | STOCK\_SLICE, 예약, 마감 / 반입 BR-010\~024 | 소유자 2명 동일 위치 테스트 |
| F-07 | P0 | 개별 FK | 복합 FK로 소속 강제 | SLICE, ALLOCATION, CLOSE\_PERIOD | T1, T2, T5, T12 \[실행\] |
| F-12 | P1 | IDENTITY + SLICE | SLICE 하나 (소유자+위치+상품+LOT+상태) | STOCK\_SLICE / BR-166\~237 | 동시 생성 테스트 \[실행\] |
| F-15 | P1 | Serial = 재고 식별 | SERIAL\_UNIT.CURRENT\_SLICE\_ID | SERIAL\_UNIT / BR-166\~237 | Serial 대사 쿼리 |
| F-18 | P0 | 원장 유효성 = EVENT\_POSTING 상태 | 존재 = 유효, REVERSAL\_OF\_EVENT\_ID UK | WORK\_EVENT, STOCK\_LEDGER / BR-238\~307 | 역분개·재역분개 테스트 \[실행\] |
| F-18-2 | P0 | 계산 기준점 업무키 미정 | STOCK\_MONTH\_BALANCE(가산형) ↔ CLOSE\_BALANCE(불변) | 마감 / BR-308\~371 | 원문 10장 사례 \[실행\] |
| F-19 | P0 | 풀 기반 예약 | STOCK\_AVAIL\_CTRL 제어행 + 잔량 컬럼 + CHECK | RESERVATION, ALLOCATION / BR-025\~056 | 동시 예약 80/70 \[실행\] |
| F-20 | P0 | 보류-예약 겹침 미정 | 보류도 제어행 잠금, 부족 전환·할당 해제 | STOCK\_HOLD, RESERVATION / BR-025\~056, 166\~237 | 리콜 후 가용 -20 재현 \[실행\] |
| F-21 | P0 | 의사코드 수준 | 멱등 해시, 잠금 순서, 재시도 위치 확정 | 엔진 / BR-238\~307 | 멱등·교착 테스트 \[실행\] |
| F-22 | P2 | WORK\_EVENT 물리 설계 없음, 에디션 미고려 | 파티션·global UK 처리, SE2 대안 | WORK\_EVENT, 보존 배치 | 실행계획 Pstart/Pstop |
| F-23 | P0 | 마감 race 미해결 | 센터 게이트(S/X) + CLOSED\_THROUGH\_DATE | WAREHOUSE, 엔진, 배치 / BR-308\~371 | S/X 대기 테스트 \[실행\] |
| F-24 | P1 | 소급 정책 2안 | 3단계(열린기간/직전월 재마감/당월 반영) | WORK\_EVENT.ORIGINAL\_BUSINESS\_DATE / BR-308\~371 | 재마감 v1→v2 \[실행\] |
| F-09 | P1 | DAILY\_STOCK + RUN\_SCOPE UK | 일별 수불요약(흐름) PK(일자, 구획) | 일재고 / BR-238\~307 | 정정 1행 갱신 \[실행\] |
| F-10 | P1 | MAX(VERSION\_NO) | CURRENT\_VERSION\_ID + 복합 FK | CLOSE\_PERIOD | T12 \[실행\] |

### 제거

| 기존 | 대체 | 근거 |
| --- | --- | --- |
| STOCK\_IDENTITY | STOCK\_SLICE 컬럼 | F-12 |
| RECEIPT\_LAYER (구획 키에서) | LOT 정책, 원가층은 ERP COST\_LAYER | F-13 |
| RESTRICTION\_SET | STOCK\_HOLD | F-14 |
| STOCK\_POOL, RESERVE\_COVERAGE | STOCK\_AVAIL\_CTRL + RESERVATION.REQUIRED\_LOT\_ID | F-19 |
| EVENT\_POSTING, V\_POSTED\_MOVEMENT | WORK\_EVENT.POSTED\_AT, (필요시) EVENT\_INBOX | F-11, F-18 |
| DAILY\_STOCK\_FULL / SPARSE / HIST, DAILY\_CARRY, STOCK\_CHECKPOINT | STOCK\_MONTH\_BALANCE, (V1.2) DAILY\_MOVEMENT\_SUM | 8번 항목 |
| InventoryCorrectionJob | 없음 (가산형 구조) | 10번 항목 |
| RESERVATION\_CHANGE / ALLOCATION\_CHANGE (잔량 산출용) | 잔량 컬럼 + 감사 로그 | F-16 |

### 추가

| 추가 | 시점 | 근거 |
| --- | --- | --- |
| OWNER\_ID (구획 키), PRODUCT.BASE\_UOM·QTY\_SCALE, PRODUCT\_UOM | V1 | F-01, F-02 |
| WORK\_EVENT.PAYLOAD\_HASH, REVERSAL\_OF\_EVENT\_ID, ORIGINAL\_BUSINESS\_DATE | V1 | F-18, F-21, F-24 |
| WAREHOUSE.TIME\_ZONE·DAY\_CUTOFF·CLOSED\_THROUGH\_DATE + 수불 게이트 | V1 | F-06, F-23 |
| STOCK\_MONTH\_BALANCE | V1 | F-18-2 |
| STOCK\_AVAIL\_CTRL, STOCK\_HOLD, SERIAL\_UNIT.CURRENT\_SLICE\_ID, SERIAL\_MOVE | V1.1 | F-19, F-14, F-15 |
| TRANSFER\_ORDER / SHIPMENT, TRANSIT 위치 규칙 | V1.1 | F-17 |
| EVENT\_INBOX / OUTBOX | V1.1 | F-17, 10번 항목 |
| DAILY\_MOVEMENT\_SUM | V1.2 (측정 후) | 8번 항목 |
| COST\_LAYER, VALUATION\_ENTRY, LEGAL\_ENTITY | V2 | 11번 항목 |
| HANDLING\_UNIT, TENANT 전략 | 결정은 V1 전 | F-04, 11번 항목 |

## V1 최소 재고 엔진 ERD

**V1은 13개 테이블로 반입·출고·내부이동·상태전환·소유자 변경·역분개·월 기준점·공식 마감을 지원한다.** 예약·할당·보류·Serial은 V1.1이지만, 구획 키와 잔량 컬럼(ALLOCATED\_QTY)은 V1부터 그것을 수용하도록 만들었다. V1.1 테이블 전체를 포함한 19개 테이블 DDL은 Oracle Database 23ai Free에서 오류 없이 생성됐다 \[실행, 19c에서는 미실행\]. 파일은 첨부 `v1_ddl.sql`.

여기서 말하는 V1은 "수량이 절대 틀리지 않는 엔진"이다. 원문 13장 V1 후보(PRODUCT, WAREHOUSE/LOCATION, STOCK\_SLICE, WORK\_EVENT, STOCK\_LEDGER, STOCK\_BALANCE)에 소유자·LOT·월 기준점·공식 마감을 더했다. LOT을 V1에 넣은 이유는 구획 키에 들어가므로 나중에 추가하면 업무키가 바뀌기 때문이다.

&#91;image: V1 최소 재고 엔진 ERD (한글)\]

아래는 같은 ERD의 Mermaid 원본이다.

```mermaid
erDiagram
  PARTY ||--o{ STOCK_SLICE : "소유"
  PARTY ||--o{ LOT : "제조"
  PRODUCT ||--o{ LOT : "보유"
  PRODUCT ||--o{ STOCK_SLICE : "상품"
  WAREHOUSE ||--o{ LOCATION : "포함"
  LOCATION ||--o{ STOCK_SLICE : "위치"
  LOT |o--o{ STOCK_SLICE : "LOT구분"
  STOCK_SLICE ||--|| STOCK_BALANCE : "현재값"
  WORK_EVENT ||--|{ STOCK_LEDGER : "변동"
  WORK_EVENT |o--o| WORK_EVENT : "역분개"
  STOCK_SLICE ||--o{ STOCK_LEDGER : "증감"
  STOCK_SLICE ||--o{ STOCK_MONTH_BALANCE : "월기준점"
  WAREHOUSE ||--o{ CLOSE_PERIOD : "마감"
  CLOSE_PERIOD ||--|{ CLOSE_VERSION : "회차"
  CLOSE_PERIOD |o--o| CLOSE_VERSION : "현재값"
  CLOSE_VERSION ||--o{ CLOSE_BALANCE : "확정스냅샷"
  STOCK_SLICE ||--o{ CLOSE_BALANCE : "마감대상"
  PARTY["거래처·소유자 (PARTY)"] {
    NUMBER PARTY_ID PK "거래처ID"
    VARCHAR2 PARTY_CODE UK "거래처코드"
  }
  PRODUCT["상품 (PRODUCT)"] {
    NUMBER PRODUCT_ID PK "상품ID"
    VARCHAR2 PRODUCT_CODE UK "상품코드"
    VARCHAR2 BASE_UOM "기준단위"
    NUMBER QTY_SCALE "수량소수자리"
    CHAR LOT_CONTROL "LOT관리여부"
    CHAR SERIAL_CONTROL "Serial관리여부"
  }
  WAREHOUSE["센터 (WAREHOUSE)"] {
    NUMBER WAREHOUSE_ID PK "센터ID"
    VARCHAR2 TIME_ZONE "타임존"
    NUMBER DAY_CUTOFF_MINUTES "업무일마감시각(분)"
    DATE CLOSED_THROUGH_DATE "수불마감일"
  }
  LOCATION["보관위치 (LOCATION)"] {
    NUMBER LOCATION_ID PK "위치ID"
    NUMBER WAREHOUSE_ID FK "센터ID"
    VARCHAR2 LOCATION_CODE "위치코드"
    VARCHAR2 LOCATION_TYPE "위치유형"
  }
  LOT["LOT (LOT)"] {
    NUMBER LOT_ID PK "LOTID"
    NUMBER PRODUCT_ID FK "상품ID"
    NUMBER MFR_PARTY_ID FK "제조사ID"
    VARCHAR2 LOT_NO "제조LOT번호"
    DATE EXPIRY_DATE "유통기한"
  }
  STOCK_SLICE["재고구획 (STOCK_SLICE)"] {
    NUMBER SLICE_ID PK "구획ID"
    NUMBER OWNER_ID FK "소유자ID"
    NUMBER WAREHOUSE_ID FK "센터ID"
    NUMBER LOCATION_ID FK "위치ID"
    NUMBER PRODUCT_ID FK "상품ID"
    NUMBER LOT_ID FK "LOTID"
    VARCHAR2 STOCK_STATUS "재고상태"
  }
  STOCK_BALANCE["현재고 (STOCK_BALANCE)"] {
    NUMBER SLICE_ID PK "구획ID"
    NUMBER ONHAND_QTY "보유수량"
    NUMBER ALLOCATED_QTY "할당수량"
    NUMBER REVISION_NO "변경차수"
  }
  WORK_EVENT["재고업무이벤트 (WORK_EVENT)"] {
    NUMBER EVENT_ID PK "이벤트ID"
    VARCHAR2 SOURCE_SYSTEM UK "원천시스템"
    VARCHAR2 SOURCE_KEY UK "원천키"
    RAW PAYLOAD_HASH "내용해시"
    DATE BUSINESS_DATE "업무귀속일"
    DATE ORIGINAL_BUSINESS_DATE "원귀속일"
    NUMBER REVERSAL_OF_EVENT_ID FK "역분개대상이벤트ID"
  }
  STOCK_LEDGER["재고수불원장 (STOCK_LEDGER)"] {
    DATE BUSINESS_DATE PK "업무귀속일"
    NUMBER EVENT_ID PK "이벤트ID"
    NUMBER LEG_NO PK "변동순번"
    NUMBER SLICE_ID FK "구획ID"
    NUMBER SIGNED_QTY "증감수량"
    VARCHAR2 MOVEMENT_TYPE "수불유형"
  }
  STOCK_MONTH_BALANCE["월재고기준점 (STOCK_MONTH_BALANCE)"] {
    DATE PERIOD_MONTH PK "기준월"
    NUMBER SLICE_ID PK "구획ID"
    NUMBER OPENING_QTY "기초수량"
    NUMBER INC_QTY "증가수량"
    NUMBER DEC_QTY "감소수량"
  }
  CLOSE_PERIOD["마감기간 (CLOSE_PERIOD)"] {
    NUMBER PERIOD_ID PK "마감기간ID"
    NUMBER WAREHOUSE_ID FK "센터ID"
    DATE PERIOD_MONTH "기준월"
    VARCHAR2 STATUS "상태"
    NUMBER CURRENT_VERSION_ID FK "현재확정회차ID"
  }
  CLOSE_VERSION["마감회차 (CLOSE_VERSION)"] {
    NUMBER VERSION_ID PK "마감회차ID"
    NUMBER PERIOD_ID FK "마감기간ID"
    NUMBER VERSION_NO "회차번호"
    VARCHAR2 STATUS "상태"
    NUMBER PREV_PERIOD_VERSION_ID FK "전월확정회차ID"
  }
  CLOSE_BALANCE["마감재고 (CLOSE_BALANCE)"] {
    NUMBER VERSION_ID PK "마감회차ID"
    NUMBER SLICE_ID PK "구획ID"
    NUMBER OPENING_QTY "기초수량"
    NUMBER INC_QTY "증가수량"
    NUMBER DEC_QTY "감소수량"
  }
```

### 키와 제약 요약

| 테이블 | Grain | PK | 업무 UK / 소속 제약 |
| --- | --- | --- | --- |
| STOCK\_SLICE | 소유자·위치·상품·LOT·상태가 같은 재고 | SLICE\_ID | UK(OWNER, LOCATION, PRODUCT, LOT, STATUS), FK(LOCATION, WAREHOUSE), FK(LOT, PRODUCT) |
| STOCK\_BALANCE | 구획의 현재 수량 | SLICE\_ID | CHECK ONHAND ≥ 0, 0 ≤ ALLOCATED ≤ ONHAND |
| WORK\_EVENT | 확정된 재고 업무 1건 | EVENT\_ID | UK(SOURCE\_SYSTEM, SOURCE\_KEY), UK(EVENT\_ID, BUSINESS\_DATE), UK(REVERSAL\_OF\_EVENT\_ID) |
| STOCK\_LEDGER | 이벤트의 구획별 증감 | (BUSINESS\_DATE, EVENT\_ID, LEG\_NO) local | FK(EVENT\_ID, BUSINESS\_DATE), CHECK SIGNED\_QTY ≠ 0, 월 INTERVAL 파티션 |
| STOCK\_MONTH\_BALANCE | 월·구획 계산 기준점(가산형) | (PERIOD\_MONTH, SLICE\_ID) | CLOSING = 가상 컬럼 |
| CLOSE\_PERIOD | 센터·월 마감 업무 | PERIOD\_ID | UK(WAREHOUSE, PERIOD\_MONTH), FK(PERIOD\_ID, CURRENT\_VERSION\_ID) |
| CLOSE\_VERSION | 마감 회차 | VERSION\_ID | UK(PERIOD\_ID, VERSION\_NO), UK(PERIOD\_ID, VERSION\_ID) |
| CLOSE\_BALANCE | 회차·구획 확정 수량(불변) | (VERSION\_ID, SLICE\_ID) | CLOSING = 가상 컬럼 |

### V1 범위와 테스트

- **엔진 동사:** receive, issue, move, changeStatus, changeOwner, adjust, reverse.
- **제외(V1.1):** 예약·할당(STOCK\_AVAIL\_CTRL, RESERVATION, ALLOCATION), 보류(STOCK\_HOLD), Serial(SERIAL\_UNIT, SERIAL\_MOVE), 센터 간 이동회차(TRANSFER\_ORDER), 실사, 업무 전표.
- **필수 테스트:** 원문 T01, T02, T04, T05, T06, T08, T09, T11, T12, T13, T14 + 이 검토의 제약 테스트 T1\~T12. 원문 주의대로 V1에서 예약을 지원한다고 공표하려면 T03을 포함해야 한다.

## ERP 확장 ERD

**확장형은 V1 엔진 13개 테이블을 그대로 두고 바깥에 세 겹을 붙인다.** 안쪽은 V1.1 재고 업무(예약·할당·보류·Serial·LPN), 가운데는 업무 전표 모듈(입고·출고·이동·실사·생산)과 구매·판매, 바깥은 원가·회계(원가층·평가·GL)다. 바깥 두 겹은 WORK\_EVENT의 SOURCE\_DOC 참조와 OUTBOX로만 엔진에 닿으므로 엔진 스키마가 바뀌지 않는다. 엔터티는 관계 위주로 그렸고 속성은 생략했다. V1.1 테이블(STOCK\_AVAIL\_CTRL, RESERVATION, ALLOCATION, STOCK\_HOLD, SERIAL\_UNIT, DAILY\_MOVEMENT\_SUM)은 DDL을 실행했고, 전표 모듈과 원가·회계 엔터티는 개념 수준이며 DDL을 만들지 않았다.

&#91;image: ERP 확장 ERD (한글)\]

아래는 같은 ERD의 Mermaid 원본이다.

```mermaid
erDiagram
  LEGAL_ENTITY ||--o{ PARTY : "소속"
  LEGAL_ENTITY ||--o{ WAREHOUSE : "운영"
  PARTY ||--o{ STOCK_SLICE : "소유"
  PRODUCT ||--o{ PRODUCT_UOM : "단위환산"
  PRODUCT ||--o{ LOT : "보유"
  WAREHOUSE ||--o{ LOCATION : "포함"
  LOCATION ||--o{ HANDLING_UNIT : "적재"
  LOCATION ||--o{ STOCK_SLICE : "위치"
  PRODUCT ||--o{ STOCK_SLICE : "상품"
  LOT |o--o{ STOCK_SLICE : "LOT구분"
  HANDLING_UNIT |o--o{ STOCK_SLICE : "LPN적재(결정필요)"
  STOCK_SLICE ||--|| STOCK_BALANCE : "현재값"
  STOCK_SLICE |o--o{ SERIAL_UNIT : "현재위치"
  STOCK_SLICE ||--o{ STOCK_HOLD : "보류"
  LOT ||--o{ STOCK_HOLD : "리콜"
  STOCK_AVAIL_CTRL ||--o{ RESERVATION : "직렬화"
  RESERVATION ||--o{ ALLOCATION : "할당"
  STOCK_SLICE ||--o{ ALLOCATION : "대상구획"
  EVENT_INBOX |o--o| WORK_EVENT : "수락"
  WORK_EVENT ||--|{ STOCK_LEDGER : "변동"
  WORK_EVENT ||--o{ OUTBOX : "발행"
  STOCK_SLICE ||--o{ STOCK_LEDGER : "증감"
  STOCK_LEDGER ||--o{ SERIAL_MOVE : "시리얼변동"
  SERIAL_UNIT ||--o{ SERIAL_MOVE : "이력"
  STOCK_SLICE ||--o{ STOCK_MONTH_BALANCE : "월기준점"
  STOCK_SLICE ||--o{ DAILY_MOVEMENT_SUM : "일별수불"
  CLOSE_PERIOD ||--|{ CLOSE_VERSION : "회차"
  CLOSE_VERSION ||--o{ CLOSE_BALANCE : "확정스냅샷"
  INBOUND_ORDER ||--|{ INBOUND_LINE : "상세"
  OUTBOUND_ORDER ||--|{ OUTBOUND_LINE : "상세"
  TRANSFER_ORDER ||--|{ TRANSFER_LINE : "상세"
  COUNT_TASK ||--|{ COUNT_LINE : "상세"
  PRODUCTION_ORDER ||--|{ PRODUCTION_LINE : "투입·산출"
  INBOUND_LINE ||--o{ WORK_EVENT : "원천전표"
  OUTBOUND_LINE ||--o{ WORK_EVENT : "원천전표"
  OUTBOUND_LINE ||--o| RESERVATION : "수요"
  TRANSFER_LINE ||--o{ WORK_EVENT : "원천전표"
  COUNT_LINE ||--o{ WORK_EVENT : "조정"
  PRODUCTION_LINE ||--o{ WORK_EVENT : "원천전표"
  PURCHASE_ORDER ||--o{ INBOUND_ORDER : "입고예정"
  SALES_ORDER ||--o{ OUTBOUND_ORDER : "출고이행"
  OUTBOX ||--o{ VALUATION_ENTRY : "원가연계"
  STOCK_LEDGER ||--o| VALUATION_ENTRY : "평가대상"
  COST_LAYER ||--o{ VALUATION_ENTRY : "원가소진"
  LEGAL_ENTITY ||--o{ COST_LAYER : "원가관리"
  VALUATION_ENTRY }o--|| GL_ACCOUNT_MAP : "전기"
  LEGAL_ENTITY["법인 (LEGAL_ENTITY)"] {
  }
  PARTY["거래처·소유자 (PARTY)"] {
  }
  WAREHOUSE["센터 (WAREHOUSE)"] {
  }
  STOCK_SLICE["재고구획 (STOCK_SLICE)"] {
  }
  PRODUCT["상품 (PRODUCT)"] {
  }
  PRODUCT_UOM["상품단위환산 (PRODUCT_UOM)"] {
  }
  LOT["LOT (LOT)"] {
  }
  LOCATION["보관위치 (LOCATION)"] {
  }
  HANDLING_UNIT["핸들링유닛(LPN) (HANDLING_UNIT)"] {
  }
  STOCK_BALANCE["현재고 (STOCK_BALANCE)"] {
  }
  SERIAL_UNIT["시리얼 (SERIAL_UNIT)"] {
  }
  STOCK_HOLD["재고보류 (STOCK_HOLD)"] {
  }
  STOCK_AVAIL_CTRL["가용재고제어 (STOCK_AVAIL_CTRL)"] {
  }
  RESERVATION["재고예약 (RESERVATION)"] {
  }
  ALLOCATION["재고할당 (ALLOCATION)"] {
  }
  EVENT_INBOX["이벤트수신함 (EVENT_INBOX)"] {
  }
  WORK_EVENT["재고업무이벤트 (WORK_EVENT)"] {
  }
  STOCK_LEDGER["재고수불원장 (STOCK_LEDGER)"] {
  }
  OUTBOX["이벤트발행함 (OUTBOX)"] {
  }
  SERIAL_MOVE["시리얼이동이력 (SERIAL_MOVE)"] {
  }
  STOCK_MONTH_BALANCE["월재고기준점 (STOCK_MONTH_BALANCE)"] {
  }
  DAILY_MOVEMENT_SUM["일별수불요약 (DAILY_MOVEMENT_SUM)"] {
  }
  CLOSE_PERIOD["마감기간 (CLOSE_PERIOD)"] {
  }
  CLOSE_VERSION["마감회차 (CLOSE_VERSION)"] {
  }
  CLOSE_BALANCE["마감재고 (CLOSE_BALANCE)"] {
  }
  INBOUND_ORDER["입고지시 (INBOUND_ORDER)"] {
  }
  INBOUND_LINE["입고지시상세 (INBOUND_LINE)"] {
  }
  OUTBOUND_ORDER["출고지시 (OUTBOUND_ORDER)"] {
  }
  OUTBOUND_LINE["출고지시상세 (OUTBOUND_LINE)"] {
  }
  TRANSFER_ORDER["이동지시 (TRANSFER_ORDER)"] {
  }
  TRANSFER_LINE["이동지시상세 (TRANSFER_LINE)"] {
  }
  COUNT_TASK["실사작업 (COUNT_TASK)"] {
  }
  COUNT_LINE["실사상세 (COUNT_LINE)"] {
  }
  PRODUCTION_ORDER["생산지시 (PRODUCTION_ORDER)"] {
  }
  PRODUCTION_LINE["생산투입·산출 (PRODUCTION_LINE)"] {
  }
  PURCHASE_ORDER["구매주문 (PURCHASE_ORDER)"] {
  }
  SALES_ORDER["판매주문 (SALES_ORDER)"] {
  }
  VALUATION_ENTRY["재고평가분개 (VALUATION_ENTRY)"] {
  }
  COST_LAYER["원가층 (COST_LAYER)"] {
  }
  GL_ACCOUNT_MAP["회계계정매핑 (GL_ACCOUNT_MAP)"] {
  }
```

### 겹별 책임

| 겹 | 엔터티 | 엔진과의 접점 | 시점 |
| --- | --- | --- | --- |
| 엔진(V1) | PRODUCT, PARTY, WAREHOUSE, LOCATION, LOT, STOCK\_SLICE, STOCK\_BALANCE, WORK\_EVENT, STOCK\_LEDGER, STOCK\_MONTH\_BALANCE, CLOSE\_\* | - | V1 |
| 재고 업무 | STOCK\_AVAIL\_CTRL, RESERVATION, ALLOCATION, STOCK\_HOLD, SERIAL\_UNIT, SERIAL\_MOVE, HANDLING\_UNIT, EVENT\_INBOX, OUTBOX, DAILY\_MOVEMENT\_SUM | 엔진 트랜잭션 안에서 함께 갱신 | V1.1\~V1.2 |
| 업무 전표 | INBOUND/OUTBOUND/TRANSFER/COUNT/PRODUCTION 헤더·라인, PURCHASE\_ORDER, SALES\_ORDER | StockCommand 호출, WORK\_EVENT.SOURCE\_DOC\_\* 역참조 | V1.1\~V2 |
| 원가·회계 | LEGAL\_ENTITY, COST\_LAYER, VALUATION\_ENTRY, GL\_ACCOUNT\_MAP | OUTBOX 구독, VALUATION\_ENTRY → (EVENT\_ID, LEG\_NO) | V2 |

LEGAL\_ENTITY는 V2 엔터티지만 PARTY(소유자)에 FK 하나로 붙으므로 V1의 OWNER\_ID만 있으면 나중에 추가해도 재고 키는 바뀌지 않는다. HANDLING\_UNIT은 구획 키 포함 여부를 V1 전에 정해야 하는 유일한 예외다(F-04).

## 미확정 업무규칙, 미측정 성능, 검증 계획

이 절의 항목은 이 검토에서 **확정하지 않은 것**이다. 설계안은 기본값을 제안했지만, 아래 질문의 답에 따라 바뀔 수 있다.

### V1 착수 전에 답해야 할 업무 질문 (우선순위 순)

| # | 질문 | 영향 | 제안한 기본값 |
| --- | --- | --- | --- |
| 1 | 위탁·화주·검수 불합격품 등 자사 소유가 아닌 재고가 센터에 있는가? | 구획 키 | 있다고 보고 OWNER\_ID 포함 |
| 2 | 팔레트·박스(LPN) 단위로 재고를 관리·이동하는가? | 구획 키 | V1 미포함, 결정만 먼저 |
| 3 | 테넌트 배포 방식(통합 스키마 vs 고객별 DB) | 모든 키 | 고객별 DB |
| 4 | 음수재고 허용 여부와 범위 | CHECK 제약 | 불허 |
| 5 | 재마감 허용 기한과 그 이후 소급의 회계 처리 | F-24 | 직전월만 재마감, 이전은 당월 반영 |
| 6 | 보류가 기존 예약을 침범할 때 우선순위(후순위 해제 vs 부족 전환) | F-20 | 부족 전환 + 할당 해제 |
| 7 | 업무일 마감시각과 센터별 타임존 | F-06 | 센터별 설정 |
| 8 | 반입 전표 단위 출처 추적이 법적으로 필요한 상품군 | F-13 | LOT 단위로 충분 |
| 9 | 제한재고의 일자별 공식 수불부가 필요한가 | F-14 | HOLD 이력으로 대체 |
| 10 | 이동 중 재고의 귀속 센터(출발 vs 도착) | F-17 | 출발 센터 TRANSIT |
| 11 | 멱등 창(재전송을 며칠까지 중복으로 거르는가) | F-22 | 보존기간 전체(global UK) |
| 12 | 매일의 전체 재고 기록이 법적으로 요구되는가 | 8번 항목 | 요구 없음으로 가정 |

### BR 원문으로 확인해야 할 것 \[확인불가\]

- BR-010\~024: 분할확정의 멱등 키를 무엇으로 두는가(확정 행 + 차수), 초과 반입 승인의 데이터 모델.
- BR-025\~056: 예약 우선순위·기한, 부분 예약 대기의 재배분 규칙.
- BR-057\~105: 이동 회차와 미도착 조사 절차, LPN 언급 여부.
- BR-106\~165: 실사 중 동결 여부, 조정 승인 권한.
- BR-166\~237: LOT 번호 재사용 범위, Serial 번호 유일 범위(상품 단위로 가정함).
- BR-238\~307, 308\~371: 요약과 검토 결과가 충돌하는 규칙이 있는지.
- 요약에 없는 약 20개 엔터티: 이번 분류에서 빠졌다.

### 실측하지 않은 성능 판단 \[미측정\]

| 판단 | 측정 방법 |
| --- | --- |
| 방식 C의 센터 전체 특정일 조회(원장 최대 3,000만 행)가 V1 규모에서 허용되는가 | 실제 분포 데이터로 수행 시간·읽은 블록 측정, D와 비교 |
| STOCK\_AVAIL\_CTRL 핫 SKU 처리량(초당 수백 건 추정) | 단일 상품 대상 동시 예약 부하 테스트, 대기 p95/p99 |
| 반영당 DBMS\_LOCK 호출 비용 | 게이트 있음/없음 처리량 비교 |
| 레그당 REDO와 일 REDO 총량 | V$MYSTAT 'redo size' 전후 비교 |
| STOCK\_BALANCE 500만 행의 캐시 상주성 | 세그먼트 크기와 버퍼 캐시 히트율 |
| 구획 단순화로 월마감·구획 행 수가 얼마나 줄어드는가 | 원문 모델과 단순 모델로 같은 시나리오 적재 후 행 수 비교 |
| 핫 구획의 원장 분포(평균 월 6행 가정의 치우침) | 파일럿 데이터의 구획별 레그 수 분포 |

### 이번 검토에서 실행한 것과 하지 않은 것

- **실행 환경:** Oracle Database 23ai Free(`gvenzl/oracle-free:23-slim` 컨테이너). 운영 대상인 19c가 아니다. 사용한 기능은 19c에도 있는 것으로 제한했지만 19c에서 다시 돌려 확인해야 한다. 데이터는 수십 행 규모로, 정확성·동시성만 확인했고 성능은 전혀 측정하지 않았다.
- **실행한 것:** V1+V1.1 DDL 19개 테이블, 제약 테스트 12건(T1\~T12), 신규 구획 동시 MERGE, 멱등(DUPLICATE/CONFLICT), 음수 거부, 역분개·재역분개, 원장↔현재고 대사, 레그 균형 검사, 동시 예약 80/70, 가용 뷰(150/80/60 → 70), 리콜 보류 후 가용 -20, 교착 재현, DBMS\_LOCK S/X 게이트, ALLOCATE\_UNIQUE 커밋 부작용, 월 기준점 소급 가산, 재마감 v1→v2, 방식 D 적재·조회·정정, 원문 9.1 DDL과 9.5 이월 쿼리.
- **실행하지 않은 것:** Java 코드(컴파일 안 함), Mermaid 외 ERD 도구 검증, 원문 9.4·9.6 SQL(구조상 문제는 없어 보이나 STG\_DAILY\_OPEN 등 미제공 테이블이 있음), 대용량 벤치마크 전부.
- **첨부 파일:** 검증에 쓴 SQL 스크립트와 ERD 원본(.mmd)을 프로젝트 파일 `prj001-review/`에 둔다. `v1_ddl.sql`을 실행한 뒤 `t_constraints.sql`, `t_daily.sql`, `t_reserve.sql` 등을 순서대로 돌리면 같은 결과를 재현할 수 있다.

### 참고한 Oracle 문서

- [SQL Language Reference, constraint](https://docs.oracle.com/en/database/oracle/oracle-database/19/sqlrf/constraint.html): 부분 NULL 복합 UNIQUE, 복합 FK의 NULL 규칙.
- [Index Partitioning](https://docs.oracle.com/en/database/oracle/oracle-database/19/vldbg/index-partitioning.html): local unique 인덱스의 파티션 키 요건, global 인덱스와 파티션 유지보수.
- [Data Concurrency and Consistency](https://docs.oracle.com/en/database/oracle/oracle-database/19/cncpt/data-concurrency-and-consistency.html): 문장 단위 읽기 일관성, 쓰기 충돌 대기, 교착 시 문장 롤백.
- [Licensing Information](https://docs.oracle.com/en/database/oracle/oracle-database/19/dblic/Licensing-Information.html): Partitioning·Advanced Compression은 EE 추가 옵션, SE2 미제공, Basic Table Compression은 EE 포함.
- DBMS\_LOCK의 모드·반환값과 ALLOCATE\_UNIQUE의 커밋은 이번에 문서를 열어 확인하지 않았고 실행으로만 확인했다. PL/SQL Packages and Types Reference의 DBMS\_LOCK 장을 함께 보길 권한다.
