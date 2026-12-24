---
project: PRJ-001
id: UI-DESIGN-01-RESULT
status: draft
date: 2026-12-24
scope: WMS 화면 디자인 시안. 제품 화면 변경 없음
---
# UI-DESIGN-01 WMS 화면 시안

[시안 폴더](../../app/labs/ui_design/README.md) · [화면 개발 표준](../30-decisions/ADR-DEV-020-UI-Stack.md) · [시연 안내](../40-tasks/PRJ-001-MVP-Demo-Guide.md)

**상태: 2차 시안, 사용자 검토 전이다.** 1차 시안(커밋 `e3dea28`, 녹색 바닥 도면)은 색과 디자인이 조잡하다는 의견으로 사용자가 반려했다. 2차는 제품이 쓰는 컴포넌트와 다른 물류 시스템 화면을 확인한 뒤 새로 만들었다. 눌러 볼 수 있는 정적 HTML이며 `app/wms`, 엔진, DDL은 바꾸지 않았다.

## 1. 제품이 쓰는 컴포넌트

|구분|버전|시안에서 쓴 곳|
|---|---|---|
|[daisyUI](https://daisyui.com/components/)|5.8.3|drawer, navbar, menu, tabs, badge, steps, table, card, alert, toast, modal, input, select, progress, join|
|[AG Grid Community](https://www.ag-grid.com/example-inventory/)|37.0.0|모든 업무 목록. Enterprise 전용 기능은 쓰지 않았다|
|Tailwind CSS|4.3.5|배치와 간격. 제품의 빌드 도구로 만들었다|

제품에 이미 들어 있는 파일을 그대로 읽는다. 표준에 있는 ViewComponent와 Hotwire는 정적 시안이라 쓰지 않았고 구현할 때 적용한다.

## 2. 참조한 화면

|화면|가져온 것|
|---|---|
|[daisyUI Nexus 대시보드](https://nexus.daisyui.com/dashboards/ecommerce)와 [주문 상세](https://nexus.daisyui.com/apps/ecommerce/orders/1)|묶음으로 나눈 옆 메뉴, 얇은 테두리의 흰 패널, 연한 상태 배지, 세로 진행 단계|
|[AG Grid 재고 예제](https://www.ag-grid.com/example-inventory/)|목록 위의 상태별 탭과 검색, 점이 붙은 상태 배지|
|[SAP EWM 창고 모니터](https://learning.sap.com/courses/exploring-business-processes-in-sap-ewm-for-sap-s-4hana-cloud-private-edition/using-the-warehouse-management-monitor)|건수에서 해당 목록으로 바로 들어가는 구성|
|[Odoo Inventory](https://www.odoo.com/app/inventory)|재고 화면 왼쪽의 위치 목록과 건수, 촘촘한 행|
|[박스히어로](https://www.boxhero.io/ko)|왼쪽 목록, 오른쪽 상세|
|[Zoho Inventory](https://www.zoho.com/inventory/warehouse-management/)|짙은 옆 메뉴, 할 일 건수를 위에 두는 첫 화면|
|[Dynamics 365 출고 작업량](https://learn.microsoft.com/en-us/dynamics365/supply-chain/warehousing/outbound-workload-visualization)|단계별 작업량 막대|

공개된 제품 소개, 예제, 문서의 화면만 보았다. 로그인이 필요한 실제 시스템은 확인하지 못했다. 배치 방식만 참고했고 그림과 코드는 가져오지 않았다.

## 3. 디자인 규칙

- **색**: 짙은 남색 메뉴, 흰 작업 영역, 연회색 바탕에 파랑 하나를 기본 색으로 쓴다. 초록, 주황, 빨강은 상태에만 쓴다. 재고 구성은 빈 수량 `#159a86`, 할당 `#2f66d0`, 보류 `#d07a1c`이며 색각 이상 구분 검사를 통과했다.
- **글자**: Pretendard, 본문 14px, 목록 13px. 숫자는 자릿수 폭을 맞춰 오른쪽 정렬하고 0은 `-`로 적는다.
- **목록과 상세**: 반입, 적치, 출고가 같은 틀을 쓴다. 줄을 고르면 오른쪽에 상세가 열리고 처리할 단계의 입력 칸이 펼쳐진다. 이때 목록에서는 상세에 나오는 수량 열을 접는다.
- **처리 전 확인**: 수량을 입력하면 구획별 보유, 할당, 보류가 어떻게 바뀌는지 표로 보여 준다. 거절되면 입력 칸 위에 이유와 코드를 표시한다.
- **메뉴**: 지금 메뉴를 모두 유지하고 입고, 출고, 재고, 관리로 묶었다. 첫 화면은 현황이다.

그린 화면은 현황, 반입, 적치, 출고, 예외 처리, 재고·가용량, 보류의 7개다. 실사 증빙, 기준정보, 업무일, 감사 이벤트, 시나리오, AI 제안은 메뉴만 있다.

## 4. 확인

|확인|기대|실제|
|---|---|---|
|지시보다 많은 피킹 500, 범위 밖 실사, 빈 수량을 넘는 보류|`TASK_LIMIT`, `COUNT_VARIANCE`, `FREE_QTY`|일치|
|부족 신고, 등록, 승인, 확정을 두 사용자로 처리|끝까지 처리|일치|
|파손 처분, 보류와 해제, 출고 지시 등록, 주문 취소|처리되고 음수 재고 0건|일치|
|명령을 무작위로 4,576회 실행하고 매번 보유 합계, 할당 합계, 음수 검사|불일치 0건|0건|
|조회 사용자|입력 폼 0개, 등록 버튼 사용 불가|일치|
|폭 390, 820, 1100, 1440|페이지 가로 넘침 0, 스크립트 오류 0|0|

무작위 실행 중 쓸 수 있는 구획이 없을 때 할당 화면이 멈추는 시안의 결함을 찾아 고쳤다. 좁은 폭에서는 목록, 표, 탭 안에서 옆으로 민다. Chromium에서만 확인했고 `file://`로도 열린다. 제품 코드를 바꾸지 않아 `bin/check.rb`는 실행하지 않았다. 화면 읽기 프로그램, 실제 휴대 단말, 실제 사용자 시험과 독립 검토는 하지 않았다.

## 5. 시안에서 단순하게 한 것

- 줄 하나에 상품 하나다. 로트와 검수 회차는 나타내지 않았다.
- 분실 실사, 오피킹 처분, 부족 담당자 지정, 이동 반입예정, 반입예정 수정은 없다.
- 상품, 거래처, 수량은 모두 지어낸 예시다.
- 전표 번호를 미리 채운다. 지금 제품은 사용자가 입력하며, 번호 규칙은 정해진 것이 없다.
- 처리 전 확인은 화면 계산이다. 구현할 때는 서버가 준 수량만 쓰고 판정은 지금처럼 엔진이 한다.

## 6. 정할 것

1. 이 방향으로 제품 화면을 바꿀지. 바꾼다면 공통 틀(메뉴, 상단, 테마)과 출고 화면부터 시작하는 것을 제안한다.
2. 첫 화면을 현황으로 둘지. 단계별 대기를 집계하는 조회가 새로 필요하고 비용은 측정하지 않았다.
3. 전표 번호를 시스템이 제안할지.

위키 참조: 운영지침·지식 지도 / 갱신: 개발현황·미결사항·log, 작업 일지. 업무 주제 페이지는 정책 변경이 없어 영향 없음.
