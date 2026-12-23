---
name: add-scenario
description: PRJ-001 재고 엔진에 새 업무 시나리오(명령 코드)나 업무 Action을 추가하거나 기존 시나리오 YAML을 바꿀 때 사용한다. FLOWS 계약, 시나리오 YAML, 승인 해시, 시험, bin/check.rb까지 한 번에 진행한다.
---
# 새 업무 시나리오 추가 (app/prj001)

엔진 시나리오는 세 곳이 맞아야 실행된다. 하나라도 어긋나면 `PLAN`, `ORDER`, `UNAPPROVED`로 거절된다.

1. `lib/plan.rb`의 `FLOWS[code] = [사건 유형, 입력 필드, Action 순서, 공개 출력]`
2. `config/scenarios/<code 소문자>.yml` (version 2, inputs = `request_key source_id effective_date` + 입력 필드, steps의 action 순서 = FLOWS)
3. `config/approved.json`의 YAML SHA-256

## 0. 시작 전 (멈춤 조건)

- 근거 정책을 찾는다: ADR-DEV-003(POL-01~10), ADR-DEV-006, ADR-DEV-007, ADR-DEV-008, ADR-DEV-028, 작업서(`docs/40-tasks/`). **승인된 정책이 없으면 구현하지 말고 질문으로 정리해 보고한다.**
- 새 테이블·컬럼·인덱스·제약이 필요하면 멈춘다. `write-adr` 스킬로 제안을 만들고 사용자 승인을 받는다. `app/prj001/db/*.sql`은 승인 없이 고치지 않는다 (훅이 확인을 묻는다).
- `Plan::ACTIONS`에서 재사용할 Action을 먼저 찾는다. 같은 일을 하는 Action을 새로 만들지 않는다 (DP-03).

## 1. 구현

- FLOWS와 ACTIONS 항목을 추가한다. 입력 필드명이 `_qty`로 끝나면 `qty` 타입이 된다.
- 핸들러는 기존 모듈(`business_engine.rb`, `outbound_changes.rb`, `restrictions.rb` 등)의 패턴을 따른다.
  - 잠금 후 수량 검증, 실패 시 `guard(...)`로 사유 코드와 함께 거절한다.
  - `verify`에서 원장 합계 = 현재량, 확보 이력 합계 = 열린 잔량, 미할당 제어량을 **다시 계산**한다. 기존 검산을 줄이거나 끄지 않는다.
  - 수량 비교는 ADR-DEV-005(소수 3자리, BigDecimal)를 따른다.
- YAML을 쓰고 해시를 등록한다. 해시는 CRLF를 LF로 바꾼 내용 기준이다.

```sh
ruby -rdigest -e 'puts Digest::SHA256.hexdigest(File.binread(ARGV[0]).gsub("\r\n","\n"))' config/scenarios/<code>.yml
```

- `approved.json`에 **새 코드의 해시만 추가**한다. 기존 코드의 해시를 바꾸는 것은 승인된 시나리오를 바꾸는 일이므로 사용자 확인 후에만 한다. 시험을 통과시키려고 해시를 고치지 않는다.

## 2. 시험 (요구사항·시험 ID를 시험 이름이나 주석에 적는다)

기존 헬퍼를 쓴다: `snapshot`, `reject(reason){...}` (거절 시 전체 테이블 무변경), `clean` (오류 뷰 4개와 FK 검사가 비어 있음). 예시는 `test/outbound_policy_test.rb`.

반드시 넣을 경우:

|경우|기대|
|---|---|
|정상|업무행·원장·현재량이 기대값, `clean` 통과|
|같은 키·같은 내용 재전송 (T01)|같은 결과, 행 증가 0|
|같은 키·다른 내용 (T02)|`REQUEST_CONFLICT`, 무변경|
|수량 초과·잘못된 참조|사유 코드, 무변경|
|마감된 업무일 (POL-07)|거절, 무변경|
|소수 수량|ADR-DEV-005 경계|

새 시험 파일이면 `bin/check.rb`의 `ENGINE_STEPS`에 추가하거나 `a7_test.rb`에서 `require_relative`한다. 시험 수가 바뀌면 CLAUDE.md의 시험 건수도 고친다.

## 3. 완료

- `cd app/prj001 && ruby bin/check.rb` 전체 통과. EX-007 행 수(사건 11, 원장 14)가 바뀌면 멈추고 원인을 보고한다.
- `docs/50-results/`에 결과(변경 파일, 실행 명령, 기대값·실제값, 미검증 항목)를 쓰고 작업 일지에 요약한다.
- PostgreSQL 동시성은 미검증으로 적는다.
