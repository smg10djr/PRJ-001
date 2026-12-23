---
project: PRJ-001
id: ADM-01-RESULT
status: implemented
date: 2026-12-24
scope: 전역 관리자 유지 기준과 서버 복구 명령
---
# ADM-01 전역 관리자 복구 절차 결과

[결정](../30-decisions/ADR-DEV-029-Admin-Recovery.md) · [독립 검토](../70-review/claude/PRJ-001-ADM-01-Review-001.md) · [권한관리](../wiki/업무/권한관리.md)

**판정: 마지막 전역 관리자는 중지할 수 없고, 쓸 수 있는 관리자가 없으면 서버 명령으로 복구할 수 있다.** 엔진, DDL, 트리거, 기존 검산은 바꾸지 않았다. 운영 서버에서의 실행과 실제 외부 인증 계정은 미검증이다.

## 1. 변경 전 상태

- 자기 중지를 거절하므로 한 명씩 처리하면 마지막 관리자는 남았다. PostgreSQL에서 두 관리자가 서로를 동시에 중지하면 둘 다 중지될 수 있었다.
- 관리자가 모두 중지되면 되살릴 방법이 없었다. `bin/wms_bootstrap`은 사용자가 한 명이라도 있으면 거절한다.
- PostgreSQL에서 권한 부여와 계정 중지가 겹치면 중지된 계정에 권한이 남았다(독립 검토에서 발견, 이전 main에도 있던 결함).

## 2. 바뀐 동작

- 중지, 재활성화, 권한 부여는 PostgreSQL에서 두 계정의 행을 먼저 잠근다.
- 중지 뒤 ACTIVE 전역 관리자가 2명 미만이면 경보 `FEW_ACCOUNT_ADMINS`를 남긴다. `bin/wms_account_admin_status`는 2명 미만이면 종료코드 1이다.
- 재활성화와 복구는 남아 있는 권한을 회수한다.
- 새 명령 `bin/wms_admin_recover`는 새 관리자를 만들거나 중지된 사용자를 되살리고 감사 행과 경보 `ADMIN_RECOVERED`를 남긴다.

## 3. 복구 순서

1. 실행 중인 서버의 `WMS_ACCOUNT_ADMINS`를 확인하고 새 관리자의 `[issuer, subject]`를 넣는다. 못 쓰는 신원은 뺀다.
2. 같은 환경변수로 `app/wms`에서 `ruby bin/wms_admin_recover --issuer ISS --subject SUB --operator 사번`을 실행한다.
3. 서버를 다시 시작한다.
4. 새 관리자로 못 쓰는 계정을 중지하고 두 번째 관리자를 만든다. 두 번째 관리자의 신원도 설정에 넣고 다시 시작한다.
5. `ruby bin/wms_account_admin_status`가 `active=2` 이상인지 확인한다.

4단계의 계정 중지와 생성은 화면이나 명령이 아직 없어 Rails 콘솔에서 `Wms::UserAdmin`을 불러야 한다.

|거절 코드|뜻|
|---|---|
|`ADMIN_EXISTS`|설정에 있는 ACTIVE 관리자가 있다|
|`NOT_CONFIGURED`|새 신원이 설정에 없거나 설정 형식이 틀렸다|
|`NOT_BOOTSTRAPPED`|최초 관리자를 등록한 적이 없다|
|`OPERATOR`, `FIELDS`, `RESERVED`|실행자 표시, 신원, 예약 신원 오류|

## 4. 변경 파일 (`app/wms`)

`lib/wms/user_admin.rb`, `lib/wms/global_authority.rb`, `bin/wms_admin_recover`(신규), `bin/wms_account_admin_status`, `README.md`, `test/lib/wms/account_admin_test.rb`, `test/pg/pg_rails_concurrency.rb`

## 5. 검증

|시험|기대|실제|
|---|---|---|
|R01 새 관리자 생성|감사 1행, 권한 0건, 이어서 계정 관리 가능|통과|
|R02, R08 중지된 계정의 복구와 재활성화|ACTIVE, 남은 권한 회수|통과|
|R03 관리자가 있음, 설정에 없는 신원, 잘못된 입력과 설정|거절, 변경 0건|통과|
|R04 두 번째 복구, 최초 등록 전 복구|`ADMIN_EXISTS` / `NOT_BOOTSTRAPPED`|통과|
|R05 감사 저장 실패|전부 롤백, 경보 없음|통과|
|R06 서로 동시에 중지 (PostgreSQL)|한쪽만 성공, 1명 남음|통과|
|R07 동시에 복구 (PostgreSQL)|한쪽만 성공|통과|
|R09 2명에서 1명으로 중지|경보 1건, 일반 사용자는 없음|통과|
|R10 두 명령의 실제 실행|종료코드 일치, 출력에 신원 값 없음|통과|
|R11 권한 부여와 중지가 겹침 (PostgreSQL)|새 권한도 회수|통과|
|R12 사용자 생성과 복구가 겹침 (PostgreSQL)|둘 다 성공, 번호 다름|통과|

`ruby bin/check.rb`를 단계별로 나눠 실행했고 모두 PASS다.

- 검토 반영 뒤: SQLite rails 609건 12,889단언, `mvp_system` 1건 66단언, PostgreSQL 16(로컬) pg_rails 묶음 28건 231단언(`bin/rails test`로 직접 실행).
- 검토 반영 전: SQLite 엔진 21단계(a7 180건, EX-007 28표 78행, 불변식), pg_engine 50건 691단언. 이 작업은 엔진 파일을 바꾸지 않았다.
- `python3 tools/inbound.py check` PASS.
- PR 117을 합친 뒤의 전체 검사는 PR의 CI에서 확인한다. 로컬에서는 다시 실행하지 않았다.
- 미실행: PostgreSQL 실험 묶음 sv03_pg, sv05_pg, sv06_pg(관련 코드 변경 없음).

SQL 원칙: 잠금은 계정 두 행만 번호 순서로 읽는다(SQL-01, 07). 원장 조회는 없다.

## 6. 남은 일

- 서버 접근 통제와 경보를 받을 채널은 운영에서 정한다.
- 실제 관리자 계정과 외부 인증기관은 AUTH-05에서 정한다.
- 계정 관리 화면은 없다.

Wiki: 운영지침과 지식 지도를 참조했다. 권한관리, 미결사항, 개발현황, 로드맵, 확정문서, log를 갱신했다.
