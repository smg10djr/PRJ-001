# PRJ-001 ABC 물류센터 재고관리 시스템 — 독립 설계 검토 요청서

작성 기준: 2026-12-13 | 검토용 통합 요약 v0.1 | 한국어

## 0. 검토 목적과 문서의 범위

나는 물류관리 솔루션을 직접 개발하고 이후 ERP로 확장하려는 Java/Spring/Oracle 기반 개발자·설계자다. 기존 프로젝트 경험을 바탕으로 데이터 모델링을 다시 공부하고 있으며, 가상의 ABC 물류센터를 대상으로 업무 인터뷰부터 논리 ERD, 물리 설계, 공통 재고 엔진까지 학습했다.

이 문서는 지금까지 ChatGPT와 진행한 설계를 제3의 데이터 아키텍트가 독립적으로 검토하도록 재구성한 것이다. 이전 결론을 그대로 인정할 필요는 없다. 업무 오류, 정규화 문제, 불필요한 복잡성, 동시성 결함, 대량 처리의 실현 가능성, 빠진 요구사항을 적극적으로 지적해 달라.

**문서 상태 구분**
- [기존] 이전 업무 인터뷰 및 통합 논리 ERD v0.1의 핵심 방향. 운영 검증 완료를 뜻하지 않는다.
- [제안] 이후 강의에서 검토한 물리 모델 v0.2 후보 및 확장 대안. 아직 기존 ERD에 정식 반영하지 않았다.
- [검토] 모순, 미확정 정책, 오류 가능성 또는 독립 검토가 필요한 사항.
- 업무 규칙 BR-001~371의 개별 원문 및 약 60개 엔터티 전체 원본 ERD는 이 문서 작성 시 모두 확인하지 못했다. 아래 내용은 확인 가능한 핵심 요약 및 재구성한 ERD이며, 전체 규칙/DDL의 완전성 검증은 원본 자료가 추가로 필요하다. 실제 Oracle 실행 및 성능 검증은 수행하지 않았다.
- 실제 고객사 테이블과 데이터는 포함하지 않았다. 모든 샘플은 가상 데이터이다.

## 1. 프로젝트 규모와 목표

| 항목 | 원래 학습 프로젝트 | 대용량 검증 시나리오 |
|---|---|---|
| 센터 | 서울 WH001, 인천 WH002, 대전 WH003 | 별도 과제에서 27센터까지 확장 |
| 상품 | 10만 종 | 동일 또는 증가 |
| 보관장소 | 약 3,000개 | 실제 분포는 미정 |
| 공급업체 | 약 500개 | 미정 |
| 일 수불 | 약 20만 건 | 원장 100만 행/일, 피크 150만 행 후보 |
| 현재고 | 초기 프로젝트 규모 미확정 | 500만 재고구획 상태 행 가정 |
| 보존기간 | 5년 | 5년 |
| 일반 조회 | 센터/상품/위치/기간 | 한 달 조회, 페이지 10/30/50/100건 |
| 대사 | 외부 시스템 비교 확장 | 별도 과제에서 20만 대상/일 |
| 개발 | Oracle 19c, Java, Spring Batch XML, MyBatis | 동일; Rails 8은 별도 구현 학습 |

대용량 과제의 수치는 원래 3센터 업무 인터뷰를 대체하는 확정 운영 요구사항이 아니다. 원장 100만 행과 업무 이벤트 100만 건도 다르다. 이동·상태 전환 등 하나의 이벤트에서 복수 원장 행이 발생한다.

궁극적 목표: 입고·출고·이동·예약·실사·조정·LOT 추적·일재고·월마감·외부 재고대사를 지원하는 공통 수량 재고 엔진을 만들고 ERP의 구매·판매·생산·회계와 연계한다.

## 2. 업무 인터뷰 요약

### 2.1 인터뷰별 학습 및 업무 규칙 범위

| 인터뷰 | 규칙 범위 | 주제 |
|---|---|---|
| 001 | BR-001~009 | 전표, 전산재고, 실물재고의 정합성 |
| 002 | BR-010~024 | 반입 예정·검수·확정·분할·정정 |
| 003 | BR-025~056 | 반출 요청·예약·할당·분할·취소 |
| 004 | BR-057~105 | 장소/센터 이동, 이동 중 재고, 분실, 파손 |
| 005 | BR-106~165 | 실사·재실사·불일치·조정 승인/취소 |
| 006 | BR-166~237 | LOT·Serial·기한·FIFO/FEFO·리콜 |
| 007 | BR-238~307 | 원장·현재고·일재고·중복 방지·과거 조회 |
| 008 | BR-308~371 | 일/월마감·잠정/확정·재마감·소급 정정 |

### 2.2 반입

- 예정 등록은 보유재고를 증가시키지 않는다. 도착/검수/반입확정을 구분한다.
- 100개 예정에 60, 30, 10개 분할확정 가능. 초과 반입은 별도 승인. 잔량 취소 후 최초 예정량과 이력 보존.
- 공급업체 물품의 검수 불합격은 확정된 자기 보유재고에 포함하지 않는다는 학습 가정. 계약상 소유권 이전 시점은 별도 검토.
- 반입확정 후 입고 대기 장소에 있는 수량은 현재고에 포함. 적치 시 장소 이동만 발생.
- 이미 확정된 반입 오류는 승인된 정정/역수불로 보존한다.

### 2.3 반출·예약·할당

- 반출 요청만으로 보유 또는 가용재고는 감소하지 않는다.
- 예약은 가용재고를 감소시키되 보유재고는 변경하지 않는다. 부분 예약 가능, 부족 수량은 대기.
- 할당은 예약한 수량 중 실제 출고할 위치/LOT/구획 지정. 예약과 할당을 이중 차감하면 안 된다.
- 피킹은 출고 작업장으로 내부 이동; 센터 총 보유수량 불변. 출고 확정 시 보유수량과 사용된 예약/할당잔량을 함께 감소.
- 확정 전 취소는 미사용 예약 해제. 피킹 완료 후 취소 상품은 재적치까지 신규 가용재고에서 제외.
- 이미 실제 반출된 상품은 반품 입고, 잘못된 확정은 승인된 정정으로 처리한다.
- 동시 예약 시 총 예약량이 출고가능재고를 초과하지 않아야 한다.

### 2.4 재고이동

- 동일 회사 내 장소/센터 이동은 정상 처리에서 회사 전체 보유수량 불변.
- 센터 간 출발확정: 출발지 -Q, 이동 중 +Q. 도착 인수확정: 이동 중 -Q, 도착지 +Q.
- 이동 중 재고는 회사 보유에 포함되나 양쪽 센터의 판매 가용재고에는 포함되지 않는다.
- 출발과 인수 모두 분할 가능. 운송 중과 도착 후 인수대기 구분 필요.
- 100개 출발, 95개 정상 인수, 3개 파손 인수, 2개 미도착: 정상/불량 각각 인수하고 미도착 2개는 조사 대상 이동 중 재고로 유지. 승인된 분실조정이 실제 반영되면 총재고 -2.
- 출발 전 취소와 출발 후 실제 회송을 구분한다. 도착 완료 후 역방향 이동은 새 업무이다.
- 월말 이동 중 재고는 별도 범위로 마감하고 다음 달 이월한다.

### 2.5 실사와 조정

