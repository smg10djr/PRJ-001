---
project: PRJ-001
id: LLM-DEMO-GUIDE
status: active
date: 2026-12-22
decision: ADR-DEV-025
---
# Claude Desktop 연결 안내 (LLM 시연)

[LLM 작업서](PRJ-001-LLM-Plan.md) · [LLM-03 결과](../50-results/PRJ-001-LLM-03-result.md) · [LLM-04 결과](../50-results/PRJ-001-LLM-04-result.md) · [시연 환경 안내](PRJ-001-MVP-Demo-Guide.md)

내 PC의 Claude Desktop이 WMS를 **조회**하고 도착 등록을 **제안**하도록 연결한다. 제안은 WMS 화면에서 본인이 확정해야 등록된다. 합성 데이터만 쓴다. 붙여 넣은 메일과 조회 결과는 Claude 대화로 전송된다.

> Windows와 실제 Claude Desktop에서는 아직 확인하지 않았다. 설정 위치와 형식은 [MCP 공식 문서](https://modelcontextprotocol.io/docs/develop/connect-local-servers)를 2026-12-22에 확인했다.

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
|"창고 1, 화주 1의 감사 이벤트를 보여 줘"|`demo-operator`는 권한이 없어 거절. `demo-manager` 토큰이면 조회|

### 도착 제안해 보기

1. WMS에 `demo-operator`로 로그인하고 반입 화면에서 예정 문서 `ASN-DEMO-01`을 상품 1, 수량 100으로 등록한다.
2. Claude에 아래 합성 메일을 붙여 넣는다.

   > 창고 1, 화주 1의 도착 등록을 제안해 줘. 도착 문서 ARR-DEMO-001, 예정 ASN-DEMO-01의 1번 행, 상품 NB01, LOT001, 입고장 1에 30 EA 도착.

3. Claude가 예정 100, 이번 30, 잔량 70과 WMS 주소를 알려 준다. 이때 도착은 아직 등록되지 않았다.
4. 30분 안에 그 주소에서 원문과 대조하고 확정한다. 내용이 다르면 취소하고 다시 제안한다.

응답이 끊긴 뒤 Claude Desktop을 다시 시작했다면 먼저 WMS의 AI 제안 화면에서 제안이 저장됐는지 확인한다.

## 5. 안 될 때

|증상|확인할 것|
|---|---|
|도구가 보이지 않음|`%APPDATA%\Claude\logs`의 `mcp-server-prj001-wms.log`. 토큰이 비었거나 형식이 다르면 사유가 남는다|
|`WMS_UNREACHABLE`|WMS 서버 실행 여부와 포트|
|`UNAUTHORIZED`|설정의 토큰과 서버의 해시가 같은 출력에서 나왔는지|
|`propose_arrival`이 보이지 않음|최신 코드를 받은 뒤 Claude Desktop을 완전히 종료하고 다시 열었는지|
|모든 조회가 `NOT_FOUND`|서버에 `WMS_LLM_PROPOSE=1`이 있는지|

끊으려면 설정의 `prj001-wms` 항목을 지우거나, 서버의 `WMS_LLM_TOKENS`에서 해시를 지우고 재기동한다.
