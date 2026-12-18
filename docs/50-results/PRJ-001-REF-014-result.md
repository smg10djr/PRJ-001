# REF-014 · 구매·판매·생산과 WMS 연계

[요약](PRJ-001-REF-014-Summary.md) · [비교 위키](../wiki/아키텍처/ERPNext비교.md) · [종합 판단](PRJ-001-REF-016-result.md) · [재현 코드와 시험 범위](PRJ-001-REF-007-016-checks.md)

**외부 주문 한 줄과 실제 수불 한 줄의 관계를 일대일로 고정하지 않는다.**

발주 100개가 도착해도 합격 90개만 인수할 수 있다. 반대로 판매주문 80개는 30개와 50개로 나눠 출하할 수 있다. 제조지시는 원재료 여러 줄과 완제품·부산물 여러 줄을 만든다. 원문서의 요청 수량, WMS의 처리 실적, 회계 반영 결과를 구분한다.

## 업무 경계

| ERP 근거 | WMS 입력과 실행 | ERP로 회신할 사실 |
|---|---|---|
| Purchase Order 상세 | 반입예정 → 도착 → 판정 → 인수 | 도착 100, 인수 90, 미인수 반송 10을 분리 |
| Sales Order 상세 | 반출지시 → 확보 → 피킹 → 검수 → 출하 | 출하 30·50과 각 출하 ID, 미출하 잔량 |
| Work Order와 BOM | 자재 이전, 실제 투입, 생산 입고를 독립 사건으로 설계 | 투입 LOT별 소비와 완제품 LOT별 생산, 부산물·폐기 |

ERPNext의 make_stock_entry는 작업지시·BOM을 설정하고 Material Transfer for Manufacture 때 재공 창고를 목적지로 사용한다. 후속 제조의 원천은 재공 창고 또는 설정된 원천 창고다. 제조 재고이동과 재료 소비를 모두 비용화하면 중복된다.

```mermaid
flowchart TD
  A["ERP 문서와 변경 차수"] --> B{"같은 업무키를 수신했는가?"}
  B -->|"기존"| C{"내용 일치?"}
  C -->|"예"| D["기존 처리 결과 확인"]
  C -->|"아니요"| E["충돌 보류"]
  B -->|"신규"| F["범위·단위·변경 순서 검증"]
  F --> G["WMS 명령과 회신 대상 함께 저장"]
  G --> H["커밋 후 ERP 전달 및 응답 대조"]
```

## 계약 제안

- 수신 식별은 송신 범위, 문서 종류, 문서번호, 상세번호, 변경 차수로 구성한다. 번호가 화주별로 재사용되면 범위에 회사·화주를 넣는다. 같은 차수의 본문 비교에는 업무값을 정규화한 해시를 사용한다.
- 수신 메시지 키와 별개로 실제 출하·인수 사건의 식별자를 회신에 포함한다. 회신 재전송 때 ERP가 동일 사건을 재반영하지 않는지 시험한다. 원천 문서 참조가 달라도 같은 실물을 재처리하는 위험을 따로 검토한다.
- 이미 30개를 출하한 지시를 20개로 변경하면 기존 확정을 지우지 않고 충돌로 보류한다. 취소와 반품을 별도 사건으로 관리한다. 생산에서 원재료 6 EA → 완제품 2 EA는 서로 다른 상품이므로 단순 수량 합계 0으로 검산할 수 없다. BOM 기준과 실제 수율을 대조한다.

**14-A** · 별도 SQLite 예시에서 PO 최초 등록, 동일 재전송, 동일 차수 내용 변경, 같은 번호의 SO, PO 새 차수 입력은 각각 신규·재현·충돌·신규·신규로 구분됐다. 예시는 단일 송신 범위이며 차수 역전·원자적 회신·실제 ERP 전송은 시험하지 않았다. P15 확장 후보로 둔다.

## 근거와 검증 범위

[구매](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/purchase_receipt/purchase_receipt.py#L403-L427) · [판매](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/delivery_note/delivery_note.py#L534-L576) · [생산](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/manufacturing/doctype/work_order/work_order.py#L2111-L2155) · [반입 예정](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/db/07_documents.sql) · [출하 상세](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/db/10_shipping.sql) · [프로젝트 단계](../00-Development-Guide.md)

기준은 PRJ-001 8bf8df6과 ERPNext v15 cd8b39d다. 외부 연계는 별도 시험 모델이다. ERPNext·Rails 앱 및 PostgreSQL은 이번에 실행하지 않았다.