- 정기/수시/순환실사를 구분한다. 실사 기준일시와 대상 범위를 고정한다.
- 실사 중 입출고를 차단하거나 통제된 방식으로 계수 시점과 기준시점의 수불 차이를 보정한다. 동일 기준시점·대상 단위에서 실물과 전산을 비교한다.
- 재실사 결과는 기존 결과와 단순 합산하지 않는다. 유효 확정 결과를 선택하고 관측 이력을 보존한다.
- 동일 부족 5개를 세 번 발견했다고 조정수량이 15개인 것은 아니다. 동일 사건인지 원인 조사 필요.
- 전표 미반영 같은 전산 오류와 실제 분실·파손을 구분한다. 전자는 업무 복구/정정, 후자는 승인된 조정수불.
- 조정 신청/승인/실제 재고반영을 구분한다. 조정 시점 현재고에 실사수량을 덮어쓰지 않고 검증된 차이를 반영한다.
- 이미 반영된 조정의 취소는 반대 효과를 기록하고 승인 이력을 보존하는 방향이다.

### 2.6 LOT, Serial, 기한

- 상품 종류와 제조 집단(LOT) 및 개별 실물(Serial)을 구분한다. 상품별 수량/LOT/Serial 관리 유형 지원.
- LOT의 업무 유일성은 제조업체+상품+제조LOT번호로 가정. 공장/일자별 번호 재사용은 미확정.
- 제조일, 유통기한, 리콜, 출고 제한, LOT별 이동 및 실사 추적.
- FIFO(선입선출)와 FEFO(기한 임박 우선)를 구분. 물리 출고 할당 정책과 회계 원가평가 정책은 별개.
- 기한 경과나 리콜은 일반적으로 가용성 제한이며 즉시 보유재고 감소를 의미하지 않는다. 폐기/분실 등 승인된 수불에서 수량 감소.
- 복수 제한사유가 적용된 상품은 한 사유만 해제해도 다른 제한이 남아 있으면 출고 불가.

### 2.7 원장·현재고·일재고·마감

- 원장은 발생 사실, 현재고는 결과 상태, 일재고는 기간별 계산 결과, 월마감은 공식 승인 결과.
- 초기 재고도 원장에 포함하거나 검증된 기준점과 이후 원장으로 복원한다.
- 실제 발생일시, 공식 귀속일, 전산 반영시점, 집계 정보기준시점, 승인시점을 구분한다.
- 동일 확정 이벤트의 재전송과 새로운 분할업무를 구분한다. 원장과 현재고는 원자적으로 반영한다.
- 무수불일과 0 재고, 미집계/관리대상 아님을 구분한다.
- 잠정마감과 확정마감을 구분하고 최초 확정본과 재마감 이력을 보존한다.
- 전월 기말과 당월 기초 연결, 센터별 부분마감, 이동 중 재고 포함, 회사 전체 확정의 의존관계를 관리한다.
- 확정마감 후 오류는 당월 반영 또는 승인된 소급 정정/재마감이라는 정책 대안을 둔다. 구체적인 적용 범위·회계 정책은 별도 확정 필요.
- 수량 마감과 원가/재고금액 평가는 별개 업무. 원가 방식은 아직 본 설계 범위 밖.

## 3. 데이터 모델링 원칙

1. 엔터티 한 행의 업무적 관리 단위(Grain)를 먼저 정의한다.
2. 업무 유일성과 최소성을 통해 후보키를 발견한다. 대리키는 업무 중복 방지를 대신하지 않는다.
3. 상품, LOT, 전표, 재고구획 등 참조가 많은 대상에는 대리키 + 업무 UNIQUE를 우선 검토한다.
4. 원장, 마감상세, 기간 집계에는 업무 복합키도 적극 검토한다.
5. FK는 존재를, 복합 FK는 소속의 일치를, CHECK는 행 내부 제약을 보장한다. 집계 수량 및 상태·동시성 규칙은 별도 서비스와 잠금으로 처리한다.
6. 식별/비식별 관계와 필수/선택 관계는 별개다. 1:N 관계를 동시에 조인할 때 fan-out에 의한 수량 중복을 방지한다.
7. 정규화는 함수적 종속성으로 판단한다. 조회 목적 파생 데이터의 저장은 별도의 일관성 관리 문제이다.
8. 업무의 원천 사실은 보존하며 정정·취소 시 새로운 근거와 반대/추가 효과를 기록한다.

## 4. 기존 논리 ERD v0.1 핵심 엔터티 사전

아래는 전체 엔터티 목록이 아니라 주요 엔터티와 관계를 복원한 것이다. PK/FK 명칭은 설명용 통일 표기이며 실제 최종 DDL이 아니다.

| 영역 | 엔터티 | PK 및 업무키/역할 |
|---|---|---|
| 기준 | PRODUCT | PRODUCT_ID; UK PRODUCT_CODE(회사 범위 가정) |
| 기준 | PARTY | PARTY_ID; 공급·고객·제조 역할 범위 검토 |
| 기준 | WAREHOUSE | WAREHOUSE_ID; 센터코드 UK 후보 |
| 기준 | WAREHOUSE_PRODUCT | 센터ID+상품ID+적용시작일(기간 중첩 검증) |
| 기준 | STOCK_POSITION | POSITION_ID; 센터·상위위치 FK; 센터 내 위치코드 UK 후보 |
| 추적 | LOT | LOT_ID; UK 제조업체+상품+제조LOT번호 |
| 추적 | SERIAL_UNIT | SERIAL_ID; 상품/선택 LOT FK; Serial 번호 범위 TBD |
| 재고 | STOCK_IDENTITY | IDENTITY_ID; 일반 상품/LOT/Serial별 업무 유일성 |
| 재고 | RECEIPT_LAYER | 반입출처층ID; 원천 반입확정의 추적 |
| 재고 | RESTRICTION_SET | 제한집합ID; 동일 제한집합의 정규화/중복 방지 필요 |
| 재고 | STOCK_SLICE | SLICE_ID; 식별+위치+반입층+품질+제한집합 UK |
| 재고 | STOCK_POOL | 재고풀ID; 예약 가능 공급 범위, 구체적 UK TBD |
| 전표 | DOC | DOC_ID; 채번 범위+전표번호 UK |
| 전표 | DOC_LINE | LINE_ID; UK DOC_ID+LINE_NO; 상품 FK |
| 전표 | DOC_LINE_LINK | LINK_ID; 선행/후속 상세 FK, 연결유형·연결수량 |
| 예약 | RESERVATION | RESERVATION_ID; 요청 상세 FK |
| 예약 | RESERVE_COVERAGE | COVERAGE_ID; 예약 FK, 재고풀 FK |
| 예약 | ALLOCATION | ALLOCATION_ID; 확보 FK, 재고구획 FK |
| 예약 | RESERVATION_CHANGE / ALLOCATION_CHANGE | 변경 이력, 정확한 키 및 잔량 산식 검토 |
| 원장 | WORK_EVENT | EVENT_ID; EVENT_KEY UK, 원천 상세/업무 참조 |
| 원장 | EVENT_POSTING | EVENT_ID(PK/FK); 상태·반영일시 |
| 원장 | STOCK_LEDGER | EVENT_ID+LEG_NO(PK); SLICE_ID FK, SIGNED_QTY, MOVEMENT_TYPE |
| 상태 | STOCK_BALANCE | SLICE_ID(PK/FK); ONHAND_QTY, LAST_POSTED_AT, REVISION_NO |
| 실사 | COUNT_SESSION / COUNT_TARGET | 실사업무와 대상 |
| 실사 | COUNT_OBSERVATION / COUNT_RESULT | 계수 관측과 확정 결과 |
| 실사 | DISCREPANCY | 불일치 사건ID; 실제 미해결 사건 관리 |
| 실사 | ISSUE_OBSERVATION | 사건ID 및 결과ID FK; 동일 사건-관측 중복 방지 |
| 실사 | ISSUE_ACTION / ADJ_DECISION | 조사/조치 및 승인 결정 |
| 집계 | PROCESS_RUN / PROCESS_SCOPE | 실행 및 센터·기간별 실행 범위 |
| 집계 | DAILY_STOCK | DAILY_ID; UK SLICE_ID+BUSINESS_DATE+RUN_SCOPE_ID |
| 마감 | CLOSE_PERIOD | PERIOD_ID; 범위+기간유형+기준기간 UK |
| 마감 | CLOSE_VERSION | VERSION_ID; UK PERIOD_ID+VERSION_NO |
| 마감 | CLOSE_BALANCE | VERSION_ID+SLICE_ID(PK/FK) |
| 마감 | CLOSE_ACTION | 신청·승인·취소 등 이력 |
| 마감 | CLOSE_DEPENDENCY | 종속버전+기준버전+관계유형(PK) |

