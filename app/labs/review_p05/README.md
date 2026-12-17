# P05 독립 검토 반례 (Claude)

[검토서](../../../docs/70-review/claude/PRJ-001-P05-Design-Review-001.md)의 실행 근거다. 기존 업무 소스·DDL·테스트는 바꾸지 않는다. 모두 SQLite 메모리 DB에서 실행한다.

|파일|내용|명령 (app/prj001에서)|
|---|---|---|
|counterexamples_test.rb|반례 6건과 정상 차단 확인 2건. 각 시험은 fbe369c에서 **관찰된 동작**을 단언한다|`LANG=C.UTF-8 ruby ../labs/review_p05/counterexamples_test.rb --seed 1234`|
|bench_history.rb|구획·확보 원장 이력 길이별 STOCK_DEALLOCATE 시간과 SQL 수|`LANG=C.UTF-8 ruby ../labs/review_p05/bench_history.rb`|
|precision_limit.rb|정수 12자리 한계에서 SQLite REAL 합계와 ROUND 비교|`ruby ../labs/review_p05/precision_limit.rb`|
|*.out.md|위 두 측정의 실행 결과|-|

cx_* 시험이 실패하면 해당 문제가 수정되었다는 뜻이다. 수정 후에는 기대 동작으로 바꾸어 회귀 시험에 옮긴다.
