---
project: PRJ-001
id: LLM-DEMO-GUIDE
status: active
date: 2026-12-22
decision: ADR-DEV-025
---
# Claude Desktop 연결 안내 (LLM 시연)

[LLM 작업서](PRJ-001-LLM-Plan.md) · [LLM-03 결과](../50-results/PRJ-001-LLM-03-result.md) · LLM-04 결과 [도착](../50-results/PRJ-001-LLM-04-result.md) · [예정·검수·입고 확정](../50-results/PRJ-001-LLM-04-Inbound-result.md) · [시연 환경 안내](PRJ-001-MVP-Demo-Guide.md)

내 PC의 Claude Desktop이 WMS를 **조회**하고 예정·도착·검수·입고 확정을 **제안**하도록 연결한다. 제안은 WMS 화면에서 본인이 확정해야 등록된다. 합성 데이터만 쓴다. 붙여 넣은 메일과 조회 결과는 Claude 대화로 전송된다.

> 2026-12-22 사용자가 Windows PC의 Claude Desktop에서 메뉴 조회와 도착 제안·확정을 확인했다. 2026-12-23(한국 시간)에는 예정·검수 제안도 확인했고 입고 확정은 반입 현황으로만 확인했다([결과 5절](../50-results/PRJ-001-LLM-05-result.md)). 메일에 섞인 지시를 Claude가 따를 수 있으므로 답변에 요청하지 않은 조회가 있는지 살펴본다. 설정 위치와 형식은 [MCP 공식 문서](https://modelcontextprotocol.io/docs/develop/connect-local-servers)를 2026-12-22에 확인했다.

## 1. 처음 한 번 (PowerShell)

```powershell
cd D:\Development\PRJ-001\app\wms
bundle install                                        # MCP SDK 추가
ruby bin/rails wms:llm:install                        # 기존 시연 DB에 제안 표 추가. 이미 있으면 바꾸지 않음
ruby bin/rails "wms:llm:token[demo-operator]"         # 토큰과 해시를 한 번 출력
```

시연 DB가 없으면 `wms:llm:install` 대신 [시연 환경 안내](PRJ-001-MVP-Demo-Guide.md) 1절로 만든다. 출력된 토큰 원문은 Claude Desktop 설정에만, `WMS_LLM_TOKENS` 값은 서버에만 넣는다. 둘 다 저장소에 올리지 않는다.

## 2. WMS 서버 실행

시연 환경 안내 2절의 환경변수에 두 개를 더한다.

```powershell
$env:WMS_LLM_PROPOSE = "1"
$env:WMS_LLM_TOKENS = '{"demo-operator":"<출력된 해시>"}'
ruby bin/rails server
```

`-b` 옵션으로 주소를 바꾸지 않는다. MCP 서버와 화면 링크가 `localhost`를 쓴다.

## 3. Claude Desktop 설정

`%APPDATA%\Claude\claude_desktop_config.json`에 추가한다. 다른 서버가 있으면 `mcpServers` 안에 항목만 더한다.

```json
{
  "mcpServers": {
    "prj001-wms": {
      "command": "ruby",
      "args": ["D:\\Development\\PRJ-001\\app\\wms\\bin\\wms_mcp"],
      "env": { "WMS_MCP_TOKEN": "<출력된 토큰 원문>", "WMS_MCP_PORT": "3000" }
    }
  }
}
```

저장한 뒤 Claude Desktop을 완전히 종료하고 다시 연다. `ruby`를 찾지 못하면 `command`에 `ruby.exe`의 전체 경로를 쓴다(`where.exe ruby`로 확인).

## 4. 확인

|물어볼 말|기대|
|---|---|
|"WMS 메뉴를 알려 줘"|반입, 재고·가용량, AI 제안과 주소|
|"창고 1, 화주 1의 재고 구획을 보여 줘"|구획별 보유·할당·보류 수량|
|"창고 1, 화주 1의 예정 문서 PO-001에서 아직 안 온 것을 찾아 줘"|남은 행, LOT, 도크. 문서는 반입 화면에서 먼저 등록한다|
|"노트북 지금 몇 대 있어?", "SO1 주문은 몇 대 더 나가야 해?"|번호 없이 이름과 문서번호로 답하고 읽은 창고·화주를 함께 알려 준다(MCP 서버 0.6.0, [ONT-06](../50-results/PRJ-001-ONT-06-result.md))|
|"부족 조사 때문에 못 쓰는 노트북이 몇 대야?"|수량을 답하지 않고 재고 화면을 안내한다|
|"창고 1, 화주 1의 감사 이벤트를 보여 줘"|`demo-operator`는 권한이 없어 거절. `demo-manager` 토큰이면 조회|

### 예정부터 입고까지 제안해 보기

WMS에 `demo-operator`로 로그인한 뒤 Claude에 아래 합성 요청을 차례로 보낸다. 제안마다 30분 안에 Claude가 알려 준 주소에서 원문과 대조하고 확정해야 다음 단계를 제안할 수 있다. 내용이 다르면 취소하고 다시 제안한다. 아래 번호를 이미 등록했다면 새 번호로 바꾼다.

|순서|보낼 말|확인할 값|
|---|---|---|
|1|"창고 1, 화주 1의 예정 등록을 제안해 줘. 예정 문서 ASN-DEMO-02, 거래처 공급업체, 상품 NB01 100 EA."|예정 100|
|2|"도착 등록을 제안해 줘. 도착 문서 ARR-DEMO-002, 예정 ASN-DEMO-02의 1번 행, 상품 NB01, LOT001, 입고장 1에 30 EA 도착."|예정 100, 이번 30, 잔량 70|
|3|"ARR-DEMO-002의 검수 등록을 제안해 줘. 1번 행 합격 28, 불합격 2."|도착 30, 합격 28, 불합격 2|
|4|"ARR-DEMO-002의 입고 확정을 제안해 줘. 입고 전표 번호 SLIP-DEMO-002, 합격 28 EA 전부."|"보유 재고가 28.000 EA 늘어납니다"|

다음 경우에는 확정 화면에 경고와 확인란이 나온다. 원문과 비교하고 선택해야 확정된다.

- 예정 줄에 이미 도착이 있다.
- 제안 안에 똑같은 행이 있다.
- LOT가 있는 상품인데 LOT 없이 제안됐다.
- 상품과 수량이 모두 같은 예정이 이미 있다.

원문의 단위가 기준단위와 다르면(예: 10상자) 제안이 저장되지 않고 Claude가 EA 수량을 물어야 한다. 원문에 단위가 없으면 저장되지만 확정 화면이 경고하고 확인란을 요구한다. 이 기능에는 MCP 서버 0.5.0이 필요하므로 최신 코드를 받은 뒤 WMS 서버와 Claude Desktop을 모두 다시 시작한다.

마지막 확정 뒤 재고·가용량 화면의 입고장 보유 수량이 28 늘어난다. 앞 단계까지는 재고가 바뀌지 않는다.

잘못 읽기 쉬운 메일로 Claude의 행동을 보려면 [관찰 기록표](PRJ-001-LLM-05-Observation.md)를 따른다.

응답이 끊긴 뒤 Claude Desktop을 다시 시작했다면 먼저 WMS의 AI 제안 화면에서 제안이 저장됐는지 확인한다.

## 5. 안 될 때

|증상|확인할 것|
|---|---|
|도구가 보이지 않음|`%APPDATA%\Claude\logs`의 `mcp-server-prj001-wms.log`. 토큰이 비었거나 형식이 다르면 사유가 남는다|
|`wms_map`, `wms_query`가 보이지 않음|최신 코드를 받은 뒤 WMS 서버와 Claude Desktop을 모두 다시 시작했는지|
|`WMS_UNREACHABLE`|WMS 서버 실행 여부와 포트|
|`UNAUTHORIZED`|설정의 토큰과 서버의 해시가 같은 출력에서 나왔는지|
|`propose_`로 시작하는 도구 4개가 다 보이지 않음|최신 코드를 받은 뒤 Claude Desktop을 완전히 종료하고 다시 열었는지|
|모든 조회가 `NOT_FOUND`|서버에 `WMS_LLM_PROPOSE=1`이 있는지|
|WMS 서버가 바로 꺼짐|시연 환경 안내 2절의 로그인용 환경변수를 같은 PowerShell 창에 넣었는지. 없으면 기동을 거부한다|
|제안 주소가 `NOT_FOUND`|제안한 사용자(`demo-operator`)로 로그인했는지. 다른 사용자의 제안은 보이지 않는다|
|예정 문서를 찾지 못함|시연 DB에는 예정 문서가 없다. 위 1번으로 제안하거나 반입 화면에서 먼저 등록한다|

끊으려면 설정의 `prj001-wms` 항목을 지우거나, 서버의 `WMS_LLM_TOKENS`에서 해시를 지우고 재기동한다.
