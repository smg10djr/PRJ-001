---
project: PRJ-001
status: active
baseline: A7-v2.6
updated: 2026-12-16
---
# PRJ-001 Prototype 진행 현황

기준: [[00-Development-Guide]] · [[ADR-DEV-001-Prototype-First]]. 이 기록은 Git 저장소 `494eca215f690b503662bc63870edd66c7eae172`의 파일 목록과 문서 및 [[PRJ-001-Design-Review-A7-v2.6]]를 확인한 결과이며, 이번 문서 작업에서 테스트를 재실행하지 않았다.

## DB 기준 변경

[[ADR-DEV-002-SQLite-PostgreSQL]] · [[PRJ-001-DB-SWITCH-001]]

프로토타입은 SQLite에서 진행 중이다. PostgreSQL은 기능 구현 이후의 이식 및 운영 검증 대상이다. P01의 97개 일치 기록은 변경 전 기준선이다.

## P01 동기화 전 기록

| 대상 | 확인 상태 |
|---|---|
| A7 설계 / ERD / EX-007 | Git에 존재 |
| `BusinessEngine/be` | A8 V2.5 BE-001 예제; 검토 보고서상 16 tests / 82 assertions, 반입확정/적치만 실행 |
| A7 Final 문서 / 결과서 | 74 tests / 514 assertions 및 20단계 실행을 기록하나 대응 소스·로그가 현재 main에 없음 |
| A7 DDL + 현행 코드 | 독립 검토에서 2 failures / 7 errors 보고 (`qty_delta` 등) |
| 설계 Markdown 재생 | 검토 보고서상 PASS; 엔진 실행과 구별 |
| 당시 목표 DB의 Rails 어댑터 / 동시성 | 미검증 |

## P01 동기화 후 현황

[소스 860f7c7](../../app/prj001/README.md) · [REVIEW-003 검증 결과](../50-results/PRJ-001-REVIEW-003.md) · [24건 재검토](../70-review/chatgpt/PRJ-001-A7-v2.6-ChatGPT-Review-001.md)

A7 V2.6, 통합 ERD V2.3, EX-007 V2.3, BE-001~006 통합본을 기준으로 한다. 전표 정의 10개는 version 1, 재고 시나리오 8개는 version 2다. 실습 DDL은 app/prj001/db이며 구버전 쓰기 컬럼 QTY_DELTA와 통합원장의 ON_HAND_DELTA 및 COMMITMENT_DELTA를 섞지 않는다. 조회 뷰의 QTY_DELTA는 호환용이다.

## 로드맵 상태

| 단계 | 상태 | 다음 확인 |
|---|---|---|
| P01 | 실행 기준선 동기화 완료 | 97개 파일 대조, SQLite 74건·514개 검증 통과 |
| P02~P05 | 통합 실습본 확인 | 단계별 완료 조건과 PostgreSQL 적용성 별도 확인 |
| P06 | SQLite 실행과 문서 재생 통과 | 프로토타입 이후 Rails → PostgreSQL 전체 재생 |
| P07~P10 | 미검증/미완료 | PostgreSQL 안전성/성능/API/UI/릴리스 심사 |
| P11~P15 | 후속 | Prototype 종료 이후 확장 |

## 완료 기록 — P01 / PRJ-001-BASELINE-SYNC

- [x] 누락된 A7/BE-002~006 실행본과 테스트 증적을 확보하거나, 확보 불가 시 기존 BE-001에서 전환할 범위를 확정한다.
- [x] DDL/엔진/시나리오/EX-007의 버전을 비교하고 서로 다른 원장 컬럼을 혼용하지 않는다.
- [x] 재현 명령과 실행 환경을 기록한다. 문서 검증, SQLite 실행, PostgreSQL 실행을 각각 표시한다.
- [x] 결과를 `docs/50-results`에 저장한다. 다음 P02/P03 작업을 선택한다.

## 승인된 업무 정책과 구현 순서

[[ADR-DEV-003-WMS-Policies]]의 10개 정책을 채택했다. [설계 영향](../25-model/PRJ-001-A7-Policy-ERD.md) · [EX-008 및 우선순위](PRJ-001-EX-008.md) · [사전 확인](../50-results/PRJ-001-DEC-010.md)

