---
project: PRJ-001
id: SV-BALANCE-DESIGN-PROMPT
status: ready
date: 2026-12-19
---
# 합계 검산 후속 설계(Q9, 기준점 + 변화량) · Claude Code 전달 문구

프로젝트 채팅에서 로컬 Claude Code에 붙여 넣도록 제공한 원문이다. 고치지 않고 보존한다. 목록은 [지시문 모음](PRJ-001-Prompt-Index.md)에 있다.

- 제공: 2026-12-19 12:40 KST. 사용자가 SV-05 Q9 후속 설계("구획 확인된 잔액 + 이후 변화량")를 "1"로 골랐다. 범위는 문서 초안뿐이며 구현·전환·검산 축소는 하지 않는다. 이 설계를 P08 PF-07 전에 확정하기 위한 질문을 정리하는 것이 목적이다.
- 근거: [SV-05 결과](../50-results/PRJ-001-SV-05-result.md) Q9, [SV-06 결과](../50-results/PRJ-001-SV-06-result.md) 8절·13절, [합계 검산 후속 설계 초안](../25-model/PRJ-001-SV-06-Balance-Check-Design.md), [SV-04 공통 마감](../25-model/PRJ-001-SV-04-Common-Close.md), [SV-04 일·월 분리](../25-model/PRJ-001-SV-04-Daily-Monthly.md), [SV-07 물리 설계](../25-model/PRJ-001-SV-07.md), [ADR-DEV-019](../30-decisions/ADR-DEV-019-SQL-Verification.md), [ADR-DEV-022](../30-decisions/ADR-DEV-022-Delta-Reconciliation-Design.md), [SQL 원칙](../20-spec/PRJ-001-SQL-Principles.md)
- 결과: 로컬 Claude Code가 브랜치 `sv-balance-design`에서 작성할 예정.

````text
합계 검산 후속 설계 문서를 작성해 주세요(SV-05 Q9 "구획 확인된 잔액 + 이후 변화량"). 문서 초안만 합니다. 새 브랜치 `sv-balance-design`을 origin/main에서 만들어 작업합니다.

