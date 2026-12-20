# review_p09_04 · P09-04 독립 검토 반례 (Claude)

기준 커밋 `c44188c`(브랜치 `p09-04-ui-stack`). 업무 소스·설계서·DDL·기존 시험은 고치지 않는다. 시험마다 `WmsTestDatabase`가 만드는 임시 SQLite 파일을 쓰고 끝나면 지운다. `bin/check.rb`에 넣지 않는다(`cx_*`는 관찰된 문제를 단언하므로 고치면 실패한다).

| 파일 | 내용 | 실행(`app/wms`에서) |
|---|---|---|
| `counterexamples_test.rb` | `cx_02`, `cx_05`, `cx_06` 문제 관찰 3건, `fixed_01`·`fixed_03`·`fixed_04`·`fixed_07`(R-01·R-03·R-04·R-06 수정 확인, 정규 시험 L12~L14·U11·`sql_insert_test`로도 옮김), `ok_01`~`ok_06` 공격 차단 6건 | `ruby -Itest ../labs/review_p09_04/counterexamples_test.rb` |
| `scale_measure.rb` | 조각 쪽 조회·가용량 뷰·증빙 목록의 SQLite 규모 신호(임시 파일 DB, 외래 키 OFF 대량 삽입) | `ruby ../labs/review_p09_04/scale_measure.rb` |

- 규모 수치는 SQLite 신호다. PostgreSQL 실행계획·성능은 SQL-10·12에 따라 P08에서 확인한다.
- 문제가 고쳐지면 해당 `cx_*`를 기대 동작 단언으로 바꿔 `fixed_*`로 이름을 바꾸고 `app/wms/test`의 정규 시험으로 옮긴다.
