# 반출 설계 변경 기록 · 2026-12-15
[[PRJ-001-Outbound-v1.3]] · [[REQ-003-v1.3]]

근거 문서는 PRJ-001 반출 데이터 모델 독립 검토다. P1~P5를 다음 보완과 함께 채택했다.

- 피킹은 ALLOCATION의 구획 FK를 바꾸지 않는다. 원천 행을 감액하고 대기 행을 증가시켜 부분작업과 과거 LOT 추적을 보존한다.
- STOCK_POOL·STOCK_IDENTITY·RESERVE_COVERAGE는 이번 반출 경로에서 제외한다. 다센터 주문은 센터별 지시로 나눈다. 다중 소유자 혼합은 미정이다.
- PICK_MOVE는 이벤트와 원장으로 조회한다. 독립 PICK_TASK 도입은 Q7로 보류한다. 부족 사건·조치·조정결정은 유지한다. RESTRICTION_CASE의 수량 기록은 STOCK_HOLD로 통일하고 ISSUE_ID로 연결한다.
- RESERVATION_CHANGE·ALLOCATION_CHANGE·OUTBOUND_CANCEL은 RESERVATION_TXN으로 통합한다. COMMAND_RECEIPT의 요청키와 TXN 순번을 분리하여 여러 구획 변경을 한 요청에 담는다.
- 검수 소진 배분과 복귀 미결을 위해 SHIP_CHECK_USE와 RETURN_TASK를 제안한다. RETURN_TASK의 완료분은 복귀 이벤트와 지시별로 연결한다.
- 미할당량만 바뀔 때 외에도 예약과 충돌하는 가용 감소 경로는 같은 제어행 잠금을 사용한다. 보류 중복은 0 하한 처리로 해결되지 않는다.
- 원본 검토서의 실행 결과는 외부 보고다. 23ai 일부 모형에서 관찰한 결과를 운영 환경 결과로 간주하지 않는다. Q1~Q8은 미결이다.
