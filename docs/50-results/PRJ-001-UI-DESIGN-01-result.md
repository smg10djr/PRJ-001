---
project: PRJ-001
id: UI-DESIGN-01-RESULT
status: draft
date: 2026-12-24
scope: WMS 화면 디자인 시안 및 제품 공통 틀·출고 적용
---
# UI-DESIGN-01 WMS 화면 시안

[시안 폴더](../../app/labs/ui_design/README.md) · [화면 개발 표준](../30-decisions/ADR-DEV-020-UI-Stack.md) · [시연 안내](../40-tasks/PRJ-001-MVP-Demo-Guide.md)

**상태: 3차 시안의 공통 틀과 출고 적용을 사용자가 승인했다.** 1차(커밋 `e3dea28`, 녹색 바닥 도면)는 색과 디자인이 조잡하다는 의견으로 사용자가 반려했다. 2차(`4ecc103`)는 제품이 쓰는 컴포넌트와 다른 물류 시스템 화면을 확인해 새로 만들었다. 3차는 사용자 요청에 따라 daisyUI Nexus 대시보드의 디자인, 색, 상단 버튼, 밝은·어두운 화면 전환을 따랐다. 시안 단계에서는 `app/wms`, 엔진, DDL은 바꾸지 않았다.

## 1. 제품이 쓰는 컴포넌트

