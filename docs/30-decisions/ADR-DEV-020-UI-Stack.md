---
project: PRJ-001
id: ADR-DEV-020
status: approved
date: 2026-12-18
scope: UI technology selection
---
# WMS 화면 개발 표준

2026-12-18 사용자 결정으로 Rails 8, Hotwire, daisyUI, AG Grid Community, ViewComponent를 PRJ-001 화면 개발 표준으로 확정한다. ViewComponent는 첫 공통 화면부터 적용한다.

| 기술 | 담당 범위 |
|---|---|
| Rails 8 | 인증·권한 확인, 업무 엔진 호출, 조회와 ERB 렌더링 |
| Hotwire | Turbo로 변경된 화면 영역을 갱신하고 Stimulus로 입력 전환, 중복 실행 방지와 그리드 생명주기를 관리한다. |
| daisyUI | Tailwind CSS 기반 입력란, 버튼, 단계 표시, 상태와 오류의 시각적 표현 |
| ViewComponent | 재사용하는 화면 단위를 Ruby 클래스와 템플릿으로 정의하고 상태별로 테스트한다. |
| AG Grid Community | 상품·재고·원장 등 정렬과 필터가 필요한 목록에 사용한다. 대량 목록은 서버에서 권한과 조회 범위를 확인하고 블록 단위로 반환한다. |

## 구현 기준

- 공통 표시 구성은 app/wms/app/components에 둔다. 데이터 조회와 재고 판정은 서비스와 엔진에서 수행하고 컴포넌트에는 화면에 필요한 결과만 전달한다.
- [반입 시연](../40-tasks/PRJ-001-DEMO-01.md)에서는 수량 입력, 단계 상태, 결과 요약과 오류를 공통 컴포넌트로 구성한다. 소량의 단계별 결과는 HTML 표로 표시할 수 있다.
- 그리드의 최초 연결과 재연결 시 인스턴스가 중복되지 않도록 한다. Enterprise 전용 기능은 채택 범위에서 제외한다. [SQL 개발 원칙](../20-spec/PRJ-001-SQL-Principles.md)과 [P09 엔진 연결 규칙](../40-tasks/PRJ-001-P09.md)을 적용한다.
- 구현 검증은 컴포넌트의 정상·오류 상태, Turbo 갱신 후 중복 요청 방지, 그리드 재연결과 서버 조회 범위를 포함한다.

## 버전과 적용 상태

결정 범위는 기술 선정이다. 기준 커밋 a8e9038의 Rails와 엔진 ActiveRecord는 8.0.2다. Rails 8의 세부 버전 선정과 실제 패키지 설치는 구현 시 두 Gemfile의 호환성과 회귀 결과를 확인해 기록한다.
