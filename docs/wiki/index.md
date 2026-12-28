# PRJ-001 지식 지도

[창고·화주별 입고, 실사 대기, 출고 집계](../50-results/PRJ-001-WMS-REPORT-01.md) · 업무 엔진의 조회 기능과 검증 결과

## 프로젝트 종합 현황판

**[AI 개발 오케스트레이터 안내](아키텍처/AI개발오케스트레이터.md)** · [PRJ-002 최신 위키 · 접근 권한 필요](https://github.com/smg10djr/PRJ-002/blob/main/docs/wiki/index.md)

[GitHub가 처음이라면 · 현황판과 일일 보고의 개발 과정 보기](아키텍처/GitHub-PM-01-04.md)

**MVP S0~S5를 구현했고 M4 독립 검토를 마쳤습니다(지적 R2~R6 수정 반영, R1은 알려진 제한, [검토 001](../70-review/chatgpt/PRJ-001-MVP-M4-Review-001.md)). P08·SV·AUTO·REF는 MVP까지 보류합니다([ADR-DEV-024](../30-decisions/ADR-DEV-024-MVP-Scope.md)).**  [![main CI](https://github.com/smg10djr/PRJ-001/actions/workflows/check.yml/badge.svg?branch=main&event=push)](https://github.com/smg10djr/PRJ-001/actions/workflows/check.yml?query=branch%3Amain)

**[최종 진척현황 2026-12-22](프로젝트관리/개발현황.md#최종-진척현황-2026-12-22)** · 엔진은 반입~반출 SQLite 동작, `bin/check.rb` 22단계 PASS. 실무 사용 불가·시연만 가능, 반출 쪽 API·실행 화면 필요 · [전체 보고서·개발 계획·테스트 시나리오](../50-results/PRJ-001-Status-2026-12-22.md)

[단계별 현황과 담당 업무](프로젝트관리/개발현황.md) · [승인할 사항](프로젝트관리/미결사항.md) · [로드맵](프로젝트관리/로드맵.md) · [열린 PR](https://github.com/smg10djr/PRJ-001/pulls) · [최근 커밋](https://github.com/smg10djr/PRJ-001/commits/main/)

<!-- PM-02 START -->
### GitHub 자동 집계

**main CI 성공** [#423](https://github.com/smg10djr/PRJ-001/actions/runs/52258977060) · [8c7f5c8](https://github.com/smg10djr/PRJ-001/commit/8c7f5c8cc09e2a57aac1559b843f07459973e715) · 총 1,323건 (실패 0, 오류 0, 개별 시험 생략 1)

SQLite 성공 1,237건 · PostgreSQL 16 성공 86건

- [열린 PR 5건](https://github.com/smg10djr/PRJ-001/pulls) · [#54](https://github.com/smg10djr/PRJ-001/pull/54) docs(SV-07)  독립 설계 검토 001 · [#59](https://github.com/smg10djr/PRJ-001/pull/59) docs(SV-07)  V1.1 PostgreSQL 19 재검증 (Review-002) · [#60](https://github.com/smg10djr/PRJ-001/pull/60) docs(AUTO)  PRJ-002 분리 및 D-01~D-07 승인 기록
- 최근 병합 (최근 갱신 100건 기준) · [#113](https://github.com/smg10djr/PRJ-001/pull/113) DAY-01 업무일 열기·마감과 상품·화주·위치 조회 · [#111](https://github.com/smg10djr/PRJ-001/pull/111) 역할이 없는 화주의 번호를 없는 번호와 똑같이 응답
- main 변경 · [8c7f5c8](https://github.com/smg10djr/PRJ-001/commit/8c7f5c8cc09e2a57aac1559b843f07459973e715) Merge pull request  150 from smg10djr feature ont-07-erpne · [b12776d](https://github.com/smg10djr/PRJ-001/commit/b12776d0c27737b625a15cf287b79061590b1af6) Merge pull request  149 from smg10djr feature ont-06-wms-m

<!-- PM-02 END -->

**갱신 시각** · main CI 종료 후와 매시 23분·53분에 확인합니다. [PM-04 일일 보고](../50-results/PRJ-001-PM-04-result.md)는 매일 오전 8시(한국 시간)에 제공됩니다.

실행 건수는 두 DB의 수치가 있는 시험 합계입니다. EX-007·불변식 단계와 생략한 스위트는 제외합니다. [집계 기준](../50-results/PRJ-001-PM-02-result.md) · [갱신 이력](https://github.com/smg10djr/PRJ-001/actions/workflows/pm02.yml)

### 업무별 판단과 다음 작업

[과제별 종료 기록](프로젝트관리/개발현황.md#과제별-종료-기록) · [PM-03 공통 종료 절차](../40-tasks/PRJ-001-PM-03.md)

| 과제 | 확인한 상태 | 다음 확인 사항 |
|---|---|---|
| [MVP 브라우저 시연](../40-tasks/PRJ-001-MVP.md) | 🟢 S0~S5 구현 · [인수 시험](../50-results/PRJ-001-MVP-S5-result.md) 28표 78행 일치 · [실행 안내](../40-tasks/PRJ-001-MVP-Demo-Guide.md) | [M4 검토](../70-review/chatgpt/PRJ-001-MVP-M4-Review-001.md) 반영(FIX-02, PR #107 병합) · [재검토·시험 보강](../50-results/PRJ-001-MVP-LIM-01-result.md) · [결과 형식 통일](../50-results/PRJ-001-MVP-UNIFY-01-result.md) · [화면 불편 수정](../50-results/PRJ-001-MVP-UX-01-result.md) |
| [P08 대용량 설계](https://github.com/smg10djr/PRJ-001/pull/40) | 🟠 수정 후 재검토 | [우선 3건과 보완 4건](../70-review/chatgpt/PRJ-001-P08-Design-Review-001.md) 반영 여부 |
| [SV-05 SQL 성능](../40-tasks/PRJ-001-SV-05-prompt.md) | 🟡 지시문 병합 | PostgreSQL 출하 시간과 오류 탐지 결과 |
| [SV-04 일·월마감 V1.1](../25-model/PRJ-001-SV-04-Daily-Monthly.md) | 🟡 [SV-06 분리형 추가 검증](../50-results/PRJ-001-SV-06-DM-Additional.md) · [SV-06-DM 보완 검증](../50-results/PRJ-001-SV-06-DM-R1.md) · 업무 통합 전 | [경합·복구·성능 인수 기준](../40-tasks/PRJ-001-SV-04-DM-Acceptance.md) |
| [SV-07 V1.1](../25-model/PRJ-001-SV-07.md) | D-1~D-8 채택 · [개정 결과](../50-results/PRJ-001-SV-07-R1-result.md) | [PG19 재검증](../40-tasks/PRJ-001-SV-07.md) |
| [P09-03 실사 증빙](https://github.com/smg10djr/PRJ-001/pull/22) | 🟢 구현 병합 | 증빙 목록 조회와 화면 연결 범위 |

**성능 목표** 현재고 500만 구획 · 일 신규 통합원장 100만 행 이상(예약·할당 포함). 물리 수불은 별도 집계합니다. 목표 규모의 통과 기록은 아직 없습니다.

2026-12-25 사용자 결정: 대용량 테스트는 지금 하지 않는다. 개발이 전부 완료되고 일반 테스트를 마친 뒤에 실시한다.

업무별 판단 표는 2026-12-19 [main 348a9e2](https://github.com/smg10djr/PRJ-001/commit/348a9e274c0790938014ce5ce3efb56252a21411) 기준입니다. 배지와 [Actions](https://github.com/smg10djr/PRJ-001/actions)는 GitHub에서 갱신됩니다. [기준 이후 변경 보기](https://github.com/smg10djr/PRJ-001/compare/348a9e274c0790938014ce5ce3efb56252a21411...main)

---

[운영지침](운영지침.md) · [변경 기록](log.md) · [원본 문서 입구](../00-Start.md) · [문서 조사 결과](../50-results/PRJ-001-WIKI-01-result.md)

처음에는 프로젝트개요를, 작업을 이어갈 때는 [개발현황](프로젝트관리/개발현황.md)을 연다. 각 페이지 아래에서 근거와 이웃 주제로 이동한다.

## 시작

- [AI 개발 오케스트레이터](아키텍처/AI개발오케스트레이터.md) — PRJ-002 최신 문서 연결과 PRJ-001 초기 검증 기록

- [프로젝트개요](프로젝트개요.md) — 기본 WMS의 목표와 설계 기준선

## 업무

**REF-006 · ERPNext와 PRJ-001 반출 비교** · [화면 답변](../50-results/PRJ-001-REF-006-Summary.md) · [상세 보고서와 재현 코드](../50-results/PRJ-001-REF-006-result.md)

**REF-005 · ERPNext와 PRJ-001 반입 비교** · [화면 답변](../50-results/PRJ-001-REF-005-Summary.md) · [상세 보고서와 재현 코드](../50-results/PRJ-001-REF-005-result.md)

**EX-007 데이터 변화** · [반입과 적치](업무/반입.md#ex-007-데이터-변화) · [반출과 보류](업무/반출.md#ex-007-데이터-변화) · [전체 21개 시점](업무/재고관리.md#ex-007-데이터-변화) · [수불원장](데이터모델/재고수불원장.md#ex-007-데이터-변화)

| 업무 | 주요 판단 | 바로 보는 원본 |
|---|---|---|
| [반입](업무/반입.md) | 예정·도착·검수·분할 인수·적치 | [승인 ERD](../25-model/INBOUND-ERD-v1.2.md) · [인수 한도](../20-spec/REQ-002.md) |
| [반출](업무/반출.md) | 예약·피킹 부족·검수·불합격 처분·취소 | [반출 예외](../30-decisions/ADR-DEV-007-Outbound-Exceptions.md) · [불합격 처분](../30-decisions/ADR-DEV-030-Check-Disposal.md) |
| [재고관리](업무/재고관리.md) | 보유·가용량·마감·정정 | [업무 정책 10건](../30-decisions/ADR-DEV-003-WMS-Policies.md) |
| [재고실사](업무/재고실사.md) | 실사 허용 범위·감모·증빙 소비 | [증빙 정책](../30-decisions/ADR-DEV-010-Count-Evidence.md) |
| [권한관리](업무/권한관리.md) | 등록·승인·취소·감사 역할과 그룹별 시스템관리 | [권한 정책](../30-decisions/ADR-DEV-013-AUTH-Policy.md) · [관리 화면](../40-tasks/PRJ-001-SYS-01.md) |

## 데이터모델

**ERPNext 비교 REF-007~016** · [10개 과제별 요약과 상세 보고서](아키텍처/ERPNext비교.md) · [개선 순서](../50-results/PRJ-001-REF-016-result.md) · [재현 코드](../50-results/PRJ-001-REF-007-016-checks.md)

- [REF-004 · 현재고와 재고수불원장 심층 비교](../50-results/PRJ-001-REF-004-result.md) · [화면 답변 원문](../50-results/PRJ-001-REF-004-Summary.md) — EX-007 수량 복원, 누락 검출과 대용량 조회 실험

- [REF-003 · 상품·창고·화주·보관위치·LOT 비교](../50-results/PRJ-001-REF-003-result.md) — 다화주 할당과 가용량 SQLite 시험 12건

- [ERPNext 재고 ERD · REF-002](../25-model/REF-002/PRJ-001-REF-002-ERD.md) — [완료 보고서](../50-results/PRJ-001-REF-002-Summary.md) · [DocType 72개](../25-model/REF-002/catalog.md) · [관계 669개](../25-model/REF-002/relations.csv)

[통합 ERD · 37표](../25-model/PRJ-001-Physical-ERD-21021bd.md) · [EX-007 테이블 37개 해설과 단계별 변경 130건](../50-results/PRJ-001-EX-007-Row-Trace.md)

- [재고구획](데이터모델/재고구획.md) — STOCK_SLICE 한 행이 나타내는 재고
- [재고수불원장](데이터모델/재고수불원장.md) — STOCK_LEDGER에서 실물과 확보량의 변화 읽기
- [재고예약](데이터모델/재고예약.md) — STOCK_COMMITMENT 단계와 미할당 잔량
- [업무이벤트](데이터모델/업무이벤트.md) — 명령·사건·원장 행을 구분하는 기준

## 아키텍처

- [WMS 공통 디자인](../20-spec/디자인.md) — 화면 유형별 배치, 공통 컴포넌트, 테두리와 테마, 완료 전 확인 항목

- [AI 개발 오케스트레이터](아키텍처/AI개발오케스트레이터.md) — [AUTO-03B 개인 구독 전용 설정](../../labs/auto03b_subscription/README.md) · [AUTO-03A 작업 선점](../50-results/PRJ-001-AUTO-03A-Lease.md) · [PostgreSQL ENUM](../50-results/PRJ-001-AUTO-ENUM.md)

- [GitHub 입문과 PM-01~04 아키텍처](아키텍처/GitHub-PM-01-04.md) — Spring Batch와 비교한 자동 시험, 위키 집계, 일일 보고의 구성과 코드

- [ERPNext와 PRJ-001 비교](아키텍처/ERPNext비교.md) — 현재고·원장·예약 ERD와 EX-007 검증 계획 (REF-001~016)

- [화면 개발 표준](../30-decisions/ADR-DEV-020-UI-Stack.md) — Rails 8, Hotwire, daisyUI, ViewComponent, AG Grid Community

- [시나리오엔진](아키텍처/시나리오엔진.md) — 업무 흐름, [시나리오 조회 화면](../50-results/PRJ-001-SCN-01-result.md)·[남은 실행 화면 7개](../50-results/PRJ-001-SCN-02-result.md), [SV-01 SQL 구간 실측](../50-results/PRJ-001-SV-01-result.md)·[SV-02 검산 중복 제거](../50-results/PRJ-001-SV-02-result.md)·[SV-03 변경분 대사 실험](../50-results/PRJ-001-SV-03-result.md)과 실시간·변경분·전수 검증 구조 [합계 검산 후속 설계(기준점+변화량, 초안)](../25-model/PRJ-001-Balance-Delta-Design.md)는 SV-05 Q9의 후속으로 STAGE_DRIFT 계열 합계를 기준점 이후 변화량으로 바꾸는 안과 기준일 이전 편집 탐지 대책, 질문 (a)~(h)를 정리했다(승인 전).
- [트랜잭션](아키텍처/트랜잭션.md) — 실패 시 되돌릴 범위와 재처리
- [동시성제어](아키텍처/동시성제어.md) — SQLite에서 확인한 범위와 PostgreSQL 경합 과제
- [인증권한](아키텍처/인증권한.md) — Rails 인증부터 엔진 재전송 검증까지

## 프로젝트관리

- [PM-01~03 운영 기록](../50-results/PRJ-001-PM-03-result.md) — 현황판 구축, 자동 집계 검증, 작업 종료 기준

- [프로젝트 종합 현황판](#프로젝트-종합-현황판) — 우선 작업과 승인 대기, CI 확인

- [개발현황](프로젝트관리/개발현황.md) — 승인·구현·검증을 브랜치별로 확인, [최종 진척현황 2026-12-22](../50-results/PRJ-001-Status-2026-12-22.md)
- [로드맵](프로젝트관리/로드맵.md) — 검증 순서, SQL 전환 계획과 확장 시점
- [미결사항](프로젝트관리/미결사항.md) — 결정이 필요한 항목과 증적이 필요한 항목
- [시험 방법](프로젝트관리/테스트방법.md) — 반입부터 반출까지 확인하는 명령과 해석의 한계
- [지시문 모음](../40-tasks/PRJ-001-Prompt-Index.md) — 로컬 Claude Code에 전달한 작업 지시 원문과 결과(작업서가 아닌 기록)

- [확정 문서 찾아보기](프로젝트관리/확정문서.md) — 승인 원본과 적용 범위, 후속 결정 관계
