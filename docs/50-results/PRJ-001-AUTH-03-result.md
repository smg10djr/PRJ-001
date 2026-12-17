---
id: PRJ-001-AUTH-03-RESULT
status: review
date: 2026-12-17
---
# AUTH-03 · 연결 경로 검토와 두 연결 실험

소스 기준 fb4d334, 독립 검토 반영 기준 9667064 · [설계](../20-spec/PRJ-001-AUTH-03.md) · [서비스 시험 계획](../40-tasks/PRJ-001-AUTH-03-tests.md)

[기존 SC/ME 결과서](PRJ-001-P06-B-02-SC-result.md)는 엔진 194건과 Rails 46건을 보고했다. 이번에는 소스의 영속 증빙 비교와 두 소비 경로를 정적으로 확인했다. 240건을 다시 실행한 결과로 집계하지 않는다.

## 발견 사항

- Executor#run, ReceiptDocument#run, Documents#run에서 authorize는 업무 트랜잭션 앞에 있다. 실행권 회수와 재전송을 다루려면 내부 재검사가 필요하다.
- Executor#execute와 Documents#transact는 정상 조회와 RecordNotUnique 복구 모두 replay를 호출한다. 현 replay는 payload_hash와 결과 유무를 확인한다. 사용자 소유권은 확인하지 않는다.
- [전표 요청 DDL](../../app/prj001/db/07_documents.sql)의 request_id는 [재고 명령 DDL](../../app/prj001/db/01_schema.sql)의 command_id와 대상이 다르다. 공통 순번을 사용하더라도 FK 대상을 바꿀 수 없다. A02는 별개 저장소에 일부러 같은 번호를 넣은 반례다. 현재 운영 데이터에서 실제 오연결이 발생했다는 주장이 아니다.

## 격리 시험

저장소 루트에서 `python3 app/labs/auth03/check.py`를 실행했다. [재현 코드](../../app/labs/auth03/check.py)는 기존 DDL 7개와 AUTH-02 초안을 읽어 임시 DB 두 개를 만들고 종료 시 제거한다. Python 3.12.16, SQLite 3.55.0, WAL, timeout=0, foreign_keys와 recursive_triggers 사용. 원본 DDL과 앱 DB 변경 0건.

|검사|기대 및 실제|
|---|---|
|A01~02|기존 FK에 전표 번호를 대입하면 명령 미존재 시 FK 오류, 같은 번호의 명령이 있으면 다른 STOCK 결과와 조인된다. 두 반례 재현|
|A03~09|전표 전용 FK 후보에서 같은 번호의 소유자 분리, 둘 다 지정·둘 다 누락·미존재·중복 성공·삭제 거절|
|A10~13|첫 연결이 활성 권한 조회, 둘째 연결이 회수 커밋, 첫 연결의 재현 감사 쓰기는 BUSY_SNAPSHOT. 롤백 후 재조회 0, 재현 감사 0|
|A14~16|첫 연결 BEGIN IMMEDIATE 후 회수 쓰기는 BUSY. 첫 커밋 뒤 회수 성공, FK 오류 0|

16개 검사 통과. A01~02는 잘못된 연결을 재현해야 통과한다. A10~16은 두 연결의 실행 순서를 제어했으며 Rails의 실제 트랜잭션 모드나 운영 잠금 성능을 검증하지 않는다.

```text
A01 SQLITE_CONSTRAINT_FOREIGNKEY
A02 mislinked STOCK
A03 distinct [(1, None, 701), (2, 701, None)]
A04 SQLITE_CONSTRAINT_CHECK
A05 SQLITE_CONSTRAINT_CHECK
A06 SQLITE_CONSTRAINT_FOREIGNKEY
A07 SQLITE_CONSTRAINT_UNIQUE
A08 SQLITE_CONSTRAINT_UNIQUE
A09 SQLITE_CONSTRAINT_TRIGGER
A10 before revoke 1
A11 SQLITE_BUSY_SNAPSHOT
A12 fresh grant 0
A13 stale replay rows 0
A14 SQLITE_BUSY
A15 revoke after commit 1
A16 foreign keys []
SQLite 3.55.0
```

실제 인증·HTTP·엔진 소유권 검사, 장애 복구, 배포 DDL, 기존 전체 회귀 및 PostgreSQL은 미실행이다. 이번 범위가 설계와 격리 검증이므로 실제 구현 이후 AT01~21로 확인한다. 다음 단계는 AUTH-02 물리 후보에 전표 참조를 포함하는 변경과 기존 연결 계약의 독립 검토다.

## 추가 대조

[Claude Code 검토](../70-review/claude/PRJ-001-AUTH-02-Design-Review-001.md)의 python3 app/labs/auth02_review/review_check.py를 별도로 재실행해 26개 중 결함 후보 12, 제약 유지 7, 참고 7을 확인했다. 신규 16건과 합산하지 않는다. 기존 SC-04와 사용자 전환안의 차이, 트리거 금지, 승인 당시 부여 번호 위치를 설계 7절에 반영했다. approved_grant_id 추가, 트리거 채택, 과거 결과 차단은 미승인이다. 실제 Rails 연결의 PRAGMA와 SQL은 미검증이다.

## 변경 파일

- docs/20-spec/PRJ-001-AUTH-03.md
- docs/40-tasks/PRJ-001-AUTH-03-tests.md
- docs/50-results/PRJ-001-AUTH-03-result.md
- app/labs/auth03/check.py
- docs/00-Start.md
- docs/40-tasks/PRJ-001-Prototype-Progress.md
- docs/50-results/PRJ-001-Work-Log.md
