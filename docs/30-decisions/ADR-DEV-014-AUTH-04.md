---
id: ADR-DEV-014
status: approved
scope: AUTH-04 D6-D15
date: 2026-12-17
---
# ADR-DEV-014 · 권한 모델 구현 결정 D6~D15

[D1~D5](ADR-DEV-013-AUTH-Policy.md) · [AUTH-02 물리 설계](../25-model/PRJ-001-AUTH-02.md) · [AUTH-03 엔진 연결](../20-spec/PRJ-001-AUTH-03.md) · [Claude 독립 검토 AU-01~10](../70-review/claude/PRJ-001-AUTH-02-Design-Review-001.md) · [착수 전 결정표](../50-results/PRJ-001-AUTH-04-readiness.md) · [구현 작업서](../40-tasks/PRJ-001-AUTH-04.md)

2026-12-17 프로젝트 책임자가 결정표의 D6~D15를 모두 승인했다("승인 요청한 것 모두 승인"). 아래가 승인 내용이며 AUTH-04 구현의 근거다. D1~D5는 그대로 유효하고, 서로 다르면 이 문서가 우선한다.

## 결정

|번호|승인 사항|구현 기준|
|---|---|---|
|D6|권한 3개 표를 실제 SQLite에 구현|WMS_USER, SCOPE_GRANT, AUTH_AUDIT를 `app/prj001/db/16_auth.sql`로 추가한다. 통합 ERD 업무 엔터티는 32개를 유지한다.|
|D7|AUTH_AUDIT.DOC_REQUEST_ID 추가|BE_DOC_REQUEST FK. 최초 성공(COMMAND_COMMITTED)과 재현(REPLAY_ALLOWED)은 명령과 전표 중 정확히 하나를 참조한다. 전표 최초 성공은 부분 UK로 1건.|
|D8|COUNT_EVIDENCE.APPROVED_GRANT_ID 추가|승인 UPDATE에서 approved_by와 함께 고정한다. (approved_grant_id, approved_by, warehouse_id, owner_id)는 SCOPE_GRANT의 대응 UK를 참조한다. 소비 UPDATE 조건에도 넣는다.|
|D9|엔진 호출 계약을 ExecutionPolicy로 변경|authorize 자리에 요청 단위 정책 객체를 넘긴다. begin_attempt!, authorize_replay!, record_replay!, record_success!, verify_approval!을 엔진 트랜잭션 안에서 호출한다. 성공 근거 저장 실패는 업무 전체 롤백이다.|
|D10|보호 트리거 6개 미채택|트리거를 추가하지 않는다(ADR-DEV-004 유지). 대신 쓰기 경로 제한, REPLACE·DELETE 금지 정적 시험, 변경 탐지 뷰 v_auth_errors, 백업·복구 시험을 둔다. 직접 DB 쓰기를 DB가 막지 못한다는 한계를 인정하고 PostgreSQL(P07)에서 DB 권한으로 보완한다.|
|D11|계정 중지 시 활성 권한 전체 회수|한 트랜잭션에서 WMS_USER DISABLED, 미회수 SCOPE_GRANT 전부 회수, 회수·중지 감사를 기록한다. 재활성화는 권한을 되살리지 않고 새 부여만 허용한다.|
|D12|예약 회수 제외|회수 시각은 서버 현재 시각만 쓴다. 미래·과거 시각 지정, 소급 수정은 지원하지 않는다.|
|D13|인증 전환 후 최초 실행자 미확인 명령의 재전송 차단|공용 토큰 모드(legacy)는 현행 SC-04를 유지한다. 사용자 인증 모드(user)에서는 최초 성공 감사 행의 실행자와 범위가 현재 사용자와 같아야 저장 결과를 반환한다. 근거가 없으면 403이다. 두 모드 모두 재실행과 가상 근거 생성을 금지한다.|
|D14|외부 사용자 인증 연동 구조 채택|Rails는 검증기 인터페이스로 (issuer, subject)를 받아 WMS_USER에 매핑한다. 자동 가입과 공용 토큰 대체 경로는 없다. 실제 인증기관 선정과 키 관리는 AUTH-05에서 정한다. AUTH-04는 시험용 검증기만 둔다.|
|D15|최초 관리자 1명 단회 등록|서버 운영 명령으로 한 번만 실행한다. 확인된 외부 계정 1명을 등록하고 지정한 창고·화주 쌍에 USER_ADMIN을 부여한다. 부여자는 생성과 동시에 중지된 시스템 계정이다. 두 번째 실행은 DB 부분 UK로 거절한다. 일반 사용자의 자기 부여와 자기 관리를 금지한다.|

## 구현 세부로 함께 정한 것

D6~D15를 구현하려면 필요하므로 같은 승인 범위로 기록한다. 범위를 넓히는 새 정책은 아니다.

- AUTH_AUDIT.kind에 BOOTSTRAP, USER_CREATED, USER_DISABLED, USER_ENABLED를 추가한다(D11·D15의 기록 대상). 일반 조회 로그인 ACCESS는 넣지 않는다(AU-07, 영구 근거와 일반 로그 분리). REPLAY_ALLOWED와 DENIED는 일반 로그 성격이며 보존기간은 별도 결정한다.
- 역할 USER_ADMIN을 역할 표(D2, 코드 관리)에 추가한다. 사용자 생성·중지·재활성화와 부여·회수를 할 수 있다. 부여·회수는 관리자가 USER_ADMIN을 가진 창고·화주 쌍에서만 가능하다.
- 정책 버전은 `auth-v1:<역할 표 SHA-256 앞 12자>`로 감사 행에 남긴다.
- 신규 user_id는 기존 count_evidence의 counted_by·approved_by 최댓값보다 크게 발급한다. 과거 숫자 행위자를 사용자에 연결하지 않는다(AU-08).
- 승인 근거가 없는 기존 APPROVED 증빙(approved_grant_id NULL)은 DB에 남기되 user 모드에서 소비할 수 없다. 취소 후 새 관측·승인으로 처리한다(ADR-DEV-011 소급 발급 금지).
- 엔진은 기존 lambda authorize를 시험·legacy용 어댑터로 감싼다. Rails user 모드는 반드시 Wms::ExecutionPolicy를 넘기고, 이를 시험으로 고정한다.

## 범위 밖

실제 인증기관 선정과 키 운영(AUTH-05), 관리자 계정 분실 복구 절차, 개인정보 보존기간과 가명화(AU-07 법무 판단), AI 채널 실제 연결, 증빙 등록·승인 HTTP 경로와 화면, PostgreSQL 잠금·경합(P07, AT18), 운영 데이터 이관 실행. 보호 트리거 재검토는 새 ADR이 있어야 한다.

## 결과

- 통합 ERD 32개 유지. 새 표는 없고 D7·D8 두 열만 늘어난다. EX-007 28표·78행은 바뀌지 않아야 한다. 바뀌면 원인을 먼저 보고한다.
- 영구 스키마 변경 근거는 이 ADR이다. `app/prj001/db/15_count_evidence.sql` 수정과 `16_auth.sql` 추가 시 편집 훅이 확인을 물으면 이 ADR을 근거로 승인한다.
- 설계 초안과 격리 검사: [16_auth.draft.sql](../../app/labs/auth04/16_auth.draft.sql), [check.py](../../app/labs/auth04/check.py) 23건 통과(SQLite 3.53.1, 메모리 DB). 앱 소스·DDL은 아직 바꾸지 않았다.