### 4.1 재고 식별과 재고구획의 관계

```mermaid
erDiagram
    PRODUCT ||..o{ LOT : batch
    PRODUCT ||..o{ SERIAL_UNIT : serial
    LOT o|..o{ SERIAL_UNIT : batch
    PRODUCT ||..o{ STOCK_IDENTITY : identity
    LOT o|..o{ STOCK_IDENTITY : batch
    SERIAL_UNIT o|..o{ STOCK_IDENTITY : serial
    WAREHOUSE o|..o{ STOCK_POSITION : position
    STOCK_POSITION o|..o{ STOCK_POSITION : hierarchy
    STOCK_IDENTITY ||..o{ STOCK_SLICE : identity
    STOCK_POSITION ||..o{ STOCK_SLICE : position
    RECEIPT_LAYER o|..o{ STOCK_SLICE : origin
    RESTRICTION_SET ||..o{ STOCK_SLICE : restriction
    STOCK_POOL o|..o{ STOCK_SLICE : groups
    STOCK_SLICE ||--o| STOCK_BALANCE : balance
```

센터가 없는 운송 중 위치를 표현할 수 있다는 전제의 개념 그림이다. 실제 소속·유형 제약은 별도 정의가 필요하다.

재고의 다섯 가지 개념: Identity(무엇인가), Position(어디인가), Origin(어디에서 발생했는가), Restriction(어떻게 사용할 수 있는가), Quantity(얼마나 있는가). 품질상태는 구획의 별도 식별조건이다.

### 4.2 전표, 예약, 원장의 관계

```mermaid
erDiagram
    DOC ||..o{ DOC_LINE : contains
    PRODUCT ||..o{ DOC_LINE : product
    DOC_LINE ||..o{ DOC_LINE_LINK : predecessor
    DOC_LINE ||..o{ DOC_LINE_LINK : successor
    DOC_LINE ||..o{ WORK_EVENT : source
    DOC_LINE ||..o{ RESERVATION : requests
    RESERVATION ||..o{ RESERVE_COVERAGE : coverage
    STOCK_POOL ||..o{ RESERVE_COVERAGE : supplies
    RESERVE_COVERAGE ||..o{ ALLOCATION : assigns
    STOCK_SLICE ||..o{ ALLOCATION : target
    WORK_EVENT ||--o{ STOCK_LEDGER : effects
    WORK_EVENT ||--o| EVENT_POSTING : posting
    STOCK_SLICE ||..o{ STOCK_LEDGER : changes
```

DOC_LINE_LINK는 분할뿐 아니라 여러 예정행을 한 확정행에 연결하는 대안에도 대응한다. 후자의 허용 여부는 미확정이다. WORK_EVENT의 원천 참조가 모든 유형에서 전표 상세 필수인지도 검토해야 한다(초기재고·자동 작업 등).

### 4.3 실사와 마감 관계

```mermaid
erDiagram
    COUNT_SESSION ||..o{ COUNT_TARGET : targets
    COUNT_TARGET ||..o{ COUNT_OBSERVATION : observations
    COUNT_TARGET ||..o{ COUNT_RESULT : results
    COUNT_RESULT ||..o{ ISSUE_OBSERVATION : evidence
    DISCREPANCY ||..o{ ISSUE_OBSERVATION : issue
    DISCREPANCY ||..o{ ISSUE_ACTION : resolution
    DOC_LINE ||..o{ ADJ_DECISION : approval
    DOC_LINE o|..o{ ISSUE_ACTION : adjustment
    ADJ_DECISION o|..o{ WORK_EVENT : execution
    STOCK_SLICE ||..o{ DAILY_STOCK : daily
    PROCESS_RUN ||..o{ PROCESS_SCOPE : scope
    PROCESS_SCOPE ||..o{ DAILY_STOCK : result
    CLOSE_PERIOD ||..o{ CLOSE_VERSION : version
    CLOSE_PERIOD ||..o{ CLOSE_ACTION : action
    CLOSE_VERSION ||--o{ CLOSE_BALANCE : detail
    STOCK_SLICE ||--o{ CLOSE_BALANCE : target
    CLOSE_VERSION ||..o{ CLOSE_DEPENDENCY : dependent
    CLOSE_VERSION ||..o{ CLOSE_DEPENDENCY : prerequisite
```

## 5. 핵심 재고 테이블 및 정규화 근거

| 엔터티 | Grain | 주요 컬럼 | 변경 정책 |
|---|---|---|---|
| STOCK_SLICE | 같은 재고 관리조건의 구획 | SLICE_ID, IDENTITY_ID, POSITION_ID, RECEIPT_LAYER_ID, QUALITY_STATUS, RESTRICTION_SET_ID | 사용된 식별조건 불변 원칙 |
| WORK_EVENT | 하나의 확정 업무 | EVENT_ID, EVENT_KEY, LINE_ID, EVENT_TYPE, OCCURRED_AT, POSTING_BUSINESS_DATE | 업무 사실 보존, 정정은 별도 이벤트 |
| EVENT_POSTING | 이벤트의 재고 반영상태 | EVENT_ID, STATUS, POSTED_AT | 정상 반영 후 이력의 의미 보존 |
| STOCK_LEDGER | 이벤트의 개별 재고 증감 | EVENT_ID, LEG_NO, SLICE_ID, SIGNED_QTY, MOVEMENT_TYPE | INSERT 중심, 원기록 보존 |
| STOCK_BALANCE | 구획의 현재 수량 | SLICE_ID, ONHAND_QTY, LAST_POSTED_AT, REVISION_NO | 원장 반영과 함께 갱신 |
| DAILY_STOCK | 구획·일자·집계실행 범위 | DAILY_ID, SLICE_ID, BUSINESS_DATE, RUN_SCOPE_ID, OPENING_QTY, INCREASE_QTY, DECREASE_QTY, CLOSING_QTY, KNOWLEDGE_CUTOFF, STATUS | 결과 버전 보존 |
| CLOSE_PERIOD | 마감 범위·기간 | PERIOD_ID, SCOPE_TYPE, WAREHOUSE_ID, PERIOD_TYPE, START_DATE, END_DATE, STATUS | 마감 업무 상태 관리 |
| CLOSE_VERSION | 특정 마감기간의 확정 회차 | VERSION_ID, PERIOD_ID, VERSION_NO, KNOWLEDGE_CUTOFF, APPROVED_AT, STATUS | 회차 신규 생성 및 이전 본 보존 |
| CLOSE_BALANCE | 마감버전·구획 | VERSION_ID, SLICE_ID, OPENING_QTY, INCREASE_QTY, DECREASE_QTY, CLOSING_QTY | 승인 확정 수량은 덮어쓰지 않음 |

