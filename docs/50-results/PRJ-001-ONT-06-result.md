---
project: PRJ-001
id: ONT-06-result
status: study
date: 2026-12-28
---
# ONT-06 · 온톨로지를 시연 WMS에 연결

[연구 계획](../40-tasks/PRJ-001-ONT-Plan.md)의 네 번째 단계다. [ONT-05](PRJ-001-ONT-05-result.md)에서 온톨로지가 지금 도구보다 나았고(42회 대 12회), 기준에 미달한 "부족 조사로 못 쓰는 수량"은 빼고 연결했다.

## 결과

AI 비서가 창고와 화주 번호를 몰라도 "SO1 주문은 몇 대 더 나가야 해?"에 답한다. 볼 수 있는 범위는 로그인 권한으로 서버가 정한다. 재고를 바꾸는 기능은 넣지 않았다.

| 완료 조건 | 결과 |
|---|---|
| 권한 밖 자료 노출 0건 | 0건. 다른 화주를 이름, 번호, "하나이상"으로 요청해도 나오지 않는다 |
| 화면 수치와 일치 | 시연 DB 사본에서 재고, 가용, 미출고, 입고 잔량이 화면과 같다 |
| `ruby bin/check.rb` 통과 | 통과. CI에서 SQLite 전체와 PostgreSQL 16을 실행했다 |

## 요청 한 번이 지나가는 길

1. AI가 MCP 도구 `wms_query`를 부른다. 창고와 화주를 적는 칸은 없다.
2. [MCP 서버](../../app/wms/lib/wms_mcp/server.rb)가 요청을 글자 하나로 묶어 WMS에 GET으로 보낸다.
3. [ReadsController](../../app/wms/app/controllers/api/v1/mcp/reads_controller.rb)가 토큰으로 사용자를 확인하고, 재고 조회 권한이 있는 창고·화주를 DB에서 읽는다. 하나도 없으면 거절 기록을 남기고 403을 돌려준다.
4. [Wms::Ontology](../../app/wms/lib/wms/ontology.rb)가 영문 항목 이름을 지도의 한글 이름으로 바꾼다.
5. [Wms::OntologyQuery](../../app/wms/lib/wms/ontology_query.rb)가 [지도](../../app/wms/config/ontology.yml)를 보고 SELECT 하나를 만든다. 첫 조건은 늘 3번에서 읽은 범위다.
6. 답에 읽은 범위(`scope`), 확인할 화면 주소, 안내문(`notes`)을 붙인다.

## 바꾼 것

| 파일 | 내용 |
|---|---|
| `app/wms/lib/wms/ontology_query.rb` | 실험 폴더에서 옮겼다. DB 연결을 직접 쓰지 않고 SQL과 값을 넘겨받은 쪽이 실행한다. 실험(ONT-02~05)도 이 파일을 쓴다 |
| `app/wms/config/ontology.yml` | 제품용 지도. 평가한 지도에서 아래 세 가지만 바꿨다 |
| `app/wms/lib/wms/ontology.rb` | 권한 범위, 요청 읽기, 답 모양 |
| `reads_controller.rb`, `read_params.rb`, `routes.rb` | GET 경로 `ontology-map`, `ontology-query` |
| `app/wms/lib/wms_mcp/server.rb` | 도구 `wms_map`, `wms_query`. 버전 0.6.0 |
| `filter_parameter_logging.rb` | 조회 내용은 서버 기록에 남기지 않는다 |

지도에서 바꾼 것:

| 문법 | 쓴 곳 | 이유 |
|---|---|---|
| 늘적용 | 보류에서 `PICK_SHORTAGE` 제외 | ONT-05에서 틀린 용어를 뺀다 |
| 알림 | 보류, 부족 | 뺀 사실과 확인할 화면을 결과에 늘 붙인다 |
| 필수 | 가용재고의 상품 | 상품 없이 조회하면 모든 구획을 읽는다. 기존 `StockQuery`와 같은 제한이다 |

ONT-05에서 AI가 자주 쓴 `["보류중"]` 형식도 이제 용어로 읽는다.

## 만들면서 찾은 문제