|단계|적용 정책|상태|
|---|---|---|
|P03|POL-05·07·09·10|인덱스 3개와 공통 마감 검사 적용. 출하 원장 중복 조회 제거. 누적 검산 유지|
|P04|POL-06·08|다건 반입확정·전표별 독립 처리 및 적치 연결 검증|
|P05|POL-01~05|미지원 조건 거절, 부족·취소·복귀 구현 필요|
|P06|POL-01~10|EX-007 유지 및 EX-008 신규 자동 검증 필요|

## P03-01 · 무결성 실험 완료

[실험 설계](PRJ-001-P03-01.md) · [결과 및 재현](../50-results/PRJ-001-P03-01-result.md) · [작업 일지](../50-results/PRJ-001-Work-Log.md)

[ADR-DEV-004](../30-decisions/ADR-DEV-004-SQLite-Indexes.md)에 따라 3개 부분 인덱스를 SQLite DDL에 적용했다. 트리거 28개는 기각했다. [실제 적용 결과](../50-results/PRJ-001-P03-01-A.md)를 기준으로 한다.

## P03-02 · 업무일 마감 통제 완료

[설계](PRJ-001-P03-02.md) · [SQLite 결과](../50-results/PRJ-001-P03-02-result.md) · EX8-07 반례 해소. 운영 마감과 PostgreSQL 경합 시험은 남아 있다.

## P03-03 · 거래 검산 비용 분석 및 출하 검산 개선

[설계](PRJ-001-P03-03.md) · [SQLite 실험](../50-results/PRJ-001-P03-03-result.md) · C-3의 이력 길이 의존성을 확인했다. 사건 조회는 통합했고 누적 합산 전환은 보류한다.

## P03-04 · 변경 구획 일별 집합 대사 실험

[설계](PRJ-001-P03-04.md) · [SQLite 실험](../50-results/PRJ-001-P03-04-result.md) · 기준점 누락, 지연 반영, 과거 덮어쓰기, 오류 격리 15건과 EX8-09 등록 단계를 확인했다. 상쇄 leg와 변경 범위 밖 훼손은 놓친다. 기준점 테이블 영구 도입과 실시간 검사 축소는 결정하지 않았다.

## P03-05 · 소수 수량 반올림 비교 적용

[설계](PRJ-001-P03-05.md) · [결과](../50-results/PRJ-001-P03-05-result.md) · [ADR-DEV-005](../30-decisions/ADR-DEV-005-Quantity-Rounding.md) · 소수 수량 EX-007 3종이 20단계를 통과하도록 가용량과 검사 뷰를 소수 3자리 반올림 비교로 바꿨다. 입력은 정수 12자리로 제한했다. 테이블 CHECK 제약의 소수 시험은 P05 취소·부족 구현 때 수행한다.

## P03-04-A · 기준점 무결성 실험 완료

[설계](PRJ-001-P03-04-A.md) · [결과](../50-results/PRJ-001-P03-04-A-result.md) · R1~R6 회귀, 마감·등록 롤백, 헤더 유실을 검증했다. 전 기간 검증 비용을 고려해 실험 경로에 한정한다.

## P04 · 다건 반입확정과 독립 트랜잭션 완료

[호출 계약과 설계](PRJ-001-P04.md) · [검증 결과](../50-results/PRJ-001-P04-result.md) · EX8-06·08, 21번째 상세 장애와 실패 전표 재처리, 두 상품 적치 연결 확인. PostgreSQL 동시성은 미검증이다.

## 다음 작업 하나 — P05 예약 조건 및 미지원 요청 거절

POL-01·02에 따라 일반 예약의 전량 충족을 확인하고 지정 LOT 등 미지원 조건이 일반 예약으로 처리되지 않는지 검증한다.

### 독립 검토 우선순위

C-1은 REVIEW-003으로 해소했다. C-2 업무일 전역 잠금의 직렬화 및 C-3 거래마다 전체 원장 이력 합산은 P03/P07/P08의 필수 설계·성능 검토로 연결한다. 기존 안전 규칙을 임의 완화하지 않고 ADR 및 다중 세션 테스트로 대안을 검증한다. 지정 LOT 예약과 취소 등 승인 범위는 EX-008을 따른다.

G1~G4는 현재 통과로 표시하지 않는다. SQLite 통과만으로 운영 릴리스를 승인하지 않는다.
