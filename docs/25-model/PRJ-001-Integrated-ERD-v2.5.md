---
id: PRJ-001-ERD-007
version: "2.5"
status: integrated-review
date: 2026-12-17
---
# 통합 ERD V2.5 · 권한 포함 32개

[V2.4의 엔터티 사전과 영역별 ERD](PRJ-001-Integrated-ERD-v2.4.md)를 그대로 승계하고 아래 세 관계를 추가한다. [D1~D5](../30-decisions/ADR-DEV-013-AUTH-Policy.md) 외의 과거 제안은 기존 승인 상태를 유지한다.

|영역|수|엔터티|
|---|---:|---|
|기준|5|PARTY, PRODUCT, WAREHOUSE, LOCATION, LOT|
|반입|8|INBOUND_ORDER, INBOUND_LINE, ARRIVAL, ARRIVAL_LINE, INSPECTION, RECEIPT, RECEIPT_LINE, CUSTODY_MOVEMENT|
|작업|2|WAREHOUSE_TASK, WAREHOUSE_TASK_LINE|
|반출|6|OUTBOUND_ORDER, OUTBOUND_LINE, OUTBOUND_CHECK, SHIPMENT, SHIPMENT_LINE, SHIP_CHECK_USE|
|A7 V2.6|7|STOCK_AVAIL_CTRL, STOCK_SLICE, STOCK_COMMITMENT, STOCK_HOLD, COMMAND_RECEIPT, WORK_EVENT, STOCK_LEDGER|
|실사|1|COUNT_EVIDENCE|
|권한|3|WMS_USER, SCOPE_GRANT, AUTH_AUDIT|
|LLM 제안(WMS 서비스)|1|LLM_PROPOSAL. 업무 엔터티 28개에 넣지 않음. [ADR-DEV-025](../30-decisions/ADR-DEV-025-LLM-Proposal.md), SQLite 전용|

## 새 관계와 기존 영역의 접점

```mermaid
erDiagram
    WMS_USER ||..o{ SCOPE_GRANT : "권한 대상"
    WAREHOUSE ||..o{ SCOPE_GRANT : "창고"
    PARTY ||..o{ SCOPE_GRANT : "화주"
    WMS_USER o|..o{ AUTH_AUDIT : "행위자"
    SCOPE_GRANT o|..o{ AUTH_AUDIT : "검사 대상 및 범위"
    COUNT_EVIDENCE o|..o{ AUTH_AUDIT : "승인 근거"
    COMMAND_RECEIPT o|..o{ AUTH_AUDIT : "최초 성공과 재전송"
```

부여자·회수자와 검사 대상도 WMS_USER를 참조한다. 거절 시에는 식별하지 못한 행위자·근거가 없을 수 있다. 신규 승인과 최초 명령 성공은 각각 정확히 한 근거를 요구한다. 같은 증빙과 명령에 대한 후속 감사는 여러 행이다. 상세 속성 및 제약은 [AUTH-02](PRJ-001-AUTH-02.md) 참조.

EX-007 V2.3의 재현 범위는 28개·78행이다. [자동 생성 SQLite ERD](PRJ-001-SQLite-Schema-ERD.md)는 실제 애플리케이션 스키마를 나타낸다. 이 문서의 32는 논리 통합 범위이며 실험용 지원 표 개수를 포함하지 않는다.
