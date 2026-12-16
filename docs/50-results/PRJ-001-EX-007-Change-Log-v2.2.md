---
project: PRJ-001
id: PRJ-001-EX-007
status: study-answer
version: "2.2"
engine: A8-v2.5
---
# EX-007 V2.2 · 단계별 변경 데이터 정답

실습지의 각 단계에 대응한다. ID는 학습용 기호. 신규/기존 row 변경을 구분하며, 비수량 필수 속성(시각, 해시 등)은 생략한다. CMD는 COMMAND_RECEIPT, E는 WORK_EVENT, X는 STOCK_COMMITMENT_TXN. 전표 상태 캐시, 취소 및 정정은 승인 전 후보로 유지한다. I/U 목록은 실제 Oracle 실행 순서가 아니라 논리적인 동일 커밋 변경 목록이다. 초기 기준정보와 S1/S2/S3, K 제어행은 사전 생성한다.

## 01. 반입예정 100
- INSERT: INBOUND_ORDER IB1, INBOUND_LINE IL1(예정 100)
- UPDATE / 계산 상태: -
- 신규 가용(실행 직후): 0

## 02. 실물 도착 100
- INSERT: ARRIVAL AR1, ARRIVAL_LINE AL1(100), CUSTODY_MOVEMENT M1(+100 실물)
- UPDATE / 계산 상태: 미인수 실물 계산 0 → 100
- 신규 가용(실행 직후): 0

## 03. 검수 정상90/불량10
- INSERT: INSPECTION I1(합격 90, 불합격 10)
- UPDATE / 계산 상태: 확정재고 변경 없음
- 신규 가용(실행 직후): 0

## 04. 반입확정 90
- INSERT: COMMAND_RECEIPT CMD04, WORK_EVENT E01, STOCK_LEDGER(E01,1,S1,+90), RECEIPT RC1, RECEIPT_LINE RL1(90), CUSTODY_MOVEMENT M2(인수전환 90)
- UPDATE / 계산 상태: STOCK_SLICE S1 보유 0 → 90; 미인수 100 → 10(계산값); CMD04 결과 저장
- 신규 가용(실행 직후): 0

## 05. 불량 반송 10
- INSERT: CUSTODY_MOVEMENT M3(미인수 반송 10)
- UPDATE / 계산 상태: 미인수 10 → 0(계산값); S1 보유 90 유지
- 신규 가용(실행 직후): 0

## 06. 적치지시 90
- INSERT: WAREHOUSE_TASK TP1, WAREHOUSE_TASK_LINE TL1(요청90, 완료0)
- UPDATE / 계산 상태: -
- 신규 가용(실행 직후): 0

## 07. 1차 적치 60
- INSERT: CMD07, E02, STOCK_LEDGER(E02,1,S1,-60), (E02,2,S2,+60)
- UPDATE / 계산 상태: STOCK_SLICE S1 90→30, S2 0→60; TL1 완료 0→60, IN_PROGRESS; CMD07 결과
- 신규 가용(실행 직후): 60

## 08. 2차 적치 30
- INSERT: CMD08, E03, STOCK_LEDGER(E03,1,S1,-30), (E03,2,S2,+30)
- UPDATE / 계산 상태: STOCK_SLICE S1 30→0, S2 60→90; TL1 완료 60→90 및 TP1/TL1 DONE; CMD08 결과
- 신규 가용(실행 직후): 90

## 09. 반출지시 80
- INSERT: OUTBOUND_ORDER OB1, OUTBOUND_LINE OL1(요청80, 취소0)
- UPDATE / 계산 상태: -
- 신규 가용(실행 직후): 90

## 10. 예약 80
- INSERT: CMD10, E08(RESERVE), STOCK_COMMITMENT C0(미할당80), STOCK_COMMITMENT_TXN X01(E08,C0,+80)
- UPDATE / 계산 상태: STOCK_AVAIL_CTRL U 0→80; CMD10 결과
- 신규 가용(실행 직후): 10

## 11. 할당 80
- INSERT: CMD11, E09(ALLOCATE), STOCK_COMMITMENT C1(S2,ALLOCATED,80), STOCK_COMMITMENT_TXN X02(E09,C0,-80), X03(E09,C1,+80)
- UPDATE / 계산 상태: C0 80→0; S2 할당0→80; U80→0; CMD11 결과
- 신규 가용(실행 직후): 10

## 12. 피킹지시 80
- INSERT: WAREHOUSE_TASK TK1, WAREHOUSE_TASK_LINE TL2(요청80, 완료0)
- UPDATE / 계산 상태: -
- 신규 가용(실행 직후): 10

