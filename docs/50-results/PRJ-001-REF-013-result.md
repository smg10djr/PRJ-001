# REF-013 · 재고평가·원가·회계 연계

[요약](PRJ-001-REF-013-Summary.md) · [비교 위키](../wiki/아키텍처/ERPNext비교.md) · [종합 판단](PRJ-001-REF-016-result.md) · [재현 코드와 시험 범위](PRJ-001-REF-007-016-checks.md)

**물류 수량은 A7에 두고 평가 금액은 원장 행과 평가 버전으로 추적하는 방안을 권고한다.**

100원에 10개, 200원에 10개가 입고되고 10개가 출하됐다. 두 평가 방식의 잔량은 10개지만 기말 금액은 다르다.

| 평가 | 출고원가 | 기말금액 | 합계 |
|---|---:|---:|---:|
| FIFO | 1,000원 | 2,000원 | 3,000원 |
| 이동평균 | 1,500원 | 1,500원 | 3,000원 |

출하 후 첫 입고단가가 120원으로 정정되면 FIFO는 출고원가가 200원 늘고 기말금액은 유지된다. 이동평균은 출고원가와 기말금액이 각각 100원씩 늘어난다.

## ERPNext에서 확인한 처리

Stock Ledger의 이동평균·평가 큐 처리와 StockController의 계속기록법 관련 회계 분기를 대조했다. 재평가 작업은 후속 수불과 연관 회계 전표를 처리한다. 창고 작업의 LOT 선택 순서와 회계상 원가 흐름은 독립적으로 결정해야 한다. 유통기한이 빠른 LOT를 피킹했다고 해서 회계 평가가 자동으로 FIFO가 되는 것은 아니다.

## A7에 필요한 연결 정보

| 후보 단위 | 식별과 값 | 책임 |
|---|---|---|
| 평가 대상 | 사건·원장행, 귀속 회사, 화주, 상품, 평가 범위 | 위탁 재고를 자사 재고자산에 합산하지 않도록 소유권 정책 확인 |
| 평가 결과 | 원장행 + 평가 버전, 단가·금액·통화·원가 근거 | 당시 값과 재산정 값을 구분 |
| 회계 전달 | 평가 버전·분개 유형·전송 키, 수신 전표 ID | 재전송 중복 방지, 차이 조정 이력 |

위 항목은 논리적 후보이며 테이블 신설 결정은 아니다. 화주 소유 상품을 수탁 보관하는 사례에서 물량 증가만으로 운영사의 자산 인식을 결정할 수 없다. 예약·할당은 실물 증감 0, 같은 평가 범위 안의 위치 이동은 순증감 0이다. 창고 계정이나 귀속이 달라지면 대체 전표 필요 여부를 검토한다.

**13-A** · 정수 예제의 비용 보존은 분수 연산으로 확인했다. ERPNext의 FIFOValuation 클래스를 별도 로드해 첫 단가 100·120 두 경우 모두 출고층이 첫 입고 10개, 잔존층이 단가 200의 10개임을 확인했다. Frappe의 flt는 정수만 허용하는 대역을 썼다. 이동평균은 독립 계산이며 실제 ERPNext 반올림·음수재고·세금·회계전기는 검증하지 않았다.

**선결 정책** · 평가 주체와 범위, 원가 포함 항목, 환산·반올림, 소급 재전기와 마감 재개방 권한이 정해지기 전까지 A7의 현재고에 단가를 하나만 추가하는 변경은 보류한다.

## 근거와 검증 범위

[FIFO 클래스](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/valuation.py#L55-L161) · [평가 분기](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/stock_ledger.py#L2212-L2275) · [회계 호출](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/stock_controller.py#L228-L265) · [재평가](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/repost_item_valuation/repost_item_valuation.py#L563-L594) · [수량 원장](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/db/01_schema.sql#L78-L99) · [REF-004](PRJ-001-REF-004-result.md)

기준은 PRJ-001 8bf8df6과 ERPNext v15 cd8b39d다. 원가 사례는 독립 산술 검산이다. ERPNext·Rails 앱 및 PostgreSQL은 이번에 실행하지 않았다.