함수적 종속성:

- EVENT_ID → 업무유형, 발생일시, 업무귀속일자.
- (EVENT_ID, LEG_NO) → SLICE_ID, SIGNED_QTY, 개별 이동유형.
- SLICE_ID → 재고식별조건, 구획의 현재 수량(현재고 릴레이션에서).
- (SLICE_ID, BUSINESS_DATE, RUN_SCOPE_ID) → 일재고 수량.
- VERSION_ID → 기간ID, 회차, 승인일시.
- (VERSION_ID, SLICE_ID) → 마감 상세 수량.

발생일시를 원장 모든 행에 저장하면 이벤트ID에만 종속되는 중복이다. 업무일자는 파티션/성능 목적의 물리 반정규화로 검토한다. 정보기준시점이 RUN_SCOPE_ID에 의해 결정되면 PROCESS_SCOPE에 소속시키는 편이 타당하다. CLOSING_QTY는 기초+증가-감소로 계산할 수 있는 파생 속성이며 저장 시 CHECK 또는 가상 컬럼을 검토한다. 현재고·일재고를 원장 외부에 유지하는 것이 자동으로 개별 테이블의 3NF 위반을 뜻하지는 않는다.

## 6. 재고구획과 원장 샘플

상품 P005, LOT L001, 반입층 R001을 가정한다. 정상 100, 불량 10, 이동 중 0부터 시작한다.

| SLICE_ID | 위치 | 품질 | 반입층 | 구분 |
|---:|---|---|---|---|
| 90001 | 인천 A01 | NORMAL | R001 | 정상 |
| 90002 | 인천 A01 | DEFECT | R001 | 불량 |
| 90003 | 운송 중 TR01 | NORMAL | R001 | 이동 중 |
| 90004 | 서울 B01 | NORMAL | R001 | 도착지 |

| 이벤트 | LEG | 구획 | 증감 | 설명 |
|---:|---:|---:|---:|---|
| 7001 | 1 | 90001 | +100 | 초기/반입 정상 |
| 7002 | 1 | 90002 | +10 | 초기 확정 불량 |
| 7003 | 1 | 90001 | -20 | 불량 전환 |
| 7003 | 2 | 90002 | +20 | 불량 전환 |
| 7004 | 1 | 90001 | -50 | 이동 출발 |
| 7004 | 2 | 90003 | +50 | 이동 중 증가 |
| 7005 | 1 | 90003 | -45 | 분할 인수 |
| 7005 | 2 | 90004 | +45 | 서울 인수 |
| 7006 | 1 | 90003 | -5 | 분실 확인 후 승인 반영 |

최종: 인천 정상 30, 불량 30, 이동 중 0, 서울 정상 45. 회사 총보유 105 = 최초 110 - 분실 5. 불량 전환과 정상 내부 이동의 이벤트 내 증감합은 0. 분실조정은 -5이다.

재고 예약 사례: 정상 보유 150, 예약 80, 그중 할당 60이면 신규 가용 70, 미할당 예약 20. 할당을 다시 차감하지 않는다. 출고제한과 예약이 겹치는 경우 단순 차감식 대신 교집합과 예약 해제/재할당 정책이 필요하다.

## 7. 공통 재고 엔진과 트랜잭션 설계

[기존 개념] WORK_EVENT와 STOCK_LEDGER를 구분하고, 이벤트 키와 원장 복합키로 중복을 방지하며 원장·현재고·반영상태를 동일 트랜잭션에 포함한다.

[별도 구현 학습] 다른 강의 및 공통 Java/Rails 엔진 예제에서는 STOCK_EVENT, STOCK_MOVEMENT, STOCK_SLICE_ID, ON_HAND_QTY, RESERVED_QTY, VERSION_NO 명칭도 사용했다. 이것은 v0.1의 WORK_EVENT, STOCK_LEDGER, SLICE_ID, ONHAND_QTY, REVISION_NO와 개념적으로 대응하지만 완전히 동일한 스키마로 검증된 것은 아니다. 별도 구현의 예약수량 방식도 v0.1의 재고풀 예약 모델과 통합 검증이 필요하다.

권장 처리 개념(의사코드):

```text
BEGIN TRANSACTION
  claim event by stable (source system, source event key)
  verify duplicate payload/identity and return previous result if already posted
  validate document state, period attribution and original correction references
  resolve/create slices by business unique key
  lock affected reservation/pool/slice rows in agreed global order
  validate stock, reserved amounts, serial and other invariants
  create all signed ledger legs (immutable)
  update balance by net delta per slice
  update reservation/allocation effects atomically where applicable
  persist posting result (and outbox, if needed)
COMMIT
```

핵심 검토 사항:
- 이벤트 키 UNIQUE만으로 멱등성이 완성되지 않는다. 같은 키에 다른 payload가 들어오는 경우 충돌 처리, timeout 후 재요청, 완료 응답 유실을 고려한다.
- `UPDATE balance SET qty = qty + :delta WHERE ...`와 영향 행수 검증. 단순 read-compute-overwrite는 lost update 위험.
- 존재하지 않는 신규 구획/현재고 행은 SELECT FOR UPDATE로 잠기지 않는다. 유일성 충돌 처리와 재조회 전략 필요.
- 교착을 줄이려면 모든 종류의 업무에서 잠금 순서를 동일하게 정의해야 한다. 오류 시 전체 트랜잭션 재시도 및 중복 방지.
- 원장뿐 아니라 예약·할당·출고 작업 상태와 보유재고의 정합성도 보호해야 한다.
- 현재고 재구성 및 일재고 재계산·월마감은 신규 재고 수불이 아니다. 현재고에 다시 가산해서는 안 된다.

## 8. 대용량 일재고 물리 모델 v0.2 제안

전제: 500만 관리 대상, 일 수불원장 100만 행, 일 수불 발생 구획 50만(10%), 1년 365일, 월마감 500만 행씩. 실제 분포가 아닌 비교 가정이다.

| 데이터 | 연간 | 5년 |
|---|---:|---:|
| 원장 | 365,000,000 | 1,825,000,000 |
| 전체 일재고 | 1,825,000,000 | 9,125,000,000 |
| 희소 일재고(10%) | 182,500,000 | 912,500,000 |
| 월마감(월 500만×12) | 60,000,000 | 300,000,000 |

행당 100B라는 단순 가정에서 일재고 5년은 전체 912.5GB, 희소 91.25GB(십진 GB). 테이블/인덱스 실제 저장량, REDO/UNDO, 마감·정정 버전과 압축은 포함하지 않았다.

### 8.1 세 방식 비교