## 13. 1차 피킹 50
- INSERT: CMD13, E04, STOCK_LEDGER(E04,1,S2,C1,-50), (E04,2,S3,C2,+50), STOCK_COMMITMENT C2(S3,PICKED,50), STOCK_COMMITMENT_TXN X04(C1,-50), X05(C2,+50)
- UPDATE / 계산 상태: S2 보유90→40/할당80→30; S3 보유0→50/할당0→50; C1 80→30; TL2 완료0→50; TK1/TL2 IN_PROGRESS; CMD13 결과
- 신규 가용(실행 직후): 10

## 14. 검수 합격 50
- INSERT: OUTBOUND_CHECK Q1(C2,합격50,불합격0)
- UPDATE / 계산 상태: -
- 신규 가용(실행 직후): 10

## 15. 1차 반출 30
- INSERT: CMD15, E05, SHIPMENT SH1(OB1), SHIPMENT_LINE(SH1,1,OL1,C2,S3,30), SHIP_CHECK_USE(SH1,1,Q1,30), STOCK_LEDGER(E05,1,S3,C2,-30), STOCK_COMMITMENT_TXN X06(C2,-30)
- UPDATE / 계산 상태: S3 보유50→20/할당50→20; C2 50→20; Q1 미사용50→20(계산값); OB1 부분반출(상태 후보); CMD15 결과
- 신규 가용(실행 직후): 10

## 16. 보류 5
- INSERT: CMD16, STOCK_HOLD H1(S2,5), E10(HOLD,H1,+5)
- UPDATE / 계산 상태: CMD16 결과; 활성보류0→5(계산값); 보유/확보 불변
- 신규 가용(실행 직후): 5

## 17. 2차 피킹 30
- INSERT: CMD17, E06, STOCK_LEDGER(E06,1,S2,C1,-30), (E06,2,S3,C2,+30), STOCK_COMMITMENT_TXN X07(C1,-30), X08(C2,+30)
- UPDATE / 계산 상태: S2 보유40→10/할당30→0; S3 보유20→50/할당20→50; C1 30→0, C2 20→50; TL2 완료50→80 및 TK1/TL2 DONE; CMD17 결과
- 신규 가용(실행 직후): 5

## 18. 검수 합격 30
- INSERT: OUTBOUND_CHECK Q2(C2,합격30,불합격0)
- UPDATE / 계산 상태: Q1 미사용20 유지; 신규 판정30
- 신규 가용(실행 직후): 5

## 19. 2차 반출 50
- INSERT: CMD19, E07, SHIPMENT SH2(OB1), SHIPMENT_LINE(SH2,1,OL1,C2,S3,50), SHIP_CHECK_USE(SH2,1,Q1,20), (SH2,1,Q2,30), STOCK_LEDGER(E07,1,S3,C2,-50), STOCK_COMMITMENT_TXN X09(C2,-50)
- UPDATE / 계산 상태: S3 보유50→0/할당50→0; C2 50→0; Q1/Q2 미사용20/30→0/0(계산값); OB1 처리완료(상태 후보); CMD19 결과
- 신규 가용(실행 직후): 5

## 20. 보류 해제 5
- INSERT: CMD20, E11(RELEASE_HOLD,H1,-5)
- UPDATE / 계산 상태: STOCK_HOLD H1 RELEASED_AT 입력(명령은 E11에서 추적); HOLD_QTY=5 유지, 활성량5→0(계산값); CMD20 결과
- 신규 가용(실행 직후): 10

## 자동 산술 검산
20단계 모두 보유량·점유·원장·확보이력 및 주문 한도 검사 통과. 최종 S1/S2/S3 보유 0/10/0, C0/C1/C2 0/0/0, 출고 80, 활성보류 0, 가용 10. 사건 11, 원장 11, 확보이력 9, 명령 11.
상세 정답: [[PRJ-001-EX-007-Full-Data-Simulation-v2.2]]. E08/E09/E10/E11은 원장 0행. 확보이력의 명령 FK 제거, EVENT_ID 필수 및 SEQ_NO 이벤트 단위. Oracle 19c의 SQL 실행, FK 실제 동작, 동시성 및 성능 검증은 하지 않았다.

V2.5: 작업상세 상품, 사건 원천시스템, 보류 등록·해제 명령 FK, 확보이력 유형 제거. 수량 및 행 수 불변. SOURCE_KEY 전역 정규 키.
