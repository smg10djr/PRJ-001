# PRJ-001 개발 현황 대조 결과

2026-12-17 · [기준 커밋](https://github.com/smg10djr/PRJ-001/commit/676d5c70f5b0eac1e8142fb9dd2f34ca2c84af07) · [SQLite CI](https://github.com/smg10djr/PRJ-001/actions/runs/50018037873/job/154184059877) · [분담 계획](../40-tasks/PRJ-001-Next-Plan.md)

GitHub main의 소스·작업서·결과서와 push CI 로그를 대조했다. 기대한 bin/check.rb 9단계 모두 통과했다. 로컬 재실행, 개발자 PC의 변경·브랜치 상태 확인, PostgreSQL 시험은 수행하지 않았다.

- 엔진 실행 수는 a7 143 + precision 5 + reservation 7 + daily 9 + recheck 7 + p06 13 = 184다. Rails 46을 더하면 230이다. 7개 그룹 모두 실패·오류·건너뜀 0건이다. EX-007과 단계별 불변식은 별도 2단계다. a7_test.rb가 count_evidence_test.rb를 이미 포함한다. 신규 시험을 다시 더하지 않는다.
- [EX-007 검사](../../app/prj001/test/sqlite_check.rb)의 28표·78행은 고정 재생 기준이다. [Rails 적재 목록](../../app/wms/lib/wms/engine_schema.rb)은 15_count_evidence를 포함한다. 통합 업무 모델은 기존 28개와 추가 1개로 구분할 것을 제안한다. 과거 기준선과 테스트 기대값을 일괄 변경하지 않는다.
- [실사 확정](../../app/prj001/lib/restrictions.rb)에서 증빙 공급자가 없고 미등록 번호이면 기존 승인 경로가 남는다. [증빙 저장소](../../app/prj001/lib/count_evidence.rb)는 lab_seq와 호출자가 주입한 권한 검사에 의존한다. [P06-B-02 결과](PRJ-001-P06-B-02-result.md)에 따라 D1~D4 구현과 잔여 승인 사항을 분리한다.
- [Rails 경로](../../app/wms/config/routes.rb)의 업무 API는 반입확정 1개다. [P09-01 작업서](../40-tasks/PRJ-001-P09-01.md)에 포함 범위의 기본값 승인 기록이 있다. 개별 기본값 3건을 모두 미승인으로 분류할 근거는 부족하다. P09-02로 확대 적용할 내용은 계약 검토에서 구분한다.
- 변경 범위는 분담 계획, 이 결과서, 진행표, 작업 일지 및 P06-A/B/B-02의 실행 현황 표기다. 정책 승인 상태와 실제 실행 상태를 분리했다. 기능·DB·CI 변경 없음.