| 항목 | A 전체 일재고 | B 희소 일재고 | C 월 기준점+원장 |
|---|---|---|---|
| 생성 | 매일 500만 행 | 매일 약 50만 행 | 별도 일재고 없음 |
| 최신 일재고 PK | BUSINESS_DATE+SLICE_ID | 동일 | 해당 없음 |
| 특정일 조회 | 직접 조회 | 이전 유효 행 찾아 이월 | 기준점 이후 원장 합산 |
| 0 재고 | 직접 기록 | 0 전환 반드시 기록 | 원장 누계로 계산 |
| 수불 순증감 0 | 기록 | 수불이 있으면 기록 | 원장 보존 |
| 소급 정정 | 이후 모든 영향 날짜 재집계 | 수불일·기준점 위주 재집계 | 기준점 무효화/보정 검토 |
| 센터 전체 과거 조회 | 단순 | 이전 행 대량 탐색 | 대량 원장 집계 부담 |
| 화면 소량 조회 | 단순 | 인덱스 의존 | 기준점과 대상 원장량에 따라 유리 |
| 복잡도 | 상대적으로 낮음 | 높음 | 중간~높음 |

[제안] 이전 결론은 B + 공식 월마감 + 원장 혼합형을 우선 검토. 단, 실제 벤치마크 전의 가설이며 C(또는 일별 수불 요약+월 기준점)로 시작하는 더 단순한 설계도 검토 요청.

### 8.2 신규/변경 테이블 후보

| 엔터티 | PK 후보 | 역할 |
|---|---|---|
| DAILY_STOCK_FULL | BUSINESS_DATE+SLICE_ID | 방식 A 최신 결과 |
| DAILY_STOCK_SPARSE | BUSINESS_DATE+SLICE_ID | 방식 B 최신 결과 |
| DAILY_STOCK_HIST | BUSINESS_DATE+SLICE_ID+RUN_SCOPE_ID | 이전 결과·정정·삭제 이력; 공개시점 별도 필요 |
| DAILY_CARRY | SLICE_ID | 마지막 집계 결과를 유지하는 배치용 상태 |
| STOCK_CHECKPOINT | CHECKPOINT_ID | 계산용 기준재고, 날짜/버전/범위 업무키 미정 |
| DAILY_PRODUCT_SUMMARY | 업무일자+센터+상품 | 조회/대사 목적 집계(필요 시 추가) |
| DAILY_MOVEMENT_SUMMARY | 구획+일자+회차+수불유형 | 유형별 수불집계 대안 |

DAILY_CARRY는 실시간 STOCK_BALANCE와 다르다. LAST_PROCESSED_DATE는 구획별 마지막 변경일일 수 있으며, 센터/범위별 일별 집계 완료일과 혼동하면 안 된다. 원장 소급 정정 시 해당 이월 상태도 재구성되어야 한다.

### 8.3 공통 샘플 데이터

11월 공식 기말 100. 12월 수불: 1일 +50/-20, 3일 -130, 5일 +40, 6일 +25/-25.

| 일자 | 기초 | 증가 | 감소 | 기말 | 희소 저장 |
|---|---:|---:|---:|---:|---|
| 12.01 | 100 | 50 | 20 | 130 | O |
| 12.02 | 130 | 0 | 0 | 130 | X |
| 12.03 | 130 | 0 | 130 | 0 | O |
| 12.04 | 0 | 0 | 0 | 0 | X |
| 12.05 | 0 | 40 | 0 | 40 | O |
| 12.06 | 40 | 25 | 25 | 40 | O |
| 12.07 | 40 | 0 | 0 | 40 | X |

희소 방식은 11월 말 초기 기준점을 추가로 보존한다. 12월 4일 조회 시 12월 3일의 0을 반환한다. 12월 6일은 순수불 0이라도 거래가 있었으므로 저장한다. 집계 미완료 또는 구획 최초 등장 이전은 0으로 간주하지 않는다.

## 9. Oracle 19c 물리 설계 및 SQL 핵심

### 9.1 원장 파티션 후보

업무일자를 WORK_EVENT에서 STOCK_LEDGER로 복제하고, 복합 FK로 일치하도록 보장한다. 날짜를 PK에 추가해도 원래 이벤트+변동순번의 유일성이 유지되려면 이벤트의 업무일자가 불변이고 복합 FK가 강제되어야 한다.

```sql
ALTER TABLE WORK_EVENT ADD CONSTRAINT UK_EVENT_DATE
  UNIQUE (EVENT_ID, POSTING_BUSINESS_DATE);

CREATE TABLE STOCK_LEDGER (
  BUSINESS_DATE DATE NOT NULL,
  EVENT_ID NUMBER(15) NOT NULL,
  LEG_NO NUMBER(5) NOT NULL,
  SLICE_ID NUMBER(15) NOT NULL,
  SIGNED_QTY NUMBER(18,3) NOT NULL,
  MOVEMENT_TYPE VARCHAR2(30) NOT NULL,
  CONSTRAINT PK_STOCK_LEDGER PRIMARY KEY
    (BUSINESS_DATE, EVENT_ID, LEG_NO) USING INDEX LOCAL,
  CONSTRAINT FK_LEDGER_EVENT_DATE FOREIGN KEY
    (EVENT_ID, BUSINESS_DATE) REFERENCES WORK_EVENT
    (EVENT_ID, POSTING_BUSINESS_DATE),
  CONSTRAINT FK_LEDGER_SLICE FOREIGN KEY (SLICE_ID)
    REFERENCES STOCK_SLICE (SLICE_ID),
  CONSTRAINT CK_LEDGER_DATE CHECK (BUSINESS_DATE = TRUNC(BUSINESS_DATE)),
  CONSTRAINT CK_LEDGER_QTY CHECK (SIGNED_QTY <> 0),
  CONSTRAINT CK_LEDGER_LEG CHECK (LEG_NO > 0)
)
PARTITION BY RANGE (BUSINESS_DATE)
INTERVAL (NUMTOYMINTERVAL(1, 'MONTH'))
(PARTITION P_BEFORE_2026 VALUES LESS THAN (DATE '2026-01-01'));

CREATE INDEX IX_LEDGER_SLICE_DATE
  ON STOCK_LEDGER (SLICE_ID, BUSINESS_DATE) LOCAL;
```

DDL은 기존 부모 테이블 및 제약이 존재한다고 가정한 발췌이며 실행 테스트하지 않았다. DATE 타입의 시간 부분 정규화, 파티션 옵션 라이선스, 인덱스 종류를 확인해야 한다.

### 9.2 일재고 PK/인덱스 후보

```sql
-- 최신 일재고 PK, 전체/희소 공통
PRIMARY KEY (BUSINESS_DATE, SLICE_ID) USING INDEX LOCAL
-- 특정 재고의 기간 조회 후보
CREATE INDEX IX_DS_SLICE_DATE
ON DAILY_STOCK_SPARSE (SLICE_ID, BUSINESS_DATE) LOCAL;
```

업무일자 RANGE 월별 파티션을 우선 검토. 전체 일재고는 월 1.5억 행이므로 일별 분할 또는 RANGE+HASH도 비교한다. Local Unique Index는 파티션 키를 포함해야 한다. 오래된 구획의 직전 희소 행 탐색은 다수 파티션을 탐색할 수 있어 월 기준점, global index, 구간 모델 등 비교 필요.

### 9.3 공통 반영 원장 뷰

```sql
CREATE OR REPLACE VIEW V_POSTED_MOVEMENT AS
SELECT L.BUSINESS_DATE, L.EVENT_ID, L.LEG_NO,
       L.SLICE_ID, L.SIGNED_QTY, L.MOVEMENT_TYPE, P.POSTED_AT
  FROM STOCK_LEDGER L
  JOIN EVENT_POSTING P ON P.EVENT_ID = L.EVENT_ID
 WHERE P.STATUS = 'POSTED';
```