## 금지 (이번 작업 전체)
엔진(app/prj001/lib), db/*.sql, db_pg/*.sql, app/wms, .github(CI), 승인 YAML·해시, 기존 시험 코드와 기대값을 바꾸지 않습니다. 영구 표·열·인덱스·트리거를 만들지 않고(lab_ 객체나 메모리 DB 실험도 이번에는 하지 않아도 됩니다), 합계 검산 네 곳과 실시간 검산을 줄이거나 끄지 않습니다. ADR 상태를 바꾸지 않습니다. 모든 결론은 "초안, 승인 전"으로 씁니다.

## 0. 준비
1. `git switch -c sv-balance-design origin/main`. 미커밋 변경이 있으면 멈추고 알려 주세요.
2. 먼저 읽을 문서: AGENTS.md, CLAUDE.md, docs/wiki/운영지침.md, docs/wiki/index.md, docs/20-spec/PRJ-001-SQL-Principles.md
3. 근거 문서: 이 지시문 머리말의 근거 목록 전부. 특히 SV-06 설계 초안의 4절(반드시 유지할 탐지 범위)과 7절 질문, SV-05 결과서 Q9, SV-04 공통 마감의 마감 행·지문 모델, SV-07의 STOCK_DAILY/STOCK_MONTHLY 물리 설계(이미 있는 기준점 후보 표).

## 1. 산출물
새 문서 `docs/25-model/PRJ-001-Balance-Delta-Design.md`(frontmatter: id BALANCE-DELTA-DESIGN, status draft, date). SV-06 설계 초안을 대체하지 말고 그 문서 앞부분에 "후속: Balance-Delta-Design" 링크 한 줄만 더합니다(본문은 고치지 않습니다). 새 문서의 구성은 다음과 같습니다.

1. **목적과 범위**: 합계 검산 네 곳(`business_engine.rb` BALANCE, `shipping.rb` STAGE_DRIFT, `outbound_changes.rb` BALANCE/ALLOCATED, `restrictions.rb` COUNT_DRIFT)의 `SUM(on_hand_delta)` 재합산을 "구획 확인된 잔액 + 기준점 이후 변화량"으로 바꾸는 설계. 같은 합계가 구획 이력 길이에 비례한다는 SV-05·SV-06 측정(이력 100만 행에서 약 480 ms)을 근거로 쓰되 ms는 이 PC 값이고 이식 가능한 지표는 SQL 수와 읽은 행 수라는 문장을 포함합니다.
2. **기준점으로 쓸 수 있는 것**: SV-07 STOCK_DAILY와 SV-04 공통 마감 행 중 어느 것이 "구획 확인된 잔액"이 되는지, 확인(검증) 시점과 지문(변조 방지)이 무엇인지 정리합니다. 구획 표식(event_id) 열이 필요한 안(C)과 효력일 기준안(B/B′)을 같은 표로 비교합니다. 새로 만드는 영구 구조는 "필요한 것"으로만 적고 만들지 않습니다.
3. **기준일 이전 이력 편집 거절 기능 손실 대책(핵심)**: 현재 합계 검산은 "이미 끝난 사건의 원장 50을 49로 바꾼 뒤 출하하면 호출 시점에 STAGE_DRIFT로 거절"합니다. 새 안은 이 거절을 잃습니다. 탐지 공백·대상 누락·복구 방안을 SQL-11 형식으로 다음 후보별로 정리합니다.
   - 마감 때 기말 잔량을 원장 전체 합계와 대조(마감 합계 확인)
   - 독립 전수 검증의 주기와 범위(SV-06 측정: 7.5M leg 52초 규모)
   - 일 서명(P03-04)과 마감 지문
   - 호출 시점에는 기준점 이후 변화량만 검산하되 기준점 자체를 지문으로 검증하는 방식의 한계
   - 각 후보에 대해 SV-06 I1~I10 변조 표(hold, ledger, allocated 등)가 어디서 잡히는지, 어디서 잡히지 않는지(예: I8)를 표로 씁니다. 실측이 필요하면 새 실험을 하지 말고 SV-06 결과서의 기존 수치를 인용하고 "미측정"으로 적습니다.
4. **전환 방식**: 읽기만 하는 그림자 병행(안 A와 새 안을 같은 구획에서 함께 계산, 불일치 기록, 거절은 안 A가 계속), 경로별 전환 순서(어느 네 곳부터), 되돌리는 조건, 합계 검산 축소 조건. SV-06 설계 초안 6절과 어긋나지 않게 하되 더 구체화합니다.
5. **경계 사례**: 잔액 행 없는 구획, 소급 정정 사건과 기준점 폐기, 늦게 커밋되는 거래, 구획이 한 곳에 몰리는 핫 구획(스테이징·도크 구획은 모든 사건이 재사용), 동시에 마감과 업무 호출, 마감 중 실패. 이미 SV-04·SV-06에서 시험된 것은 근거 문서와 시험 ID(SV-T13, SV-T14)를 연결하고, 시험되지 않은 것은 "미검증"으로 적습니다.
6. **P08 PF-07 연결**: PF-07(이력 깊이가 독립 변수인 측정)에서 이 설계를 어떻게 판정하는지(어떤 SQL 수·읽은 행·지연 기준으로 현행 대비 충분한지)와, 이 설계를 PF-07 전에 확정해야 하는 이유를 한 단락으로 씁니다. P08 설계 초안(PR 40)과 ChatGPT P08 검토 M2(PF-07은 이력 깊이 자체가 독립 변수)를 읽고 어긋나지 않게 합니다.
7. **승인이 필요한 질문**: 번호를 매기고 선택지와 추천을 둡니다(사용자가 "추천대로"로 답할 수 있게). 최소 포함: (a) 기준점 후보 선택(STOCK_DAILY/마감 행/구획 표식 열), (b) 영구 표·열·인덱스(커버링 인덱스 B′, 구획 표식 열 C) 승인 시점, (c) 기준일 이전 변조 탐지를 어느 수단으로 메울지와 독립 전수 주기, (d) 그림자 병행 기간과 전환 순서, (e) 합계 검산 축소의 조건, (f) PF-07 판정 기준. 각 질문에 "승인하면 바뀌는 것"과 "하지 않으면 남는 비용"을 한 줄씩 씁니다. 어느 것도 승인된 것으로 쓰지 않습니다.
8. **미검증과 한계**: 이번 설계가 측정에 쓴 규모(최대 50만 구획, 이력 100만 행), 실행하지 못한 것(500만 구획, 차가운 읽기), SQLite로는 판정할 수 없는 부분을 적습니다.

## 2. 기록
- docs/40-tasks/PRJ-001-Prototype-Progress.md, docs/wiki(개발현황·미결사항·로드맵 중 해당 항목, log.md)와 docs/50-results/PRJ-001-Work-Log.md에 요약을 추가합니다. 기존 줄은 고치지 않고 덧붙입니다. 새 문서를 docs/wiki/index.md 지식 지도의 해당 주제에 연결합니다.
- 결과 보고에 Wiki 참조·갱신 여부를 적습니다.

## 3. 검증과 보고
1. `git diff origin/main --stat`에 docs/ 아래 파일만 있는지 확인합니다(app/·harness.yml·.github 변경 없음).
2. app/prj001에서 `ruby bin/check.rb`(가능하면 DATABASE_URL을 주고 PostgreSQL 단계까지)와 저장소 루트의 `py -3 tools/inbound.py check`를 실행합니다. 새 코드는 없으므로 기존 결과와 같아야 합니다. 실패하면 멈추고 오류와 경로를 보고하세요.
3. 커밋하고 `sv-balance-design`을 푸시합니다(강제 푸시 금지). main에는 병합하지 않습니다. PR은 만들지 않아도 됩니다(독립 검토를 먼저 받습니다).
4. 보고에 커밋 해시, 질문 목록, 미검증 항목, 문서 외 변경이 없다는 확인, Wiki 참조·갱신 여부를 적어 주세요.
````
