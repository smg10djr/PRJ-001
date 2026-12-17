---
project: PRJ-001
id: PRJ-001-Engine-Structure
status: study
engine: A7-v2.6
source: app/prj001, app/wms (branch auth-04, 2026-12-17)
generator: tools/engine_diagrams.py
---
# 재고 엔진 내부 구조도

현재 실행 소스(`app/prj001` 엔진, `app/wms` Rails 앱)를 읽고 그린 설명 그림이다. 설계 결정이나 승인 범위를 바꾸지 않는다. 설계 기준은 [통합 ERD V2.4](PRJ-001-Integrated-ERD-v2.4.md)과 [A7 V2.6](PRJ-001-Inventory-Engine-v2.6.md)이고, 테이블 전체 컬럼은 DDL에서 자동 생성한 [SQLite 스키마 ERD](PRJ-001-SQLite-Schema-ERD.md)를 본다.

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

1. **Rails 앱**은 손님이 적어 온 값 가운데 권한·승인·영업일은 믿지 않고 서버가 직접 만든다(E1). 엔진을 트랜잭션으로 감싸지 않는다(E2).
   - 인증은 `WMS_AUTH_MODE`로 갈린다. `legacy`는 공용 토큰이고, `user`는 검증기가 확인한 토큰을 `wms_user`(ACTIVE)에 매핑해 `Principal`을 만든다. user 모드에는 공용 토큰으로 넘어가는 길이 없고, 검증기가 없으면 503이다.
   - user 모드의 `EngineGateway`는 BUSY 재시도를 포함해 시도마다 새 `Wms::ExecutionPolicy`를 만들어 `authorize:` 자리에 넘긴다. Proc는 넘기지 않는다(E6).
   - 엔진이 오류를 내면 롤백이 끝난 뒤 새 트랜잭션에서 `DENIED` 감사 행 1건을 남긴다(BUSY 제외). 이 기록이 실패해도 응답은 원래 오류다.
2. **트랜잭션 밖 준비**(②~⑤)에서 실패하면 DB에 아무것도 남지 않는다. 승인 해시가 맞지 않는 시나리오 YAML은 여기서 막힌다. ②에서 `authorize`가 `ExecutionPolicy.wrap`을 거쳐 정책 객체가 되고(Proc는 `Legacy`로 감싸져 추가 검사·감사가 없다), ⑤에서 정책의 `call`이 사전 확인을 한다. 결정은 ⑥에서 다시 한다.
3. **하나의 트랜잭션**(⑥~⑫) 안에서 번호표(COMMAND_RECEIPT), 거래 건(WORK_EVENT), 거래내역(STOCK_LEDGER), 잔액(STOCK_SLICE 등)과 **성공·재현 감사 행(AUTH_AUDIT)**이 함께 바뀐다. 커밋 직전 검산(⑪)이나 감사 기록(⑫)이 하나라도 실패하면 번호표까지 모두 취소된다.

### 정책 훅과 호출 순서(AUTH-04, D9·D13)

| 시점 | 훅 | 하는 일 |
|---|---|---|
| ⑤ 트랜잭션 밖 | `call(code, scope)` | 코드와 action 일치, 사용자 ACTIVE, 그 (창고·화주) 쌍에 미회수 부여가 있는지 확인 |
| ⑥ 시도 시작 | `begin_attempt!` | 새 attempt_id. 사용자와 부여를 캐시 없이 다시 읽고 쌍마다 부여 1건을 고정. 없으면 `DENIED` |
| ⑥ 기존 접수 행 | `authorize_replay!` | 해시 비교보다 먼저 최초 실행자 본인인지 확인. 타인·과거 legacy 결과·범위 변경은 모두 `DENIED`(내부 사유 NOT_OWNER·NOT_ORIGIN·SCOPE_CHANGED는 밖에 보이지 않음) |
| ⑥ 재현 끝 | `record_replay!` | `REPLAY_ALLOWED` 감사 1행. 재고·원장은 바꾸지 않음 |
| ⑨ 증빙 명령 | `approval:` = `verify_approval!` | 승인자의 부여·역할·상태 재확인, 승인자≠실행자≠등록자, `APPROVER_RECHECK` 기록 |
| ⑫ 새 명령 끝 | `record_success!` | `COMMAND_COMMITTED` 감사 1행(행위자, 사용한 부여, 명령 또는 전표 번호) |

- 같은 번호표가 동시에 두 번 오면 한쪽이 UNIQUE 충돌을 만난다. 실패한 트랜잭션이 끝난 뒤 **새 트랜잭션**에서 `begin_attempt!` → `authorize_replay!` → 재현 순서를 다시 밟는다. 기존 행이 없으면 재현하지 않고 원래 오류를 낸다.
- 전표 등록 명령은 같은 훅을 `:document` 자원(BE_DOC_REQUEST)으로 부른다. 반입확정 다건은 전표 1건당 `record_success!` 1회이고, scopes는 중복을 뺀 (창고·화주) 쌍이다.
- 증빙을 쓰는 `SHORTAGE_COUNT`·`CHECK_DISPOSE:MISSING`은 저장 증빙을 DB에서 다시 읽어 대조하고, `consume!`이 상태·승인자·`approved_grant_id`·원장 위치가 모두 맞을 때만 UPDATE 1행으로 소비한다.
- 감사 행 13종과 보호 방식: INSERT만 쓰고 REPLACE·DELETE는 금지한다. 트리거는 없고, 변조는 `v_auth_errors`(8검사)로 찾는다(D10).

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

- Rails는 `Wms::EngineGateway` 한 곳에서만 엔진을 부른다. 표는 Rails 마이그레이션이 아니라 `app/prj001/db/*.sql`을 그대로 읽어 만든다(`EngineSchema`). 적재 순서는 …12 → 15(증빙) → 16(권한)이며 15는 16의 `scope_grant`를 참조하므로 항상 함께 올린다.
- `lib/wms`에는 인증(`Authenticator`, `Auth::Verifier`, `TestVerifier`), 권한(`Roles::MAP`, `ExecutionPolicy`, `Grants`, `Audit`), 관리(`UserAdmin`, `EvidenceService`, `Bootstrap`)가 있다. 사용자 관리와 증빙용 HTTP 경로는 없다. 운영 검증기는 정해지지 않아 user 모드는 설정 전까지 503이다.
- DB에는 엔진 7표 외에 증빙(`COUNT_EVIDENCE`)과 권한 3표(`WMS_USER`·`SCOPE_GRANT`·`AUTH_AUDIT`)가 있다. 기존 SQLite 파일은 `app/prj001/bin/auth_upgrade.rb`(`--check` 읽기 전용, `--apply` 백업 후 재구성·실패 시 롤백)로 올린다.
- 시험은 `bin/check.rb` 한 명령이다. `harness.yml`의 `rails`(app/wms)와 `auth`(EB01~09, 업그레이드) 묶음을 포함한다. 권한 설계 격리 실험(`auth02`·`auth02_review`·`auth03`·`auth04`)은 과거 자료로 `app/labs`에 두고 고치지 않는다.
- 일별 대사는 아직 `app/labs/p03_04` 실험이다. 엔진 호출 경로에 들어 있지 않고, 영구 대사 테이블은 승인 전이다.
- SQLite에서 확인한 내용이다. PostgreSQL 잠금·동시성·성능은 P07·P08에서 따로 검증한다.