기존 POSTED 원장을 역수불 정정하면서 과거 POSTED 상태를 취소하여 조회에서 빼면 이중 제거될 수 있다. 유효 원장 상태의 의미를 불변으로 유지해야 한다. 원장 자체를 커밋된 반영 효과로만 저장하여 상태 조인을 줄이는 설계도 검토한다.

### 9.4 전체 일재고 생성(개념 SQL)

```sql
WITH M AS (
 SELECT SLICE_ID,
        SUM(CASE WHEN SIGNED_QTY > 0 THEN SIGNED_QTY ELSE 0 END) INC_QTY,
        SUM(CASE WHEN SIGNED_QTY < 0 THEN -SIGNED_QTY ELSE 0 END) DEC_QTY
   FROM V_POSTED_MOVEMENT
  WHERE BUSINESS_DATE = :baseDate
  GROUP BY SLICE_ID
)
SELECT O.SLICE_ID, O.OPENING_QTY,
       NVL(M.INC_QTY,0) INC_QTY, NVL(M.DEC_QTY,0) DEC_QTY,
       O.OPENING_QTY + NVL(M.INC_QTY,0) - NVL(M.DEC_QTY,0) CLOSING_QTY
  FROM STG_DAILY_OPEN O LEFT JOIN M ON M.SLICE_ID = O.SLICE_ID
 WHERE O.RUN_SCOPE_ID = :runScopeId;
```

STG_DAILY_OPEN은 해당 날짜의 검증된 기초재고와 관리대상(신규 포함)을 준비한 작업영역. 운영에서는 센터/범위 및 동일한 원천 스냅샷을 적용한 뒤 INSERT SELECT 또는 staging 공개 방식 사용.

### 9.5 희소 일재고 생성 및 조회

위 M(일자별 원장 집계)을 DAILY_CARRY와 조인하여 변경 구획만 생성한다. 기존 구획의 기초자료가 누락된 경우 오류이며, 검증된 신규 구획만 0으로 초기화한다. 단순 INNER JOIN으로 누락 구획을 무시하지 않아야 한다.

```sql
SELECT BUSINESS_DATE, CLOSING_QTY
  FROM DAILY_STOCK_SPARSE
 WHERE SLICE_ID = :sliceId
   AND BUSINESS_DATE <= :baseDate
 ORDER BY BUSINESS_DATE DESC
 FETCH FIRST 1 ROW ONLY;
```

기간 전체 표시는 날짜 달력과 희소 데이터를 LEFT JOIN한 뒤 `LAST_VALUE(CLOSING_QTY IGNORE NULLS) OVER (ORDER BY BUSINESS_DATE ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)`로 이전 수량을 이월한다. 조회 시작일 직전 기준자료를 포함한다. 집계완료·공개 상태와 관리유효기간을 선검증해야 한다.

### 9.6 월마감 + 원장

```sql
-- :baseQty 는 선택한 유효 기준점의 기말수량
-- :anchorFromDate 는 기준일 다음 날
SELECT :baseQty + NVL(SUM(SIGNED_QTY),0) AS CLOSING_QTY
  FROM V_POSTED_MOVEMENT
 WHERE SLICE_ID = :sliceId
   AND BUSINESS_DATE >= :anchorFromDate
   AND BUSINESS_DATE < :baseDate + 1;
```

기간별 일재고는 날짜별 INC/DEC 집계 후 누적 SUM OVER로 기말을 계산한다. 기준점 이전에 소급 반영된 원장이 존재하거나 기준점 정보기준과 조회 기준이 다르면 이 단순 SQL은 부정확하다. 신규 구획의 기준점 부재는 관리 시작 시점과 원천을 검증해야 한다.

## 10. 소급 정정 및 마감 정책 사례

11월 기말 확정 100, 12월 순수불 -60, 현재고 40. 12월 8일에 11월 28일 누락 반입 +20을 발견한다.

| 처리 정책 | 11월 공식 기말 | 12월 기초 | 12월 귀속 정정 | 현재고 |
|---|---:|---:|---:|---:|
| 정정 전 | 100 | 100 | 0 | 40 |
| 당월 반영 | 100 | 100 | +20 | 60 |
| 소급 정정 + 재마감 | 120 | 120 | 0 | 60 |

과거 귀속 원장 +20을 추가했는데 이전 확정본 100을 계속 계산 기준으로 쓰면 12월 재고를 40으로 잘못 계산한다. 해결 대안: 공식 재마감, 별도 계산용 기준점 재생성, 기준점 이후 인식된 과거 귀속 보정분 반영. 어느 경우에도 중복 반영 금지.

공식 확정본과 최신 업무 귀속 기준 재고를 분리해 보여줄 수 있어야 한다. 최신 공식 마감은 MAX(VERSION_NO)와 같지 않을 수 있다(실패, 승인 대기). 마감 의존관계는 정확한 기준 버전을 가리켜야 하며 기간별 이월 및 전체 센터 합산에도 일관성을 유지해야 한다.

[검토] 마감 승인 도중 과거 귀속 업무가 커밋되는 race condition을 어떻게 차단/감지할지 미확정. 마감기간 잠금, 상태 전환, cutoff 이후 이벤트 분류, 재마감 승인 및 이후 기간 영향 전파를 함께 검토한다.

## 11. 배치 설계 제안

- InventoryPostingJob: 업무 확정 및 원장/현재고 반영, 멱등성 및 재시도.
- DailyStockJob: 범위·정보기준 확정 → 당일 원장 GROUP BY → 기초재고 준비 → 일재고 및 이월상태 생성 → 검증 → 공개.
- InventoryCorrectionJob: 정정된 구획과 최초 영향일 선정, 후속 일재고/체크포인트 재계산, 필요시 재마감 요청.
- MonthlyClosingJob: 이전 공식 기준점·유효 수불·재고대사 확인, 잠정 자료 생성, 승인 확정본 공개.
- ReconciliationJob: 원장과 현재고 및 외부 자료의 비교, 불일치 사건/조치와 분리.

Spring Batch + MyBatis 사용 시 단순 집계는 Java 행별 SQL 호출보다 Oracle 집합 SQL(INSERT SELECT/GROUP BY/MERGE)을 우선 검토한다. 센터별 독립 트랜잭션(REQUIRES_NEW, 별도 Bean 경유) 및 센터 내 독립 범위 처리를 검토하되, 이동과 같은 다중 센터 원장 효과는 함께 원자적으로 반영해야 한다. 일재고의 부분 커밋과 공개 정책은 별개 설계 필요.

Oracle READ COMMITTED에서는 개별 SQL 문 기준 일관성이 보장되므로 다단계 집계가 동일 SCN을 읽는다고 가정할 수 없다. 스테이징, 동일 AS OF SCN, 별도 원천 확정 등으로 기준을 고정한다. POSTED_AT은 트랜잭션 커밋 직전 할당한 시각일 수 있으므로 엄밀한 커밋 가시성 기준으로 충분하지 않다. Flashback Query는 UNDO 보존 등 제약이 있고 장기 감사 이력을 대신하지 않는다.

## 12. 독립 검토 전에 발견한 우선순위별 보완점

아래는 이미 완전히 해결된 사항이 아니라 이번 정리에서 드러난 위험 및 검토 질문이다.

### P0 — 재고 정확성에 직접 영향

