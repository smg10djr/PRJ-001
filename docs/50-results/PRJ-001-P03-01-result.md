# P03-01 · SQLite 실험 결과와 재현 방법

> **과거 실험 기록** · 아래 트리거 포함 실험은 채택되지 않았다. 당시 코드는 [906c341](https://github.com/smg10djr/PRJ-001/tree/906c34176473f78698bf7cb6b4454d6584011593/app/labs/p03_01)에서 볼 수 있다. 현재 기준은 [ADR-DEV-004](../30-decisions/ADR-DEV-004-SQLite-Indexes.md) 및 [인덱스 전용 검증 결과](../50-results/PRJ-001-P03-01-A.md)다.

기준 커밋 f046dfd · [설계와 오류 해설](../40-tasks/PRJ-001-P03-01.md) · [시험 코드](https://github.com/smg10djr/PRJ-001/tree/906c34176473f78698bf7cb6b4454d6584011593/app/labs/p03_01)

기존 실행본은 그대로 두고 app/labs 아래에 무결성 실험과 예약 테스트를 배치했다. 원본 코드 복제 없이 app/prj001을 불러온다. 각 실행은 독립 SQLite DB를 생성한다. 검증 당시 Ruby 3.3, Active Record 8.0.2, SQLite 3.50.3을 사용했다.

```sh
cd app/prj001
bundle install
bundle exec ruby test/a7_test.rb --seed 1234
bundle exec ruby ../labs/be007/reservation_test.rb --seed 1234
bundle exec ruby ../labs/p03_01/verify.rb
bundle exec ruby ../labs/p03_01/extra.rb
```

|시험|기대와 실제|근거|
|---|---|---|
|기존 회귀|74건·514개 검증, 실패·오류·건너뜀 0|[로그](p03_01/baseline.txt)|
|예약·중복·롤백|7건·62개 검증 통과|[로그](p03_01/reservation.txt)|
|오류 직접 입력|기존 DB 허용 27건, 강화 후 허용 0건. 재실행 결과 38행 모두 기존 실습 CSV와 일치|[비교표](p03_01/checks.csv)|
|강화 후 정상 업무|EX-007 20단계, 28개 표 78행, 원장 14행, 사건 11개, 가용 10개. 8개 명령 재전송 후 데이터 불변|[로그](p03_01/run.txt)|
|실패 원복|제어행 누락과 원장 기록 오류의 원복, 재시도, 중복 사전 검사, DDL 실패와 제거 시 데이터 보존 확인|[로그](p03_01/extra.txt)|

기존 74건은 기본 DDL에서 수행했다. 손상 데이터를 의도적으로 주입하는 시험은 강화 후 차단 시험과 분리해야 한다. PostgreSQL 검증과 물리 변경 승인은 남아 있다. 다음 작업은 P03-01-A에서 채택 범위와 이관 방식을 정하는 것이다.