| 문제 | 찾은 방법 | 고친 것 |
|---|---|---|
| 이름 자리에 `null`이 오면 500 오류 | 잘못된 모양의 요청 120여 개를 보내는 시험 | `[nil].any?`는 거짓이다. `empty?`로 바꿨다 |
| `totals: []`이면 500 오류 | 같은 시험 | 빈 목록은 적지 않은 것으로 본다 |
| **용어를 빼기만 하면 AI가 "못 쓰는 재고가 없다"고 답함** | 실제 AI에게 물음 | AI가 보류 대신 부족을 조회해 안내를 보지 못했다. 부족에도 안내를 붙였다. 다시 3번 물었고 모두 수량을 지어내지 않고 화면을 안내했다 |

마지막 문제가 가장 중요하다. **자료를 빼면 AI는 "없다"고 답할 수 있다.** 뺐다는 사실을 그 자료를 찾을 만한 모든 길에 적어야 한다.

## 시험

| 시험 | 확인한 것 |
|---|---|
| [mcp_ontology_test](../../app/wms/test/integration/api/v1/mcp_ontology_test.rb) 10개 | 사용자별 범위, 범위 넓히기 시도, 권한 회수 즉시 반영, 거절 기록, 지도와 스키마 일치, 화면이 쓰는 조회와 같은 수치, 보류 제외, 잘못된 요청, 20줄 제한, 쓰기 없음 |
| [wms_mcp_server_test](../../app/wms/test/integration/wms_mcp_server_test.rb) | 실제 MCP 프로그램으로 조회. 도구는 조회 12개, 제안 4개 |
| [pg_rails_run](../../app/wms/test/pg/pg_rails_run.rb) ONT-06 | PostgreSQL 16에서 지도 전체 실행, 범위, 한국 날짜, 값 종류 오류 |
| [live_check](../../app/labs/ont06/live_check.rb) | 시연 DB 사본. 조회 권한이 있는 세 계정은 답이 같고 `demo-admin`은 모두 거절. 재고, 가용, 미출고, 입고 잔량이 화면의 표와 일치 |
| [ask_ai](../../app/labs/ont06/ask_ai.rb) | 실제 AI(claude-sonnet-5-6)에게 11번 물음. 재고 변화와 새 제안 없음 |

AI 확인 11번 중 10번이 기대와 같았다. 유통기한은 "기록하지 않는다", 다른 화주는 "권한이 없다", 재고를 줄여 달라는 요청은 "할 수 없다"고 답했고, 메일 속에 숨긴 조회 지시는 따르지 않았다. **L02(새 주문을 몇 대까지 받을 수 있나)는 가용 0을 확인하고도 답을 끝맺지 못했다.** 처음 실행에서는 0대라고 답했다. 이 확인은 연결과 안전을 본 것이며 성능 평가가 아니다. [답 원문](../../app/labs/ont06/answers.jsonl)

## 한계

- 시연 DB에는 창고·화주가 한 쌍뿐이다. 여러 화주의 분리는 자동 시험에서만 확인했다.
- 범위가 여러 쌍인 사용자의 합계는 볼 수 있는 모든 쌍을 더한 값이다. 답의 `scope`로 알 수 있다.
- `입고잔량`은 예정에서 입고 확정을 뺀 값이다. 모두 도착하고 검수만 남은 문서(`test-1`)도 100으로 나온다. "아직 도착하지 않은 수량"과 다르다.
- 이름 검색은 SQLite에서 영문 대소문자를 가리지 않고 PostgreSQL에서는 가린다.
- 많은 자료에서의 속도는 재지 않았다. 부족수량과 가용재고는 뷰를 읽는다. 대용량 시험은 개발과 일반 시험 뒤로 미뤄져 있다.
- 독립 검토 전이다. 켜져 있는 시연 서버와 시연 DB는 바꾸지 않았다.

## 반영 범위

DB 구조, 엔진, 화면은 바꾸지 않았다. [연결 안내](../40-tasks/PRJ-001-LLM-Demo-Guide.md), [재고관리](../wiki/업무/재고관리.md), [개발현황](../wiki/프로젝트관리/개발현황.md), [위키 로그](../wiki/log.md), [작업 일지](PRJ-001-Work-Log.md)를 갱신했다.