| ID | 검토사항 | 구체적인 실패 사례 / 검토 방향 |
|---|---|---|
| R01 | 멱등성 계약 | 동일 key/다른 payload, 응답 유실, 작업 중 rollback 재요청. source 범위와 변경 불가 이벤트 내용 검증 필요. |
| R02 | 신규 구획 동시 생성 | 두 트랜잭션 모두 행 없음 확인 후 서로 다른 ID INSERT. 업무 UK 및 충돌 재조회, 현재고 초기화 보장. |
| R03 | 예약·할당 정합성 | 풀 단위 예약과 구획별 RESERVED_QTY 혼용 시 이중 차감·초과 예약. 예약풀의 겹침과 가변 소속까지 검증. |
| R04 | Serial 수량 | 동일 Serial이 서로 다른 위치/구획에 동시에 1개씩 존재할 수 있음. 전체 보유 합 0 또는 1, 단위 및 이동 원자성 제약 필요. |
| R05 | 이동·전환 | 순수불합 0만으로 정상이라고 판단 불가. 상품/LOT/출처/소유·양방향 구획 및 이동회차 일치 확인. |
| R06 | 과거 귀속 정정 | 기존 체크포인트 이전의 신규 원장 누락, DAILY_CARRY 정정 누락, 재마감 때 현재고 이중 증감. |
| R07 | 집계 일관성 | 단순 POSTED_AT cutoff 또는 최신 상태 조회로 서로 다른 커밋 집합 사용 가능. SCN/확정 스냅샷 및 공개 정책 설계. |
| R08 | 마감 동시성 | 마감 완료 검사 직후 같은 기간 수불 반영 가능. 마감과 posting의 공통 게이트 및 승인 규칙 필요. |
| R09 | 실사 정합성 | 계수 중 입출고 발생, 원인 다른 불일치 또는 동일 사건 반복, 승인 전후 현재고 변화. 차이와 조정근거 추적. |
| R10 | 취소/정정 의미 | 역수불을 추가하면서 원장 원본을 조회 제외하면 이중 반영. 원이벤트·원변동 참조, 정정 귀속 및 상태 규칙 필요. |
| R11 | 0/NULL/미집계 | 희소행 부재를 정상 무수불로 판단하면 누락을 숨김. 공개 범위, 초기화, 관리기간, 0 전환 보존 필수. |
| R12 | 집계 공개·복구 | 일부 일재고만 커밋된 상태 노출, carry만 갱신, 재시도 중 이전 기말 오사용. 버전 staging 및 공개의 원자성 검토. |

### P1 — 업무 모델과 확장성

| ID | 검토사항 | 질문 |
|---|---|---|
| R13 | 재고구획 과도한 세분화 | 모든 상품에 반입층을 적용해야 하는가? 출처 미관리 상품, LOT, FIFO 할당 및 원가층이 서로 다른 요구일 수 있다. |
| R14 | 화주·소유권·테넌트 | 3PL 및 ERP 확장 시 동일 상품/위치/LOT에 서로 다른 화주 재고가 존재할 수 있다. 소유권·법인·테넌트 차원을 재고 업무키에 어떻게 포함할 것인가? |
| R15 | 제한사유집합 | 동일 집합의 유일성·불변성, 리콜 대량적용, 복수 제한 해제. 구획 폭증과 보류 별도 모델의 장단점. |
| R16 | 전표 통합 | 공통 DOC/DOC_LINE/WORK_EVENT가 지나치게 범용적인가? 유형별 필수 속성·상태 전이와 특화 엔터티의 균형. |
| R17 | 위치와 운송 | 동일 위치 hierarchy로 이동 중/가상/작업장 위치까지 표현하는 것이 타당한가? 운송 회차 및 위탁/책임 추적 필요. |
| R18 | 예약 정책 | 센터·상품 예약과 LOT/FEFO 예약의 우선순위·기한·정책 범위가 유동적일 때 풀 중복 관리 방법. |
| R19 | 단위·수량 | 기준 단위, 포장단위 변환, 소수 정밀도, 반올림, Catch Weight 및 Serial 단위 강제. |
| R20 | 시간·기준정보 변경 | 현지 업무일 마감시간, 타임존, LOT 유통기한 변경, 위치 소속 변경 및 과거 조회의 의미 보존. |
| R21 | 원가 분리 | FIFO/FEFO 물류 할당과 회계 원가층은 다르다. 이동 중 원가, 반품·조정·재평가·회계 연계 및 평가 마감은 후속 범위. |
| R22 | 외부 재고대사 | 내부/외부/물리 재고의 단위와 cutoff 일치. 반복 관측과 누적차이·미조치·전송상태 분리. 미신고와 0 신고를 구분. |

### P2 — 물리 설계 및 운영

| ID | 검토사항 | 질문 |
|---|---|---|
| R23 | 규모 추정 | 500만 현재고 행이 곧 500만 활성 구획인지? 반입층·제한 상태별 생성 증가, 0 구획 보존 및 수불 피크 분포. |
| R24 | 파티션 | 업무일자 월별/일별 RANGE, RANGE+HASH, local/global index, 보존기간 파티션 삭제 및 과거 정정 비용. |
| R25 | 인덱스·조회 | 특정 구획 장기간 무수불의 직전 행 탐색 비용, EVENT_POSTING 조인, 통계 및 실행계획. |
| R26 | 과도한 파생 테이블 | DAILY_CARRY, CHECKPOINT, DAILY_PRODUCT_SUMMARY, 일별 유형집계가 동시에 꼭 필요한가? 각 원천·재생성 가능성과 장애 복구 책임. |
| R27 | 화면 페이징 | 대상 100건 선조회가 재고수량 정렬/필터링에 부적합할 수 있음. 상품과 구획 단위의 다중성도 고려. |
| R28 | 대량 처리 | 센터별 처리의 데이터 편향, 잠금 경합, REDO/UNDO/TEMP, 병렬 DML, 백업·복구·아카이빙. |
| R29 | 보존과 재현 | 원장 5년 보존·삭제 후 기준점과 원인 이력, 법적/회계 보존 요건, 원본 마감·정정 내역의 장기 재현. |
| R30 | 운영 관측성 | 이벤트별 지연, 재처리, 미반영·교착·집계 진척, 정합성 검사 및 자동화 테스트. |

특히 Oracle 복합 FK는 일부 키가 NULL이면 일치 제약이 우회될 수 있으므로 필수 컬럼은 NOT NULL을 적용하고 유형별 조건을 검증한다. LOT와 상품 소속, 풀과 할당 구획 소속, 현재 마감 포인터와 기간 소속은 단순 개별 FK만으로 충분하지 않을 수 있다.

## 13. 범용 엔진 V1과 후속 확장 — 독립 검토용 후보

[제안] 60개 내외 논리 엔터티를 한꺼번에 구현하는 대신 최소한의 정확한 수량 엔진부터 구축할지 검토해 달라.

| 단계 | 범위 후보 |
|---|---|
| V1 수량 엔진 | PRODUCT, WAREHOUSE/LOCATION, STOCK_SLICE, WORK_EVENT, STOCK_LEDGER, STOCK_BALANCE. LOT/품질 최소 조건 포함 여부 결정. 반입·반출·내부 이동·정정, 동시성·멱등성 테스트 |
| V1.1 WMS 업무 | 전표·분할, 예약/할당, LOT/Serial 및 기한·리콜, 실사/조정, 이동 중 재고의 세부 처리 |
| V1.2 집계·마감 | 희소/전체/월 기준점 방식 선택, 공식 마감·재마감 및 정정 이력, 외부 대사 |
| V2 ERP 확장 | 멀티테넌트/화주/소유권, 구매·판매·생산, 원가·회계 평가 및 결산 연계 |

