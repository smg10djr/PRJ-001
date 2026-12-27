---
status: draft
version: "1.0"
---
# 결정 대장

## 승인된 결정

|일자|결정|적용 범위|
|---|---|---|
|2026-12-14|[[ADR-002]] · [[INBOUND-ERD-v1.2]]|반입 논리 모델과 수량 통제 원칙. [[REQ-002]]에 반영|
|2026-12-16|[[ADR-DEV-003-WMS-Policies]]|POL-01~10 승인. 반입확정 1:N 및 전표 단위 원자성 포함. [[PRJ-001-EX-008]]과 연결|
|2026-12-17|[[ADR-DEV-004-SQLite-Indexes]]|부분 인덱스 3개 승인 및 적용, 후보 트리거 28개 기각|
|2026-12-17|[[ADR-DEV-005-Quantity-Rounding]]|SQLite 소수 수량 반올림 비교 채택, 입력 정수 12자리 상한|
|2026-12-17|[[ADR-DEV-006-SQLite-Cancellation]]|신규 SQLite 실습 DB의 취소 수량 CHECK 두 비교식을 소수 3자리 기준으로 변경|
|2026-12-17|[[ADR-DEV-007-Outbound-Exceptions]]|반출 예외 5건 C·B·C·C·C 승인. 물리 DB 변경은 별도 결정|
|2026-12-17|[[ADR-DEV-008-Count-Out-Of-Range]]|허용 범위 밖 실사 결과는 현행대로 거절 (P06-R01)|
|2026-12-17|[[ADR-DEV-009-Count-And-Missing]]|P06-R02 B안 실사 구획 적치 차단, R04 C안 감모 증빙 검증 승인|
|2026-12-17|[[ADR-DEV-010-Count-Evidence]]|실사 증빙 내부 저장·SQLite 적용·WMS 권한·공통 번호·분할 금지 승인. SQLite 저장·소비 부분 구현|
|2026-12-17|[[ADR-DEV-011-Count-Required]]|통합 ERD 29개, AUTH-01 설계 착수, SHORTAGE_COUNT·MISSING 저장 증빙 필수화 및 정상 시험 적용 승인|
|2026-12-17|[[ADR-DEV-014-AUTH-04]]|권한 구현 D6~D15 전부 승인: 권한 3표 SQLite 구현, AUTH_AUDIT.DOC_REQUEST_ID, COUNT_EVIDENCE.APPROVED_GRANT_ID, ExecutionPolicy, 트리거 미채택, 중지 시 전체 회수, 예약 회수 제외, 전환 후 미확인 재전송 차단, 외부 인증 구조, 최초 관리자 단회 등록|
|2026-12-17|[[ADR-DEV-015-AUTH-04]]|AUTH-04 후속 D16~D21 승인: 실제 DDL 검사, ACCOUNT_ADMIN·USER_ADMIN 분리, 권한 거절만 DENIED, 증빙 거절 감사, user 모드 SOURCE_CONFLICT, 클라이언트 request_key|
|2026-12-17|[[ADR-DEV-016-Evidence-Source-Scope]]|증빙 원천 (issuer, source_ref) 전역 유일 현행 유지(A안). 범위 간 "사용 중" 신호 수용, B~D 기각|
|2026-12-18|[[ADR-DEV-017-P09-03-Evidence-API]]|P09-03 증빙 HTTP API·감사 조회 Q1~Q12 추천안 승인: 쌍별 감사 조회, legacy 닫음, 쌍 밖·없는 대상 404, 승인·취소 컨트롤러 재현, 목록 조회 제외|
|2026-12-18|[[ADR-DEV-021-Stale-Scope-Recheck]]|(승인) 잠금 전 범위 읽기와 잠금 뒤 STALE_SCOPE 재확인을 의도된 설계로 유지, 반복 조회 17건(STALE_SCOPE 12, 보류·해제 5) 감축은 SV-05 뒤 그룹별 판단, 원천 행 선잠금은 교착 위험으로 기각|
|2026-12-19|[[ADR-DEV-022-Delta-Reconciliation-Design]]|(초안, 방향만 사용자 "추천대로") 변경분 대사: 엔진 트랜잭션 안 변경 등록, 최소 4표, 번호순 100키·5분 만료·5회 STUCK, 마감일 기준점, 15분/30분 시작값, 검산 유지·복귀 조건, 차단은 SV-05 뒤. 영구 표·엔진 변경·검산 대체·차단은 별도 승인|
|2026-12-20|[[ADR-DEV-023-P09-04-Read-API-Screens]]|P09-04 조회 API 3개·화면 3개 Q1~Q8 추천안 승인|
|2026-12-22|[[ADR-DEV-024-MVP-Scope]]|브라우저 MVP: M1 시연 업무일 환경변수, M2 화면 우선(서비스 직접 호출), M3 역할 3묶음(시드), M4 MVP까지 P08·SV·AUTO·REF 보류|
|2026-12-22|[[ADR-DEV-025-LLM-Proposal]]|LLM 제안 표 1개, 기동별 인스턴스 식별, 자격 종류 구분, 시연 검증기, 제안 전용 정책의 1회 소비. DDL 1개 적용과 LLM-01 구현 승인|
|2026-12-23|[[ADR-DEV-026-Business-Day]]|업무일 열기·마감: 마감할 때 넘어감, 남은 작업은 알리고 허용, 새 역할 `DAY_MANAGER`. 024 M1의 환경변수를 대체|
|2026-12-25|[[ADR-DEV-024-MVP-Scope]] 갱신|M4 중 P08 보류 해제(탐색 측정 준비). 합격선은 탐색 결과 뒤 본시험 전 확정. SV-07 D-7은 일·월 수량 집계에 한정([[ADR-DEV-026-Business-Day]]). 2026-12-25 사용자 결정: 대용량 테스트는 지금 하지 않는다. 개발이 전부 완료되고 일반 테스트를 마친 뒤에 실시한다.|
|2026-12-23|[[ADR-DEV-027-Exception-Screen]]|예외 업무 화면: 부족·실사·되돌림·주문 취소 네 업무 전체, 실사 승인과 주문 취소는 관리자만(`ORDER_CANCELLER` 신규)|
|2026-12-24|[[ADR-DEV-028-Count-Beyond-Shortage]]|신고한 부족보다 더 모자란 실사는 관리자 승인 뒤 실제 수량으로 정정. 008의 하한을 대체|
|2026-12-24|[[ADR-DEV-029-Admin-Recovery]]|전역 관리자 2명 이상 유지, 마지막 한 명은 중지 불가, 모두 못 쓰면 서버 명령으로 복구하고 감사 기록|
|2026-12-24|[[ADR-DEV-030-Check-Disposal]]|검수 불합격의 정상·파손·오피킹은 관리자 한 명이 처분하고 승인으로 기록, 분실만 실사와 다른 사람의 승인|
|2026-12-26|[[ADR-DEV-031-P09-05-Write-API]]|P09-05 쓰기 API Q1~Q8 추천안 A 승인. Q4 전제 일부가 재현에서 달라 A안 추가 승인(피킹지시 409 가림)|
|2026-12-27|[[ADR-DEV-034-Master-Data]]|기준정보를 화면에서 등록·수정·사용중지, 상품·거래처·위치에 열 6개와 유일 인덱스 4개, 새 역할 `MASTER_MANAGER`|

