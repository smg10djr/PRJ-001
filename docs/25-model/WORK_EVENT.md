---
status: study
version: "1.0"
---
# WORK_EVENT · 재고업무이벤트

ERD V1.1 · 1, 6쪽 · [[INT-007]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`EVENT_ID`|이벤트ID|
|—|`SOURCE_SYSTEM`|원천시스템|
|—|`SOURCE_KEY`|원천업무키|
|—|`PAYLOAD_HASH`|내용해시|
|—|`EVENT_TYPE`|업무유형|
|—|`BUSINESS_DATE`|업무일자|
|—|`OCCURRED_AT`|실제발생시각|
|—|`POSTED_AT`|전산반영시각|
|FK|`REVERSAL_OF_EVENT_ID`|원이벤트ID|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — 자동 연결 없음

초기 v0.1의 같은 이름 — 확정 재고업무 사실 / FK `line_id` → `DOC_LINE`; `detail_id` → `EXEC_DETAIL` (선택); `approval_id` → `ADJ_DECISION` (선택)

[[00-Start|홈]]