주의: 멀티테넌트, 화주/소유권, 기본 단위, 음수재고 허용 등 재고의 업무 정체성을 바꾸는 정책은 후속 구현이라도 초기 인터페이스/모델에서 미리 결정하는 편이 안전하다. V1에서 예약·LOT 등을 지원한다고 공표하려면 해당 불변조건도 V1에 포함해야 한다.

## 14. 검증 테스트 계획

| 테스트 | 기대 결과 |
|---|---|
| T01 동일 반입 +50 두 번 재전송 | 최초 한 번만 반영 |
| T02 같은 이벤트키에 다른 수량 | 충돌 검출, 자동 성공 처리 금지 |
| T03 보유 100에 동시에 80/70 예약 | 유효 예약 총합 100 이하, 부족 대기 |
| T04 동일 신규 구획 동시 반입 | 업무 구획 1개, 두 정상 이벤트의 수량 합 |
| T05 이동 -100/+100 중 한 쪽 오류 | 전체 롤백, 단독 효과 없음 |
| T06 동시 반대 방향 이동 | 일관된 잠금 순서, 교착 시 안전한 재시도 |
| T07 동일 Serial 중복 반입 | 승인된 반품 등 정상 lifecycle이 아닌 중복은 거부 |
| T08 0 재고 전환 및 무수불 다음날 | 0 유지, 직전 양수 오조회 금지 |
| T09 당일 수불 순증감 0 | 증가/감소 각각 보존 |
| T10 실사 중 입출고, 재실사, 승인 지연 | 기준시점 비교 및 확정 차이만 반영 |
| T11 월마감 이후 전월 소급 | 최초본 보존, 최신 공식본 및 계산 기준 일치 |
| T12 배치 실패 후 재시작 | 이중 반영 및 부분 공개 없음 |
| T13 마감 승인과 과거 귀속 posting 동시 실행 | 승인된 정책대로 차단/분류/재집계 |
| T14 원장과 현재고 재구성 비교 | 같은 정보기준에서 수량차 0 |
| T15 과거 집계 버전 재조회 | 당시 공개된 값 정확히 재현 |
| T16 500만 상태/100만 일 수불 | 실제 배치 SLA·조회 p95/p99·읽기량·REDO 측정 |

벤치마크: 특정 상품 30일, 상품 100개, 센터 전체 특정일, 월 3천만 원장 집계, 희소 50만/전체 500만 일재고 생성, 과거 30일 정정, 피크 150만 수불, hot SKU 경합, 실제 분포 기반 테스트. DBMS_XPLAN.DISPLAY_CURSOR('ALLSTATS LAST +PARTITION +PREDICATE') 등의 실행통계와 실제 처리량·잠금 및 I/O 측정. 시간 목표 및 하드웨어는 미정이며 성능 우위를 아직 검증하지 않았다.

## 15. Claude에게 요청할 최종 검토 결과 형식

당신은 대규모 WMS/ERP 데이터 모델러이자 Oracle 아키텍트, 재고 도메인 설계자다. 이 문서의 모든 결론을 재검토해 달라. 단순 교과서 설명이나 칭찬보다 구체적인 반례와 대안을 제시해 달라.

1. **전체 판정:** 논리적으로 타당한 부분, 명백한 오류, 업무정책 미확정, 실측이 필요한 항목을 구분한다. 운영 가능 여부와 학습 모델의 타당성을 구별한다.
2. **엔터티별 감사:** 주요 엔터티의 Grain, 후보키, PK, FK, 유일성, NULL, 상태, 함수적 종속성, 소속 제약을 확인한다. 특히 STOCK_IDENTITY, STOCK_SLICE, RECEIPT_LAYER, RESTRICTION_SET, STOCK_POOL의 필요성과 복잡성을 검토한다.
3. **반례 중심 검증:** 입출고·이동·예약·LOT/Serial·실사·정정·마감에서 위 모델을 깨는 구체적인 샘플 데이터를 최소 10개 제시한다. 어떤 제약/트랜잭션으로 방지할지 설명한다.
4. **모델의 최소화:** 삭제/통합할 엔터티와 유지/추가할 엔터티를 구분하고, 단순 V1 및 확장형 ERD 두 가지를 Mermaid로 제시한다. 제안된 변경이 어떤 기존 업무 규칙을 수정하는지 표시한다.
5. **트랜잭션 설계:** 공통 StockPostingEngine의 이벤트 멱등성, 잠금순서, 신규 구획 동시생성, 재고/예약/원장 원자성, 오류/재시도 처리 설계를 평가하고 개선 의사코드와 SQL을 제시한다.
6. **대용량 일재고:** A 전체, B 희소, C 월 기준점+원장, D 일별 수불 요약+기준점(기초/기말은 조회 계산)까지 비교한다. 500만 상태, 일 100만 원장, 하루 50만 변경구획 가정에서 어떤 방식이 합리적인지 업무별로 분석한다. 성능 수치를 측정 없이 단정하지 않는다.
7. **소급·마감:** 공식 확정본과 최신 계산 기준점 분리, 이월, 후속 기간 의존성, 배치 기준시점, 공개버전, cutoff 전후 커밋의 안전성을 검토한다.
8. **Oracle 물리 설계:** 19c 기준 PK/UK/FK, local/global index, 파티션, 제약, 집합 SQL과 Java/Spring Batch 경계를 검토한다. 틀린 SQL을 찾으면 수정한다. 공식 문서 근거와 실행 검증 여부를 구분한다.
9. **최종 결과표:** 발견사항 ID | 심각도(P0/P1/P2) | 기존 설계 | 문제 | 반례 | 수정 권장안 | 영향 엔터티·업무규칙 | 검증 방법.
10. **학습/개발 계획:** 확정 전에 추가 확인할 업무 질문, 먼저 구현할 V1 범위, 필요한 자동 테스트와 벤치마크, 보류할 기능을 우선순위 순으로 제시한다.

기존 약 60개 전체 엔터티와 BR 원문은 별도 제공되지 않았음을 고려하고, 이 요약만으로 확인 불가능한 부분을 사실처럼 가정하지 말아 달라. 제안과 검증된 사실을 구분해 달라. 기존 설계를 유지할 이유가 있으면 설명하고, 더 단순한 설계가 가능하면 적극 제안해 달라.

## 부록. Oracle 공식 문서 참고

- SQL Language Reference, constraint: https://docs.oracle.com/en/database/oracle/oracle-database/19/sqlrf/constraint.html
- Data Concurrency and Consistency: https://docs.oracle.com/en/database/oracle/oracle-database/19/cncpt/data-concurrency-and-consistency.html
- Partitioning Concepts: https://docs.oracle.com/en/database/oracle/oracle-database/19/vldbg/partition-concepts.html
- Index Partitioning: https://docs.oracle.com/en/database/oracle/oracle-database/19/vldbg/index-partitioning.html
- Flashback Technology: https://docs.oracle.com/en/database/oracle/oracle-database/19/adfns/flashback.html
- Licensing Information: https://docs.oracle.com/en/database/oracle/oracle-database/19/dblic/Licensing-Information.html

이 문서의 예시 SQL은 부모 테이블 및 일부 업무 컬럼을 생략한 검토용 발췌이다. 완전 실행 가능한 설치 스크립트나 검증 완료된 설계 명세서가 아니다.
