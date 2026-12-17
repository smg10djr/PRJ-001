---
project: PRJ-001
id: PRJ-001-Engine-Structure
status: study
engine: A7-v2.6
source: app/prj001, app/wms (main bea9028)
generator: tools/engine_diagrams.py
---
# 재고 엔진 내부 구조도

현재 실행 소스(`app/prj001` 엔진, `app/wms` Rails 앱)를 읽고 그린 설명 그림이다. 설계 결정이나 승인 범위를 바꾸지 않는다. 설계 기준은 [통합 ERD V2.3](PRJ-001-Integrated-ERD-v2.3.md)과 [A7 V2.6](PRJ-001-Inventory-Engine-v2.6.md)이고, 테이블 전체 컬럼은 DDL에서 자동 생성한 [SQLite 스키마 ERD](PRJ-001-SQLite-Schema-ERD.md)를 본다.

## 파일

| 그림 | 보기 (SVG · PNG) | 고치기 (Excalidraw 원본) |
|---|---|---|
| 1. 명령 처리 흐름 | [SVG](engine-structure/01-command-flow.svg) · [PNG](engine-structure/01-command-flow.png) | [excalidraw](engine-structure/01-command-flow.excalidraw) |
| 2. 핵심 테이블 관계 | [SVG](engine-structure/02-core-tables.svg) · [PNG](engine-structure/02-core-tables.png) | [excalidraw](engine-structure/02-core-tables.excalidraw) |
| 3. 시스템 연결 지도 | [SVG](engine-structure/03-system-map.svg) · [PNG](engine-structure/03-system-map.png) | [excalidraw](engine-structure/03-system-map.excalidraw) |

- `.excalidraw` 파일은 excalidraw.com에 끌어다 놓거나 Obsidian Excalidraw 플러그인으로 열어 고친다. 손으로 고친 뒤에는 Excalidraw의 내보내기로 SVG·PNG를 다시 만든다.
- 소스가 바뀌어 처음부터 다시 그릴 때는 `python3 tools/engine_diagrams.py`의 문구를 고치고 실행한다. 이 스크립트가 같은 좌표로 `.excalidraw`와 `.svg`를 함께 쓴다. PNG는 SVG를 브라우저로 찍은 것이다(한글 글꼴 Noto Sans KR).

## 1. 명령 처리 흐름

![명령 처리 흐름](engine-structure/01-command-flow.svg)

핵심은 세 구역이다.

1. **Rails 앱**은 손님이 적어 온 값 가운데 권한·영업일은 믿지 않고 서버가 직접 만든다(E1). 엔진을 트랜잭션으로 감싸지 않는다(E2).
2. **트랜잭션 밖 준비**(②~⑤)에서 실패하면 DB에 아무것도 남지 않는다. 승인 해시가 맞지 않는 시나리오 YAML은 여기서 막힌다.
3. **하나의 트랜잭션**(⑥~⑫) 안에서 번호표(COMMAND_RECEIPT), 거래 건(WORK_EVENT), 거래내역(STOCK_LEDGER), 잔액(STOCK_SLICE 등)이 함께 바뀐다. 커밋 직전 검산(⑪)이 하나라도 틀리면 번호표까지 모두 취소된다.

## 2. 핵심 테이블 관계

![핵심 테이블 관계](engine-structure/02-core-tables.svg)

| 테이블 | 통장 비유 | 무엇을 기록하나 |
|---|---|---|
| COMMAND_RECEIPT | 번호표·영수증 | 요청 한 건. 같은 번호표가 다시 오면 저장된 결과를 돌려준다 |
| WORK_EVENT | 거래 한 건 | 업무 사건. `source_key`가 같은 거래가 두 번 들어오는 것을 막는다 |
| STOCK_LEDGER | 거래내역 한 줄 | 보유 증감(`on_hand_delta`)과 확보 증감(`commitment_delta`) |
| STOCK_SLICE | 계좌 잔액 | 구획(창고·화주·품목·위치·LOT·상태)별 보유량·할당량 |
| STOCK_COMMITMENT | 출금 예약 | 출고행을 위해 잡아 둔 수량. 미할당 → 할당 → 피킹 단계 |
| STOCK_AVAIL_CTRL | 예약 한도 장부 | 구획을 정하지 않은 예약 합계. 모든 재고 명령이 먼저 잠그는 행 |
| STOCK_HOLD | 지급 정지 | 구획에 걸린 보류 수량 |

### 숫자로 따라가기 (반입 10 → 출하 4)

도크 = 반입 구획(RECEIVING), 보관 = 보관 구획(STORAGE), 출하장 = STAGING. "보유/할당"으로 적는다.

| # | 명령 | 원장 leg (보유 · 확보) | 도크 | 보관 | 출하장 | 미할당 예약 | 가용량 |
|---|---|---|---|---|---|---|---|
| 1 | 반입확정 10 | 도크 +10 · 0 | 10/0 | 0/0 | 0/0 | 0 | 0 |
| 2 | 적치 10 | 도크 −10, 보관 +10 | 0/0 | 10/0 | 0/0 | 0 | 10 |
| 3 | 예약 4 | (구획 없음) 0 · 미할당 확보 +4 | 0/0 | 10/0 | 0/0 | 4 | 6 |
| 4 | 할당 4 | 미할당 −4, 보관 구획 확보 +4 (보유 변화 없음) | 0/0 | 10/4 | 0/0 | 0 | 6 |
| 5 | 피킹 4 | 보관 −4·−4, 출하장 +4·+4 | 0/0 | 6/0 | 4/4 | 0 | 6 |
| 6 | 출하 4 | 출하장 −4·−4 | 0/0 | 6/0 | 0/0 | 0 | 6 |

- 1번에서 보유량은 생기지만 반입 구획이라 가용량은 0이다. 적치(2번) 뒤에야 쓸 수 있는 돈이 된다.
- 3번 예약은 "어느 통장이든 4는 쓸 것"이라는 약속이라 가용량만 줄고 잔액은 그대로다. 4번 할당은 그 약속을 특정 통장으로 옮길 뿐이라 가용량이 다시 줄지 않는다.
- 어느 줄에서든 구획 보유량 = 그 구획 원장 보유 증감 합(R1), 구획 할당량 = 그 구획 확보 합(R2)이 성립한다.

## 3. 시스템 연결 지도

![시스템 연결 지도](engine-structure/03-system-map.svg)

- Rails는 `Wms::EngineGateway` 한 곳에서만 엔진을 부른다. 표는 Rails 마이그레이션이 아니라 `app/prj001/db/*.sql`을 그대로 읽어 만든다(`EngineSchema`).
- 일별 대사는 아직 `app/labs/p03_04` 실험이다. 엔진 호출 경로에 들어 있지 않고, 영구 대사 테이블은 승인 전이다.
- SQLite에서 확인한 내용이다. PostgreSQL 잠금·동시성·성능은 P07·P08에서 따로 검증한다.
