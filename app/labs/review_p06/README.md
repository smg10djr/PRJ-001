# P05-A~E·P06 독립 검토 반례 (Claude)

[검토서](../../../docs/70-review/claude/PRJ-001-P06-Design-Review-001.md)의 실행 근거다. 업무 소스·DDL·기존 시험은 바꾸지 않았고, 모두 SQLite 메모리 DB에서 실행한다.

|파일|내용|명령 (app/prj001에서)|
|---|---|---|
|counterexamples_test.rb|fixed_* 2건: 지난 R01~R05가 ADR-DEV-007대로 막히는지 확인. cx_* 5건: 145f45f에서 **관찰된 문제 동작**을 단언|`LANG=C.UTF-8 ruby ../labs/review_p06/counterexamples_test.rb --seed 1234`|
|bench_history_145f45f.out.md|`../labs/review_p05/bench_history.rb`를 145f45f에서 다시 실행한 결과|`LANG=C.UTF-8 ruby ../labs/review_p05/bench_history.rb`|

cx_* 시험이 실패하면 해당 문제가 수정된 것이다. 수정 후 기대 동작으로 바꾸어 회귀 시험으로 옮긴다.