## 반입 운영 정책 · 미결

|항목|추가로 정할 내용|
|---|---|
|예외 인수|무예정·오배송·대체품 승인권자와 증빙, 미식별 상품 접수 조건, 원래 예정의 이행량|
|실사|소유권 이전 시점, 격리장 실사 책임, 보유 전환 기준|
|수량|초과 허용률, 잔량 자동 부분 확정, 잔량 종결 사유|
|승인 단위|복수 예정의 일괄 승인 허용 여부, 문서번호 발번 범위|
|검수|면제 대상과 사유, 재검 물량 식별 방법|

## 구현 및 기타 설계 · 검토 중

현재 범위는 [[00-Development-Guide]] 및 [[ADR-DEV-003-WMS-Policies]], [[ADR-DEV-007-Outbound-Exceptions]], [[ADR-DEV-008-Count-Out-Of-Range]](하한은 [[ADR-DEV-028-Count-Beyond-Shortage]]), [[ADR-DEV-009-Count-And-Missing]]을 따른다. 아래 항목은 계속 검토한다. [[Independent-review]]와 [[PRJ-001-Architecture-Counterreview]]를 함께 읽는다.

|쟁점|판단 기준|연결|
|---|---|---|
|구획 식별|초기 STOCK_IDENTITY와 V1.1 구획 키를 비교한다. LOT 없는 동일 구획 동시 생성 시 하나만 남는지 확인한다.|[[STOCK_SLICE]]|
|예약|구획 할당과 센터 예약을 구분한다. 기존 RESERVED_QTY를 ALLOCATED_QTY로 단순 치환하지 않는다.|[[REQ-003]]|
|보류|1~30번, 11~40번 보류 시 합집합은 40개다. 수량만 기록하면 겹침을 복구할 수 없다.|[[REQ-006]]|
|대용량 집계|희소 행이 없는 경우 무변동과 미집계를 구분한다.|[[Scale]]|
|업무일|센터 시간대와 일 경계를 정한 뒤 원장과 마감 대상에 동일하게 적용한다.|[[REQ-008]]|

## 결정 기록 복사 양식

- ADR 번호 / 관련 요구 / 상태
- 검토한 대안과 실패 사례
- 채택안과 제외 범위
- 승인자 / 날짜 / 변경 근거
- 바뀌는 테스트와 이전 결정을 대체하는 문서

[[00-Start|홈]]