|구분|버전|시안에서 쓴 곳|
|---|---|---|
|[daisyUI](https://daisyui.com/components/)|5.8.3|drawer, dropdown, breadcrumbs, tabs, badge, steps, table, alert, toast, tooltip, modal, input, select, progress, kbd|
|[AG Grid Community](https://www.ag-grid.com/example-inventory/)|37.0.0|모든 업무 목록. Enterprise 전용 기능은 쓰지 않았다|
|Tailwind CSS|4.3.5|배치와 간격. 제품의 빌드 도구로 만들었다|

제품에 이미 들어 있는 파일을 그대로 읽는다. 표준에 있는 ViewComponent와 Hotwire는 정적 시안이라 쓰지 않았고 구현할 때 적용한다.

## 2. 참조한 화면

|화면|가져온 것|
|---|---|
|[daisyUI Nexus 대시보드](https://nexus.daisyui.com/dashboards/ecommerce)와 [주문 상세](https://nexus.daisyui.com/apps/ecommerce/orders/1)|전체 틀과 색: 흰 옆 메뉴, 햄버거, 검색, 테마·알림·사용자 버튼, 연회색 바탕의 카드, 지표 카드, 세로 막대와 계단형 선 차트, 연한 상태 배지, 세로 진행 단계|
|[AG Grid 재고 예제](https://www.ag-grid.com/example-inventory/)|목록 위의 상태별 탭과 검색, 점이 붙은 상태 배지|
|[SAP EWM 창고 모니터](https://learning.sap.com/courses/exploring-business-processes-in-sap-ewm-for-sap-s-4hana-cloud-private-edition/using-the-warehouse-management-monitor)|건수에서 해당 목록으로 바로 들어가는 구성|
|[Odoo Inventory](https://www.odoo.com/app/inventory)|재고 화면 왼쪽의 위치 목록과 건수, 촘촘한 행|
|[박스히어로](https://www.boxhero.io/ko)|왼쪽 목록, 오른쪽 상세|
|[Zoho Inventory](https://www.zoho.com/inventory/warehouse-management/)|할 일 건수를 위에 두는 첫 화면|
|[Dynamics 365 출고 작업량](https://learn.microsoft.com/en-us/dynamics365/supply-chain/warehousing/outbound-workload-visualization)|단계별 작업량 막대|

공개된 제품 소개, 예제, 문서의 화면만 보았다. 로그인이 필요한 실제 시스템은 확인하지 못했다. Nexus는 유료 템플릿이라 화면에서 본 배치와 색 값만 참고했고 그림과 코드는 가져오지 않았다. 원본 소스를 쓰려면 라이선스를 사야 한다.

## 3. 디자인 규칙

- **밝은 화면과 어두운 화면**: daisyUI 테마 `wms`, `wms-dark` 두 개다. 상단의 해·달 버튼으로 바꾸고 브라우저에 저장한다. 목록(AG Grid)과 차트도 같은 테마 변수를 쓴다.
- **색**: 바탕 `#fafbfc`/`#121416`, 카드 `#ffffff`/`#181c20`, 기본 색 파랑 `#1570ef`/`#1c70e8`. Nexus의 파랑 `#167bff`은 흰 글자와의 대비가 3.95:1이라 조금 진하게 했다. 초록, 주황, 빨강은 상태에 쓴다. 차트 색은 색각 이상 구분 검사에서 실패가 없고, 바탕과 대비가 낮은 주황은 숫자를 함께 적었다.
- **상단**: 햄버거는 넓은 화면에서 메뉴를 접고 펴며 좁은 화면에서 메뉴를 겹쳐 연다. 검색(Ctrl K)은 화면, 문서 번호, 상품, 위치를 찾는다. 알림은 가용 부족과 예외를 모아 해당 줄로 보낸다.
- **현황**: 지표 카드 4개, 단계별 처리 수량과 대기 수량, 30분 단위 처리 건수, 구역별 재고, 확인 필요, 최근 처리로 구성한다. 단계 막대를 누르면 그 단계의 목록이 열린다. 기간 비교 자료가 없어 Nexus의 증감률은 넣지 않았다.
- **글자**: Pretendard, 본문 14px, 목록 13px. 숫자는 자릿수 폭을 맞춰 오른쪽 정렬하고 0은 `-`로 적는다.
- **목록과 상세**: 반입, 적치, 출고가 같은 틀을 쓴다. 줄을 고르면 오른쪽에 상세가 열리고 처리할 단계의 입력 칸이 펼쳐진다. 이때 목록에서는 상세에 나오는 수량 열을 접는다.
- **처리 전 확인**: 수량을 입력하면 구획별 보유, 할당, 보류가 어떻게 바뀌는지 표로 보여 준다. 거절되면 입력 칸 위에 이유와 코드를 표시한다.
- **메뉴**: 지금 메뉴를 모두 유지하고 입고, 출고, 재고, 관리로 묶었다. 첫 화면은 현황이다.

그린 화면은 현황, 반입, 적치, 출고, 예외 처리, 재고·가용량, 보류의 7개다. 실사 증빙, 기준정보, 업무일, 감사 이벤트, 시나리오, AI 제안은 메뉴만 있다.

## 4. 확인

|확인|기대|실제|
|---|---|---|
|메뉴 접기와 펴기, 어두운 화면 전환과 새로고침 뒤 유지, 알림, 검색|동작|일치|
|두 테마의 현황, 출고, 예외, 재고 화면 글자 대비|모두 4.5:1 이상|미달 0건|
|지시보다 많은 피킹 500, 범위 밖 실사|`TASK_LIMIT`, `COUNT_VARIANCE`|일치|
|부족 신고, 등록, 승인, 확정을 두 사용자로 처리|끝까지 처리|일치|
|파손 처분, 보류와 해제, 출고 지시 등록, 주문 취소|처리되고 음수 재고 0건|일치|
|조회 사용자|입력 폼 0개, 등록 버튼 사용 불가|일치|
|폭 390, 820, 1100, 1440|페이지 가로 넘침 0, 스크립트 오류 0|0|

수량 계산은 2차와 같고, 2차에서 명령을 무작위로 4,576회 실행해 보유 합계, 할당 합계, 음수 재고의 불일치가 0건이었다. 좁은 폭에서는 목록, 표, 탭 안에서 옆으로 민다. Chromium에서 `file://`로 확인했다. 시안만 만든 단계에서는 제품 코드를 바꾸지 않아 `bin/check.rb`는 실행하지 않았다. 화면 읽기 프로그램, 실제 휴대 단말, 실제 사용자 시험과 독립 검토는 하지 않았다.

## 5. 시안에서 단순하게 한 것

- 줄 하나에 상품 하나다. 로트와 검수 회차는 나타내지 않았다.
- 분실 실사, 오피킹 처분, 부족 담당자 지정, 이동 반입예정, 반입예정 수정은 없다.
- 상품, 거래처, 수량은 모두 지어낸 예시다.
- 전표 번호를 미리 채운다. 지금 제품은 사용자가 입력하며, 번호 규칙은 정해진 것이 없다.
- 처리 전 확인은 화면 계산이다. 구현할 때는 서버가 준 수량만 쓰고 판정은 지금처럼 엔진이 한다.

## 6. 정할 것

1. 공통 틀과 출고 화면은 적용 승인(2026-12-24). 다른 업무 화면의 개별 재설계는 보류한다.
2. 첫 화면을 현황으로 둘지. 단계별 대기를 집계하는 조회가 새로 필요하고 비용은 측정하지 않았다.
3. 전표 번호를 시스템이 제안할지.

위키 참조: 운영지침·지식 지도 / 갱신: 개발현황·미결사항·log, 작업 일지. 업무 주제 페이지는 정책 변경이 없어 영향 없음.

## 7. UI-DESIGN-01 제품 적용 · 2026-12-24

기준은 `f2cdb45`이다. 사용자가 3차 방향을 공통 틀과 출고에 적용하도록 승인했고, 현황의 처리할 반입 카드와 그리드 등 상자의 위쪽 선을 또렷하게 해 달라고 했다.

- `app/labs/ui_design`의 app.js와 빌드한 ui.css에서 카드·목록·상세에 네 면 실선을 더했다.
- `app/wms`의 application 레이아웃·Tailwind CSS, UserBarComponent와 shell_controller에서 기존 권한별 메뉴, 접기와 모바일 메뉴, 테마 저장을 연결했다.
- 출고 show 뷰와 ag_grid_controller에서 현황 4개와 7단계 입력을 배치했다. 넓은 화면에서는 목록 옆에 입력란을 두고 좁으면 아래에 둔다. HTML 표와 기존 폼, 요청 키, 검증, 권한을 유지했다.
- 화면 개발 표준 ADR-DEV-020을 따랐다. 엔진·DB·업무 정책 변경은 없다. 첫 화면은 업무 메뉴로 유지했다. 현황 집계와 전표 번호 제안은 미결이다.

| 시험 | 기대 | 실제 |
|---|---|---|
| UI-DESIGN-01-A · 시안 CSS 재빌드 후 Chrome 1440px | 처리할 반입 포함 현황 9개와 출고 그리드에 같은 상단 선 | 밝은·어두운 테마 각각 1px, 테마 내 색 일치 |
| UI-DESIGN-01-B · app/wms에서 `ruby bin/rails tailwindcss:build`, `ruby bin/rails test test/components/screen_components_test.rb test/integration/ui/outbound_screen_test.rb` | 빌드, 기존 폼·권한·오류 표시 유지 | 23개 시험, 500개 단언 통과 |
| UI-DESIGN-01-C · app/wms에서 `ruby bin/rails test test/system --seed 53548` | ex007_browser_test.rb에서 메뉴·테마 저장·상단 선·출고 그리드와 S5-01~02 확인 | 1400·390px 창, Chrome 2개 시험 통과. EX-007 20단계와 마지막 28표 일치 |

전체 `ruby bin/check.rb`에서 Rails 639개 중 U07 하나와 a7 시간대 로딩이 실패했다. 나머지 실행 항목은 통과했다. U07은 read_screens_test.rb에서 화면 조작 버튼 3개와 제출 버튼을 구분하고 폼 경로·금지 동작 검사는 유지했다. `ruby bin/rails test test/integration/ui/read_screens_test.rb` 21개(686개 단언) 통과. Windows에서 설치된 tzinfo-data의 lib를 RUBYLIB에 지정해 `ruby bin/check.rb --only a7` 183개(2,468개 단언) 통과. 수정 후 로컬은 실패 범위만 재검사했다. DATABASE_URL 미설정으로 로컬 PostgreSQL 검사는 생략했다. 실제 휴대 단말, 사용자 시험과 독립 검토는 미실시. 화면 변경으로 PostgreSQL 성능을 판단하지 않는다. 위키 운영지침·지도 참조, 개발현황·미결사항·log 반영.

## 8. 공통 디자인 문서 · 2026-12-24

사용자 요청에 따라 제품 기준 `99bb1b5`의 레이아웃·테마·재고·출고 화면을 [디자인.md](../20-spec/디자인.md)에 정리했다. AGENTS.md와 CLAUDE.md에 신규·수정 화면 작업 전 참조 절차를 추가했다. 위키 운영지침과 지식 지도를 참조하고 index의 수동 영역·개발현황·log와 작업 일지를 갱신했다.

UI-DESIGN-01-D · Ruby로 문서의 상대 링크와 지침의 진입 경로, 두 테마의 색상 12개를 원본과 대조했다. 링크가 모두 존재하고 색상이 일치했다. PM-02 자동 영역 보존과 개발현황 단일 행을 확인하고 `git diff --cached --check`로 공백 오류를 검사했다. 문서만 변경해 화면 시험은 다시 실행하지 않았다. 추가 업무 정책 결정은 없다.
