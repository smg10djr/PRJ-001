# PRJ-001-P06 · 통합 검증 결과

2026-12-17 · 기준 [79f25d3](https://github.com/smg10djr/PRJ-001/commit/79f25d343919c2e7b807c4b6b8de6ec33f90e07d) · [시험 기준](../40-tasks/PRJ-001-P06.md) · [신규 코드](../../app/prj001/test/p06_test.rb) · [통합 실행기](../../app/prj001/bin/p06.rb)

GitHub 기준 파일 82개와 실행 사본의 내용 일치를 확인했다. Ruby 3.3.14, Active Record 8.0.2, SQLite 3.50.3에서 app/prj001 기준 `ruby3.3 bin/p06.rb`를 실행했다. **151건, 검증 1,975개 통과**. 신규 8건은 시드 17·61·701에서도 각각 317개 검증을 통과했다. 반복 실행 횟수는 합산하지 않았다.

## P06-02 실물·확보 대조

|실행 직후|장부 보유|열린 확보|가용|누적 출하|
|---|---:|---:|---:|---:|
|70 피킹 후 10 부족|90|70|0|0|
|장부 20에 실사 10, 감모 10|80|70|10|0|
|10 추가 확보 및 재피킹|80|80|0|0|
|60 출하, 불합격 5 재합격, 5 복귀와 감량|20|15|5|60|
|잔여 15 출하|5|0|5|75|

불합격분이 남은 상태에서 16 복귀는 거절됐다. 최종 검수 잔량과 미처리 불합격은 0이다. 최종 출하 재전송 전후 모든 테이블이 동일했다. 실사는 시험용 승인 콜백을 사용했다.

## 나머지 결과

- P06-01 정상 경로는 사건 11개, 통합 원장 14행, 최종 재고 10과 출하 80이 일치했다. 마감 후 기존 20건 재전송도 무변경이었다.
- P06-03 과다 지시와 두 번째 원장 행 장애 후 모든 테이블이 요청 직전과 일치했다. 첫 피킹 50은 남았고 두 번째 명령 재실행 후 80이 됐다.
- P06-04·08 타 주문·미피킹 출하와 타 화주·타 상품 할당을 거절했다. 후자의 예외는 ActiveRecord::RecordNotFound다. API 연결 시 외부 응답 매핑이 필요하다. 시험 작성 중 타 구획 2개를 추가한 자료에 3개 구획 전용 EX-007 비교기를 적용해 형상 불일치가 발생했다. 확장 시험은 구획 ID별로 80·0·0을 대조하고 정상 경로의 원본 비교기는 유지했다.
- P06-05 기초 100 + 반입 50 − 출하 30 = 120을 확인했다. 격리된 시험 DB에서 보관 잔량을 115로 바꾼 뒤 동일 키로 대사를 두 번 실행했다. OPEN 1건, 차이 +5, 현재고 115 유지와 핵심 재고 데이터 해시 불변을 확인했다.
- P06-06·07 첫 거래의 원장 삽입 직후 다른 연결에서 미커밋 변경은 보이지 않았다. 두 번째 쓰기는 경합으로 실패했고 명시적 재시도 후 예약은 가용 부족으로 거절, 피킹은 기존 구획과 확보를 재사용했다.

## 통합 실행 로그 발췌

```text
Running test/a7_test.rb
115 runs, 1294 assertions, 0 failures, 0 errors, 0 skips
Running test/precision_test.rb
5 runs, 184 assertions, 0 failures, 0 errors, 0 skips
Running ../labs/be007/reservation_test.rb
7 runs, 62 assertions, 0 failures, 0 errors, 0 skips
Running ../labs/p03_04/integrity_test.rb
9 runs, 35 assertions, 0 failures, 0 errors, 0 skips
Running ../labs/review_p05_chatgpt/recheck.rb
7 runs, 83 assertions, 0 failures, 0 errors, 0 skips
Running test/p06_test.rb
8 runs, 317 assertions, 0 failures, 0 errors, 0 skips
PASS P06 SQLite (6 groups)
```

변경 파일은 위 시험 및 실행기, 작업서·결과서, 진행 현황 및 작업 일지다. 업무 로직·물리 스키마 변경 없음. SQLite 기능 검증에 한정하며 PostgreSQL 다중 세션, 운영 규모, 실제 승인·정정, 화면/API는 미검증이다. G1~G4 완료 판정은 보류한다. 다음 후보는 SQLite에서 P09 최소 API와 업무 조회 화면을 연결하는 작업이다.
