---
status: review
date: 2026-12-17
---
# AUTH-02 · 격리 SQLite 실행 결과

[정책](../30-decisions/ADR-DEV-013-AUTH-Policy.md) · [단계별 기대 DML](../25-model/PRJ-001-AUTH-02.md) · [DDL](../../app/labs/auth02/auth02.draft.sql) · [재현 코드](../../app/labs/auth02/check.py)

기준 main 269b8ec. Python 3.12.16 표준 라이브러리로 저장소 루트에서 `python3 app/labs/auth02/check.py` 실행. Rails EngineSchema의 파일 7개를 순서대로 :memory:에 적재하고 후보 DDL 추가. 단일 연결, 두 번 실행해 동일한 42개 단언 통과를 확인했다. 실제 앱 DB DML 0건이다.

|검증|기대와 실제|
|---|---|
|T01~07 D1|신규 3표, 계정·부여 중복 및 자기 부여 거절, 다른 화주 근거 거절|
|T08~10 D4|겸직 권한 보유 시에도 등록자 승인과 승인자 실행 거절, 독립 승인 성공|
|T11~17 D3|부여 13 회수 후 23으로 재부여해도 기존 501 거절. 취소·새 증빙 502 승인|
|T18~22 D4·D5|롤백 시 현재고·원장 100, 보류 유지, 명령·사건·성공 근거·소비 0. 재시도 부모 710으로 성공|
|T23~29 D5|재전송 성공, 다른 사용자와 본문 거절. 수정·삭제·REPLACE·중복 최초 성공 거절|
|T30~34 D2~D4|별도 SAVEPOINT에서 MISSING 권한 판정만 검사. 전용 역할, 승인자 분리, 정상 허용, 부적합 증빙 및 재부여 거절. 해당 분기는 롤백|
|T35~42 D1·D5|신원 변경과 과거 부여 삭제 거절. 정지 후 결과 비공개. 최종 현재고·원장 90, 보류 0, 명령 1, 사건 3, 최초 성공 1, 소비 1. FK·보류 검산 오류 0|

34 → 37은 sqlite_ 내부 표를 제외한 실제 실험 표 개수다. [통합 ERD](../25-model/PRJ-001-Integrated-ERD-v2.5.md)는 설계 대상 29 → 32개다. EX-007 입력과 기존 자동 생성 문서는 변경하지 않았다.

## 실제 출력

```text
T01 added tables 3
T02 FK and recursive triggers (1, 1)
T03 duplicate subject rejected
T04 self grant rejected
T05 duplicate grant rejected
T06 other owner None
T07 cross scope audit rejected
T08 self approval with role False
T09 independent approval True
T10 approver executes with role SEPARATION
T11 revoked OLD_GRANT
T12 reopen rejected
T13 current approval grant 23
T14 old evidence after regrant OLD_GRANT
T15 no writes to stock (100, 100, 1, 0, 0, 0, 0)
T16 cancel 1
T17 new approval True
T18 rollback request FAULT
T19 rollback facts (100, 100, 1, 0, 0, 0, 0)
T20 evidence restored APPROVED
T21 counter also executes OK
T22 parent event 710
T23 replay OK
T24 other actor NOT_ORIGIN
T25 different body CONFLICT
T26 overwrite approval rejected
T27 delete command origin rejected
T28 replace origin rejected
T29 duplicate command origin rejected
T30 count role alone cannot dispose False
T31 missing approver cannot execute False
T32 missing valid grant True
T33 missing purpose mismatch or used False
T34 missing old approval after regrant False
T35 identity reassignment rejected
T36 delete original grant rejected
T37 disabled replay NO_GRANT
T38 final facts (90, 90, 0, 1, 3, 1, 1)
T39 origins [(501, 13), (502, 23)]
T40 restriction errors 0
T41 foreign keys []
T42 integrity ok
SQLite 3.55.0 tables 34 37
audit [('APPROVAL_COMMITTED', 2), ('APPROVER_RECHECK', 1), ('CANCELLED', 1), ('COMMAND_COMMITTED', 1), ('DENIED', 8), ('GRANTED', 8), ('REGISTERED', 2), ('REPLAY_ALLOWED', 1), ('REVOKED', 1)]
```

## 한계 및 다음 검증

고정 키·시험용 본문 식별자와 모의 인증을 사용했다. Ruby 엔진의 요청 해시, 인증 토큰, 정책 파일 배포, 영구 백업, 다중 연결 경합 및 처리량은 검증하지 않았다. T18은 성공 쓰기 직후 명시적 롤백이며 프로세스 중단 복구 시험이 아니다. MISSING은 권한만 검증했고 실제 감모 차감은 실행하지 않았다. 앱 소스·CI를 변경하지 않아 기존 ruby bin/check.rb는 미실행이다. 다음 작업은 후보 DDL, 연결 설정 및 이관·복구 방식의 독립 검토다.

## 변경 파일

- docs/30-decisions/ADR-DEV-013-AUTH-Policy.md
- docs/25-model/PRJ-001-Integrated-ERD-v2.5.md
- docs/25-model/PRJ-001-AUTH-02.md
- docs/50-results/PRJ-001-AUTH-02-result.md
- app/labs/auth02/auth02.draft.sql
- app/labs/auth02/check.py
- docs/00-Start.md
- docs/40-tasks/PRJ-001-Prototype-Progress.md
- docs/50-results/PRJ-001-Work-Log.md
