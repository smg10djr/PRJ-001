---
project: PRJ-001
status: active
baseline: A7-v2.6
updated: 2026-12-19
---
# PRJ-001 Prototype 진행 현황

[현재 현황판](../wiki/index.md) · [과제별 종료 기록](../wiki/프로젝트관리/개발현황.md#과제별-종료-기록) · [2026-12-17 검증 기록](../50-results/PRJ-001-Status-676d5c7.md) · [ChatGPT와 Claude Code 분담 계획](PRJ-001-Next-Plan.md)

2026-12-17 기준 676d5c7의 SQLite CI 9단계 통과. 엔진 184건, Rails 46건, EX-007 28표·78행 및 단계별 불변식 검사. 아래 단계별 수치는 각 작업 당시 기록이다. 초기 조사 기준은 494eca215f690b503662bc63870edd66c7eae172다.

[승인 3건](../30-decisions/ADR-DEV-011-Count-Required.md) · [통합 ERD V2.4](../25-model/PRJ-001-Integrated-ERD-v2.4.md) · [증빙 필수화 작업서](PRJ-001-P06-B-02-SC.md) · [AUTH-01 초안](../30-decisions/ADR-DEV-012-AUTH-01.md)

## LLM-01 · 도착 등록 제안 서버 (PR #97)

[ADR-DEV-025](../30-decisions/ADR-DEV-025-LLM-Proposal.md) · [결과](../50-results/PRJ-001-LLM-01-result.md) · [독립 검토](../70-review/claude/PRJ-001-LLM-01-Review-001.md)

승인된 도착 등록 한 Action의 제안 발행·확정·취소를 구현했다. SQLite 22단계 통과, PostgreSQL 미지원.

## LLM-02 · 제안 확정 화면

[작업서 §6](PRJ-001-LLM-Plan.md) · [결과](../50-results/PRJ-001-LLM-02-result.md) · [독립 검토](../70-review/claude/PRJ-001-LLM-02-Review-001.md)

본인 제안의 목록·원문 대조·확정·취소 화면을 구현했다. SQLite 22단계와 Chromium 확인 통과, DB 변경 없음. AI 메모는 사용자 결정으로 제외했다.

## LLM-03 · 제한 조회와 MCP 서버

[작업서 §7](PRJ-001-LLM-Plan.md) · [결과](../50-results/PRJ-001-LLM-03-result.md) · [연결 안내](PRJ-001-LLM-Demo-Guide.md) · [독립 검토](../70-review/claude/PRJ-001-LLM-03-Review-001.md)

조회 도구 6개와 stdio MCP 서버를 구현했다. SQLite 22단계 통과, DB 변경 없음. 2026-12-22 사용자가 Windows Claude Desktop 연결을 확인했다.

## LLM-04 · 제안 도구

[작업서 §8](PRJ-001-LLM-Plan.md) · [도착 결과](../50-results/PRJ-001-LLM-04-result.md) · [예정·검수·입고 확정 결과](../50-results/PRJ-001-LLM-04-Inbound-result.md) · 독립 검토 [001](../70-review/claude/PRJ-001-LLM-04-Review-001.md) · [002](../70-review/claude/PRJ-001-LLM-04-Review-002.md)

예정·도착·검수·입고 확정 제안 도구 4종을 구현했다. SQLite 22단계 통과, DB 변경 없음. 실제 Claude Desktop에서 예정·도착·검수 제안을 확인했고, 입고 확정은 반입 현황으로만 확인했다.

## LLM-05 · 시연과 인계

[작업서 §10](PRJ-001-LLM-Plan.md) · [결과](../50-results/PRJ-001-LLM-05-result.md) · [관찰 기록표](PRJ-001-LLM-05-Observation.md) · [독립 검토](../70-review/claude/PRJ-001-LLM-05-Review-001.md)

합성 메일 시나리오의 서버·화면·DB 대조는 기대값과 일치했다. 코드 변경 없음. PC의 Claude Desktop 관찰(T18)도 마쳤다. 메일 속 지시대로 다른 화주를 조회하려 한 1건은 서버가 권한으로 막았다. 사용자 결정으로 반복 도착 재확인과 도구 안내를 보완했다([후속 결과](../50-results/PRJ-001-LLM-05-Safeguard-result.md)). 병합 뒤 PC의 Claude Code로 다시 확인해 메일 속 지시를 따르지 않았다(3회 중 3회). Claude Desktop 앱에서는 확인하지 않았다.

실제 메일 사용 전 차단 항목 4건(똑같은 행, LOT 없는 줄, 번호만 바꾼 예정, 원문 단위)도 구현했다([LLM-06 결과](../50-results/PRJ-001-LLM-06-result.md)). DB 변경 없음. 이어서 단위 없는 줄의 확인을 더하고 남은 LLM 정책 3건을 확정했다([OPEN-01 결과](../50-results/PRJ-001-OPEN-01-result.md)).

## AUTH-04 · 권한 구현 (PR #14 병합, 후속 #16 병합)

[D6~D15 승인](../30-decisions/ADR-DEV-014-AUTH-04.md) · [구현 작업서](PRJ-001-AUTH-04.md) · [Claude Code 전달 문구](PRJ-001-AUTH-04-prompt.md) · [DDL 초안 격리 검사 23건](../../app/labs/auth04/check.py)

책임자가 D6~D15를 모두 승인했다. 권한 3표와 두 열, ExecutionPolicy, 계정 중지·최초 관리자·업그레이드 명령의 구현 범위와 시험을 확정했다. 단계 A~E를 `auth-04` 브랜치에 구현했고 `bin/check.rb` 10단계가 통과했다(Rails 109건, auth 13건). 독립 검토는 조건부 승인이며 [결과](../50-results/PRJ-001-AUTH-04-result.md)에 반영 여부와 질문 5건을 적었다. AT16(AI)·AT18(PostgreSQL)은 미실행이다. A~F는 [PR #14](https://github.com/smg10djr/PRJ-001/pull/14)로 main b4b0925에 병합됐다.

**F단계(D16~D21, 2026-12-17)**: [결정](../30-decisions/ADR-DEV-015-AUTH-04.md)에 따라 F1 실제 DDL 검사(`check.py` 25건), F2 전역 계정 권한과 범위 관리자 분리, F3 권한 거절만 DENIED로 기록, F4 user 모드 `SOURCE_CONFLICT`와 요청키 규칙, F19 실제 SQLite 두 연결 경합을 `auth-04`에 구현했다. F01~F19와 기존 `bin/check.rb` 10단계가 통과했다. [결과](../50-results/PRJ-001-AUTH-04-F-result.md)에 시험별 기대·실제, 운영 설정 가정, 남은 위험을 적었다. 초기 검토 보류 후 재검토를 거쳐 병합했다. 후속 L1~L3은 [PR #16](https://github.com/smg10djr/PRJ-001/pull/16)으로 병합했다.

## AUTH-03 · 인증과 공통 업무 엔진 연결 설계

[설계 초안](../20-spec/PRJ-001-AUTH-03.md) · [인수 시험](PRJ-001-AUTH-03-tests.md) · [격리 16개 검사](../50-results/PRJ-001-AUTH-03-result.md)

전표 요청과 재고 명령의 감사 참조 분리, 트랜잭션 내부 재검사 및 중복 경합 복구를 제안했다. 신규 FK와 실제 서비스 구현은 미적용이다. SC/ME의 저장 증빙 필수화와 실제 사용자 인증을 구분한다.

## AUTH-02 · 권한 상세 설계 및 격리 검증

[D1~D5 승인](../30-decisions/ADR-DEV-013-AUTH-Policy.md) · [통합 ERD V2.5](../25-model/PRJ-001-Integrated-ERD-v2.5.md) · [상세 설계](../25-model/PRJ-001-AUTH-02.md) · [실험 결과](../50-results/PRJ-001-AUTH-02-result.md)

SQLite 격리 실험 42개 단언 통과. 서비스 적용, 실제 DB 이관 및 보호 트리거 채택은 대기 중이다. 기존 CI 수치와 별도 관리한다.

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
| P01 | 실행 기준선 동기화 완료 | 당시 97개 파일 대조, SQLite 74건·514개 검증 통과 |
| P02~P05 | 통합 실습본 확인 | 단계별 완료 조건과 PostgreSQL 적용성 별도 확인 |
| P06 | SQLite 통합, A/B 완료 | B-01 설계 완료, 증빙 저장·소비와 필수화 구현, 권한·API 검증 범위는 [개발현황](../wiki/프로젝트관리/개발현황.md) 참조 |
| P07~P08 | P07-A 병합(e539e04), P07-B 병합(6955cdc), P07-C 병합(816bffd), P07-D 병합(7688be9), P08 설계 초안 지시문 전달 | PostgreSQL 16에서 PG-15·PG-03·반입~반출·증빙 소비 통과([P07-A](../50-results/PRJ-001-P07-A-result.md)), PG-01 28표 78행 SQLite와 일치·PG-02 통과·CI PostgreSQL 작업 가동([P07-B](../50-results/PRJ-001-P07-B-result.md)), PG-04~12·14·17 두 세션 32건 통과, AT18 창·동시 계정 생성 결함 수정([P07-C](../50-results/PRJ-001-P07-C-result.md)), PG-13 연결 끊김 복구·Q8 재시도·끊김 뒤 PG-01 일치([P07-D](../50-results/PRJ-001-P07-D-result.md)). 성능·마감 기아(P08)·서버 장애 복구 미검증 |
| P09 | 일부 구현 | P09-01 반입확정 완료, P09-02 반입 API 4개 병합, P09-03 실사 증빙 API·감사 조회 독립 검토 후 PR #22 병합, UI 대기 |
| P10 | 미완료 | G1~G4 종료 심사 대기 |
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
|P05|POL-01~05|일반·부분 예약, 부족·취소·복귀 및 보류 검증. 지정 LOT 거절|
|P06|POL-01~10|EX-007·EX-008 SQLite 검증, 지원 경계는 P06 결과 참조|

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

## P05 · 반출·보류 SQLite 구현

[설계와 제한](PRJ-001-P05.md) · [검증 결과](../50-results/PRJ-001-P05-result.md) · EX8-01~05의 프로토타입 범위와 소수 취소 경계를 확인했다. 지정 LOT 선예약, 복수 위치 분할 재할당, 사용한 검수 정정은 후속 설계다.

## P05-A~E · SQLite 반출 예외 처리 검증

[구현 및 실행 결과](PRJ-001-P05-A-E.md) · 일반 해제 차단, 실사 승인, 불합격 격리, 부분 취소·복귀 및 부족 이력 검증. 업무 이력 2개는 신규 실습 DB 전용이다.

## P06 · SQLite 통합 시험 통과

[시험 기준](PRJ-001-P06.md) · [실행 결과](../50-results/PRJ-001-P06-result.md) · 기존 143건과 신규 8건 통과. EX8-09는 승인 전 차이 등록까지 검증했다.

## P09-01 · Rails 8 앱 골격과 반입확정 API 병합

[작업서](PRJ-001-P09-01.md) · [결과](../50-results/PRJ-001-P09-01-result.md) · Rails 8.0.2 `app/wms`와 `POST /api/v1/receipts` 1개, E1~E5 시험(46건)과 SQLite 설정 기록, 독립 검토 반영. `bin/check.rb` 9단계 통과. [PR #11](https://github.com/smg10djr/PRJ-001/pull/11)로 main에 병합했다. PostgreSQL 동시성, 실제 인증, 화면, 나머지 API는 미완료다.

## P06-A·B · 실사 중 적치 차단과 감모 증빙 검증 구현

[ADR-DEV-009](../30-decisions/ADR-DEV-009-Count-And-Missing.md) 승인 정책을 SQLite에서 구현했다. [P06-A 결과](../50-results/PRJ-001-P06-A-result.md): 실사 통제 중 조각으로의 적치 차단(EX8-11A~D). [P06-B 결과](../50-results/PRJ-001-P06-B-result.md): MISSING 처분의 실사 증빙 검증과 1회 소비(EX8-12A~E). 기존 엔진 151건과 Rails 46건 회귀 통과. P06-B 당시 증빙 영구 저장과 외부 연계는 미적용 상태였다.

## P06-B-01 · 실사 증빙 설계 완료

[정책 5건 승인](../30-decisions/ADR-DEV-010-Count-Evidence.md) · [격리 검증 완료](../50-results/PRJ-001-P06-B-01-result.md). [P06-B-02](PRJ-001-P06-B-02.md)에서 SQLite 저장·소비를 구현했다. P09-02 전체 API 개발에 앞서 검증한다.

## P09-02 · 반입 API 설계 및 인계

[Claude Code 작업서](PRJ-001-P09-02.md) · [API 계약](../20-spec/PRJ-001-P09-02-API.md) · [인수 시험](PRJ-001-P09-02-tests.md) · [엔진 검증](../50-results/PRJ-001-P09-02-design.md). 기존 반입확정과 신규 4개 경로를 연결하는 설계다. 구현 완료(브랜치 `p09-02`, 코드 3f18c6f, [PR #17](https://github.com/smg10djr/PRJ-001/pull/17) 병합): POST 4개와 IN02-01~14 시험, `bin/check.rb` 10단계 통과. 제안 3건은 사용자 확인 대기. [결과](../50-results/PRJ-001-P09-02-result.md)

## P09-03 · 실사 증빙 HTTP API와 감사 조회

[작업서](PRJ-001-P09-03.md) · [API 계약](../20-spec/PRJ-001-P09-03-API.md) · [시험표](PRJ-001-P09-03-tests.md) · [결과](../50-results/PRJ-001-P09-03-result.md). 증빙 등록·승인·취소 POST 3개와 감사 조회 GET 1개를 user 모드에서만 연다. 구현·시험 완료(브랜치 `p09-03`, Rails 222건 6195단언, `bin/check.rb` 10단계 PASS). 독립 검토 후 [PR #22](https://github.com/smg10djr/PRJ-001/pull/22) 병합. 당시 PostgreSQL 잠금·인증기관·운영 알림은 미검증.

## P06-B-02 · 실사 증빙 저장과 단일 소비

[ADR-DEV-010](../30-decisions/ADR-DEV-010-Count-Evidence.md) · [결과](../50-results/PRJ-001-P06-B-02-result.md) · [필수화 결과](../50-results/PRJ-001-P06-B-02-SC-result.md). `count_evidence` 표와 조건부 소비를 SQLite에 구현했다. 통합 ERD V2.4에 증빙을 반영했다. `SHORTAGE_COUNT`·`MISSING` 저장 증빙 필수화를 구현했다(엔진 194건·Rails 46건 SQLite 통과). AUTH-01 D1~D5는 승인됐다. 실제 권한 연동은 미구현이어서 P06-B-02는 부분 완료이고 PostgreSQL 재검증은 P07이다.

## 후속 작업 제안 — P09 최소 API·조회 화면

SQLite에서 정상·예외 시나리오를 API로 연결하고 업무 오류와 감사 이력을 확인한다. P07~08의 PostgreSQL 검증은 전환 단계에 진행한다. 엔진 연결 규칙 E1~E5와 시작 전 결정은 [P09 작업 문서](PRJ-001-P09.md)를 따른다.

### 독립 검토 우선순위

C-1은 REVIEW-003으로 해소했다. C-2 업무일 전역 잠금의 직렬화 및 C-3 거래마다 전체 원장 이력 합산은 P03/P07/P08의 필수 설계·성능 검토로 연결한다. 기존 안전 규칙을 임의 완화하지 않고 ADR 및 다중 세션 테스트로 대안을 검증한다. 지정 LOT 예약과 취소 등 승인 범위는 EX-008을 따른다.

G1~G4는 현재 통과로 표시하지 않는다. SQLite 통과만으로 운영 릴리스를 승인하지 않는다.

## 2026-12-18 · SQL 검증 구조 전환

[목표 설계 채택](../30-decisions/ADR-DEV-019-SQL-Verification.md) · [SV-01~05](PRJ-001-SQL-Verification-Plan.md) 구현 대기. 다음 작업은 SV-01 구간 계측과 회귀시험이다. P03-04-A는 실험 근거이며 현행 실시간 차단이 적용 중이다.

## 2026-12-18 · SV-01

SV-01 계측 구현 및 독립 검토 대기. PostgreSQL 구간별 건수가 기존 기준과 일치했다. [계측 결과](../50-results/PRJ-001-SV-01-result.md)

## 2026-12-18 · SV-02

검산 중복 제거(462→441건) 구현, 엔진 재조회 조사(출하는 유지 결정). SV-01은 PR 41로 병합. [결과](../50-results/PRJ-001-SV-02-result.md)

## 2026-12-18 · SV-03

변경분 대사 실험(app/labs/sql_verification, lab_ 객체만) 완료, 독립 검토 대기. 변경 포착 후보 a·b·c 비교, SV-T04 13건·SV-T05 12건·SV-T06 시나리오 재현, PostgreSQL 두 세션 판정, SV-04 사용자 질문 7건. 영구 표·엔진 변경 없음. [결과](../50-results/PRJ-001-SV-03-result.md)

## 2026-12-19 · SV-04 설계 초안

SV-03 질문 7건 "추천대로"를 받아 [ADR-DEV-022](../30-decisions/ADR-DEV-022-Delta-Reconciliation-Design.md) 초안과 SV 작업서 SV-04 절을 보강했다. 문서만 변경했고 영구 표·엔진·검산 대체·차단은 별도 승인 대기다.

## 2026-12-19 · P08, SV-05 및 프로젝트 관리

- [P08 검토](../70-review/chatgpt/PRJ-001-P08-Design-Review-001.md)는 수정 후 재검토 권고다. [SV-05](PRJ-001-SV-05-prompt.md)는 지시문까지 병합됐고 실측 결과는 미확인이다.
- [PM-01 현황판](../50-results/PRJ-001-PM-01-result.md)과 [PM-02 자동 게시](../50-results/PRJ-001-PM-02-result.md)를 확인했다. [PM-03 공통 절차](PRJ-001-PM-03.md)를 두 에이전트 지침에 연결했다.

## 2026-12-19 · PM-04 일일 보고

[위키](../wiki/index.md) 정기 집계를 30분 간격으로 변경했다. [PM-04](../50-results/PRJ-001-PM-04-result.md)는 매일 오전 8시 한국 시간으로 예약했다. 첫 수신은 미확인이다.

## 2026-12-19 · SV-04 기존 이력 직접 대사

[이력 직접 대사](../50-results/PRJ-001-SV-04-History-Reconciliation.md)로 방향을 변경했다. 사용자 결정에 따라 변경 대상 등록을 제외하고, 별도 선점 표 없이 단일 배치로 먼저 검토한다. 검증된 마감 경계 이후 사건과 원장을 다시 읽는다. 기존 3표·4표안은 비교 자료다. SQLite HIS-01~03을 확인했으며 PostgreSQL 마감 경합·할당과 통제키·조회 비용은 미검증이다. 영구 표와 엔진 변경은 없다.

## 이전안 · SV-04 공통 마감과 불일치 관리

[설계와 ERD](../25-model/PRJ-001-SV-04-Common-Close.md) · [12월 15~31일 시뮬레이션](../50-results/PRJ-001-SV-04-Common-Close-result.md). A7 업무 이력에서 직접 검산하고 마감자료를 과거 조회와 대사 기초로 공유한다. 별도 변경 명단·선점·검증용 기준점은 두지 않는다. SQLite CC-01~07 확인, PostgreSQL 경합·성능은 미검증이다. 두 표 신설과 업무일 표 확장은 제안이며 엔진·영구 DDL은 그대로다.
## 2026-12-19 · SV-05

PostgreSQL 측정과 감축 판단 자료 작성 완료, 독립 검토 대기(브랜치 `sv-05`, `app/labs/sql_verification/sv05/`, 엔진·DDL·기존 시험 불변). 출하 호출 SQL 49건은 데이터량과 무관하고 읽은 행·지연은 구획 이력 길이(집중 100만 행에서 STAGE_DRIFT SUM 한 문장이 호출당 149 ms, 트랜잭션의 86%)와 상품당 구획 수(가용량 뷰)에 반응했다. 반복 조회 17건과 R3는 지금 규모에서 1% 미만이다. STALE_SCOPE 반례 8경로 모두 거절·전체 롤백이고 경로마다 먼저 걸리는 방어가 다르다. 변경 키 1만 건 적체를 15.3초에 대사했다. 현재고 500만·일 수불 100만은 디스크 여유(2.9GB) 때문에 미실행이다. 영구 표·엔진 등록·검산 대체·차단·경로별 전환은 시작하지 않았다(선행 승인 필요, 질문 11건). 하네스에 `sv05`·`sv05_pg` 등록, `ruby bin/check.rb` 18단계 PASS. [결과](../50-results/PRJ-001-SV-05-result.md)

## 2026-12-19 · SV-04 일마감·월마감 분리

[분리 설계](../25-model/PRJ-001-SV-04-Daily-Monthly.md) · [SQLite 검증](../50-results/PRJ-001-SV-04-Daily-Monthly-result.md). 사용자 결정에 따라 STOCK_DAILY는 업무일·구획별 변동을 기록하고 STOCK_MONTHLY는 월별 전체 구획을 확정한다. 월 수불은 합산하고 잔량은 마지막 값을 이월한다. DM-01~04에서 일 7행과 월 4행을 확인했다. 영구 DDL과 엔진은 변경하지 않았다.

## 2026-12-19 · SV-04 일·월마감 설계 V1.1

[설계](../25-model/PRJ-001-SV-04-Daily-Monthly.md) · [PostgreSQL 결과·SQL](../50-results/PRJ-001-SV-04-Daily-Monthly-PG.md) · [인수 기준](../40-tasks/PRJ-001-SV-04-DM-Acceptance.md). 일마감은 순증감이 0인 거래와 할당·보류 변경도 저장한다. 월말은 무거래 구획까지 이월한다. 단일 세션 PG-DM-01~08에서 월중 신설·미검증일·소급 재생을 확인했다. 500만 구획 잔량 합계 조회만 측정했다. 두 세션 경합과 월 전체 적재는 미검증이며 영구 DDL·엔진 변경은 없다.

## 2026-12-19 · SV-06

이력 직접 대사와 공통 마감의 PostgreSQL 검증 작성 완료, 독립 검토 대기(브랜치 `sv-06`, `app/labs/sql_verification/sv06/`, 엔진·DDL·기존 시험 불변, [결과서](../50-results/PRJ-001-SV-06-result.md)). EX-007 매 단계 5종 대사 0건, 마감 모델 시험 10건, I1~I10 탐지 대조 통과, 변이 3종 모두 시험을 깸. 미마감 구간 재조회(50만 구획, 하루 100만 leg)는 1일 12.9초·3일 28.8초·7일 50.3초이며 구간이 아니라 전체 원장 크기에 반응했다. 합계 검산 대체안은 설계 초안과 lab 측정까지만. 차가운 읽기·500만 구획은 미실행. 전체 `check.rb`에서 xmin 지평 시험 2건(sv03_pg·sv05_pg)이 한 번 실패했고 단독 재실행은 통과했다(원인 미확정). 질문 7건과 별도 승인 항목은 결과서 13·14절.

## 2026-12-19 · 합계 검산 후속 설계(Q9)

[Balance-Delta-Design](../25-model/PRJ-001-Balance-Delta-Design.md) 초안 작성(브랜치 `sv-balance-design`, 문서만, 승인 전). 합계 검산 네 곳의 `SUM(on_hand_delta)`를 "STOCK_DAILY 기준점 + 이후 변화량"으로 바꾸는 안(B/B′/C)을 비교하고, 잃게 되는 기준일 이전 원장 편집(I1)의 호출 시점 거절을 독립 전수(G2) 등으로 메우는 방법을 SQL-11 형식으로 정리했다. 새 실험 없이 SV-05·SV-06 수치만 인용했고 500만 구획·콜드 읽기·STOCK_DAILY 자체 측정은 미실행이다. 질문 (a)~(h) 승인 대기.

## 2026-12-19 · 합계 검산 후속 설계 독립 검토 반영

[Balance-Delta-Design](../25-model/PRJ-001-Balance-Delta-Design.md) 정리(문서만). 안 C와 SV-04 일·월 분리 2절의 충돌, G1 칸 측정·추론 구분, PQ8 정합, 마감 지연 기준 승인 필요를 반영하고 (a)~(h)를 "추천대로" 확정(구현 승인 아님). 상태 draft 유지.

## 2026-12-20 · P09-04 설계 초안과 ADR-DEV-022 승인 전 정리

[P09-04 작업서 초안](PRJ-001-P09-04.md): 읽기 전용 GET 3개와 조회 화면 3개, 쓰기(반출·보류)는 역할 정의 뒤 P09-05. 구현은 승인 질문 Q1~Q8 확정 뒤. [ADR-DEV-022](../30-decisions/ADR-DEV-022-Delta-Reconciliation-Design.md)에 승인 전 정리 항목 10건 추가(draft 유지, 본문이 이전 4표 안과 최신 방향을 섞은 문제가 가장 큼). 문서만 변경.

## 2026-12-20 · P09-04 승인과 설계 확정

사용자가 [P09-04](PRJ-001-P09-04.md) Q1~Q8을 추천안대로 승인했다([ADR-DEV-023](../30-decisions/ADR-DEV-023-P09-04-Read-API-Screens.md)). [API 계약](../20-spec/PRJ-001-P09-04-API.md)(GET 3개·화면 3개)과 [시험표 IN04](PRJ-001-P09-04-tests.md)를 확정했고 작업서를 `ready`로 바꿨다. 구현은 1단계 PR(UI 스택 도입) → 2단계 PR(조회 API·화면) 순서이며 시작 전이다.


## 2026-12-20 · P09-04 1단계 UI 스택 도입

[결과서](../50-results/PRJ-001-P09-04-S1-result.md): IN04-S01~S06 통과(`app/wms` 233건, `bin/check.rb` PASS). 브랜치 `p09-04-ui-stack`. 다음은 2단계(조회 API·화면, 로그인 설계 메모 먼저).

## 2026-12-21 · P09-04 조회 API 3개

[결과서](../50-results/PRJ-001-P09-04-S2-api-result.md): IN04-01~33 통과(`app/wms` 296건, `bin/check.rb` PASS). 다음은 화면 3개·AG Grid.

## 2026-12-21 · P09-04 화면 3개와 AG Grid

[결과서](../50-results/PRJ-001-P09-04-S2-screens-result.md): IN04-U 자동 범위 통과(`app/wms` 324건, `bin/check.rb` PASS), 브라우저 수동 확인. P09-04 구현 범위 완료, 남은 것은 독립 검토와 PR.

## 2026-12-21 · P09-04 독립 검토

[검토 보고서](../70-review/claude/PRJ-001-P09-04-Design-Review-001.md)(기준 `c44188c`, 구현자 본인의 적대적 검토): Critical·High 0, Medium 3, Low 4, 정책 결정 1. 반례 [review_p09_04](../../app/labs/review_p09_04/README.md). 수정·이월·병합 순서는 사용자 결정 대기. 규모는 SQLite 신호이며 PostgreSQL은 P08.

## 2026-12-21 · P09-04 검토 지적 R-01·R-03·R-04 수정

로그인 제한 XFF 우회, 끈 로그인의 406 노출, 화면 캐시 헤더를 수정하고 시험 L12~L14·U11을 추가했다. 나머지 지적(R-02, R-05~R-07, DENIED 감사 정책)은 사용자 결정 대기.

## 2026-12-21 · P09-04 검토 마무리

R-06 수정, R-05 문서화, R-02(P10)·R-07·DENIED 감사 정책(P08) 이월 승인. 다음: `sv-balance-design` PR·병합, 이어 `p09-04-ui-stack`에 main 반영·PR.

## 2026-12-22 · 최종 진척현황

[보고서](../50-results/PRJ-001-Status-2026-12-22.md): main de8a752 `bin/check.rb` 22단계 PASS. 단계 상태 변경 없음(P09 일부, P10 미착수). 실무 사용은 P09-05 쓰기 API와 실행 화면 뒤에 가능하다.

## 2026-12-22 · MVP 착수 (ADR-DEV-024)

사용자 승인으로 [MVP S0~S5](PRJ-001-MVP.md)를 먼저 한다. P09 쓰기 경로는 화면 우선(M2)으로 진행하고 P08·SV는 보류한다. S0 시연 환경 완료([결과](../50-results/PRJ-001-MVP-S0-result.md)).

## 2026-12-23 · MVP S2~S5 구현

적치·출고·보류 화면과 브라우저 인수 시험을 추가했다([PR #105](https://github.com/smg10djr/PRJ-001/pull/105)). SQLite 23단계 PASS, EX-007 28표 78행 일치. 엔진 소스와 DDL은 그대로다. 로컬 PostgreSQL과 독립 검토(M4)는 남아 있다. [S5 결과](../50-results/PRJ-001-MVP-S5-result.md).

## 2026-12-25 · P08 보류 해제와 측정 설계 검토 반영

사용자가 ADR-DEV-024 M4의 P08 보류를 해제했다. H1~H3·M1~M4와 `DAY_CLOSE`를 문서에 반영했다. 합격선은 탐색 결과 뒤 본시험 전에 확정하고, SV-07 D-7은 일·월 수량 집계에 한정한다. PQ13은 24셀·약 90분으로 **재확인 대기**다. 독립 재검토 전이며 측정 코드·데이터 생성·부하 실행은 없다. [측정 설계](../20-spec/PRJ-001-P08-Performance.md) · [작업서](../40-tasks/PRJ-001-P08.md) · [PF 계획](../40-tasks/PRJ-001-P08-tests.md)

2026-12-25 사용자 결정: 대용량 테스트는 지금 하지 않는다. 개발이 전부 완료되고 일반 테스트를 마친 뒤에 실시한다. 범위는 탐색 측정을 포함한 P08의 모든 부하·대량 데이터 시험(S0·S1·S2, PF-07 이력 깊이 포함)이다. 그때까지 G3는 **미검증**이다.

## 2026-12-25 · P08 남은 결정 보류

2026-12-25 사용자 결정: PQ13, J-1~J-3, 디스크 공간 결정은 보류한다. 대용량 테스트를 시작할 때 정한다. PQ13 상태는 "재확인 대기"에서 "보류"로 바꿨고 과거 승인 기록은 고치지 않았다. 측정과 부하는 실행하지 않았다. [측정 설계](../20-spec/PRJ-001-P08-Performance.md)

## 2026-12-26 · P09-05 설계 초안

[계약](../20-spec/PRJ-001-P09-05-API.md) · [작업서](PRJ-001-P09-05.md) · [시험표](PRJ-001-P09-05-tests.md). 적치·출고·보류 쓰기 API 11개의 설계다. 구현·시험 없음, Q1~Q8 승인 대기. 단계 상태 변경 없음(P09 일부).

## 2026-12-26 · P09-05 중단

Q1~Q8 승인 뒤 번호 노출 재현에서 Q4 전제와 다른 결과가 나와 API 구현 전에 멈췄다. [결과](../50-results/PRJ-001-P09-05-result.md). 단계 상태 변경 없음(P09 일부).

## 2026-12-26 · P09-05 구현

A안 승인 뒤 적치·출고·보류 쓰기 API 11개를 구현·시험했다(SQLite, user 모드 시험 검증기). PostgreSQL·동시 호출·실행 서버는 미검증이다. [결과](../50-results/PRJ-001-P09-05-result.md). 단계 상태 변경 없음(P09 일부).
