---
project: PRJ-001
id: P07-C-prompt
status: record
date: 2026-12-18
---
# P07-C 지시 기록 (클라우드 스레드, 로컬 지시문 아님)

[지시문 모음](PRJ-001-Prompt-Index.md) · [작업서 P07](PRJ-001-P07.md) · [시험 계획](PRJ-001-P07-tests.md) · [P07-B 결과](../50-results/PRJ-001-P07-B-result.md)

2026-12-18 13:50 KST. PR 28(P07-B) 독립 검토(병합 가능, Critical·High·Medium 없음, Low 2건, L3 문구 정정)에 사용자가 "추천대로"라고 답했다. 코디네이터가 스레드 "Implement P07-A PostgreSQL port"에 전달한 지시 요지:

1. PR 28을 main에 병합한다.
2. L3를 "엔진 입력 검사로 막고, 엔진 밖 직접 SQL의 날짜 절단은 수용"으로 닫는다. 미결사항의 "CHECK 재도입" 선택지는 효과가 없다(PostgreSQL에서는 형 변환이 CHECK보다 먼저 시각을 자른다)로 정정한다.
3. P07-C(두 세션 경합 시험)를 시작하고 검토 Low를 함께 처리한다.
   - L-1 `bin/check.rb`의 `--only` FAIL 분기를 시험한다.
   - L-2 SQLite 3.38 거절 시험을 SQLite 작업에서도 실행한다.
4. 지시 기록을 docs/40-tasks/에 저장하고 Prompt-Index를 갱신한다. P07-C PR은 병합하지 않고 올려서 알린다.

착수 확인(ADR-DEV-018 "Q18·Q19의 서비스 변경은 해당 단계 착수 시 변경 파일 목록을 다시 확인"): 2026-12-18 14:06 KST 사용자가 확인 카드에서 **"세 곳 모두 진행"**을 골랐다.

|변경|파일|내용|
|---|---|---|
|Q6 병행 시험 스위치|`app/prj001/lib/business_engine.rb`|`PRJ001_PERIOD_LOCK=share`일 때만 업무일 행을 `FOR SHARE`로 잠근다. 기본값은 `FOR UPDATE`|
|Q19|`app/wms/lib/wms/execution_policy.rb`|승인자 재확인의 권한 행 읽기에 PostgreSQL `FOR SHARE`|
|Q18|`app/wms/lib/wms/user_admin.rb`|같은 issuer+subject만 `USER_EXISTS`, 번호 충돌은 새 번호로 재시도(DDL 변경 없음)|

유지 조건(P07-A·B와 같음): `app/prj001/db/*.sql`·기존 시험 기대값·실시간 검산 불변, 트리거·마이그레이션 없음, 영구 스키마 변경 없음, SQLite와 PostgreSQL 결과를 따로 보고, sleep으로 판정하는 시험 없음.
