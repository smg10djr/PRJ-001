---
id: SHORT-01
project: PRJ-001
status: implemented
date: 2026-12-27
---
# SHORT-01 · 해제한 예약의 부족 건 다시 열기

**승인:** 2026-12-27 [설계](../20-spec/PRJ-001-Shortage-Reopen.md) 7절 Q1~Q5 추천안과 구현([ADR-DEV-032](../30-decisions/ADR-DEV-032-Shortage-Reopen.md)). [구현 결과](../50-results/PRJ-001-SHORT-01-result.md)

- 근거: [ADR-DEV-032](../30-decisions/ADR-DEV-032-Shortage-Reopen.md) 결정 2
- 복잡도: simple-engineering LEVEL 1. 트리거, 새 표, 색인, 역할을 추가하지 않는다.
- 시험: [시험표](PRJ-001-SHORT-01-tests.md)

아래는 승인된 선택(Q1 A, Q2~Q5 가) 기준이다.

## 허용 파일

| 파일 | 내용 |
|---|---|
| `app/prj001/db/01_schema.sql`, `db_pg/01_schema.sql` | `REOPEN` CHECK, `v_shortage_status` (DDL 승인 필요) |
| `app/prj001/lib/shortage_history.rb`, `lib/outbound_changes.rb` | 다시 열기, 응답, 검산 |
| `app/wms/app/controllers/ui/exceptions_controller.rb` | 안내 문구 |
| `app/prj001/test/`, `app/prj001/test_pg/`, `app/wms/test/` | 새 시험 추가. 기존 기대값은 바꾸지 않는다 |
| `docs/` | 시연 안내, 결과서, 작업 일지, 개발현황, 미결사항, ADR-DEV-030·032 참조 갱신 |

제외: 시나리오 YAML과 `approved.json`, 역할 표, 다른 명령의 동작, 과거 데이터 소급, 색인 추가, 대용량 시험.

## 순서

1. 시험표 R01~R09를 먼저 작성해 지금 코드에서 실패(현재 동작)를 확인한다.
2. DDL과 뷰, 엔진, 화면 문구를 고친다.
3. `cd app/prj001; ruby bin/check.rb` 통과. EX-007 28표 78행이 달라지면 멈추고 원인을 보고한다.
4. PostgreSQL 16은 CI 결과로 확인한다. 로컬 미실행은 미검증으로 적는다.
5. 개발하지 않은 쪽의 독립 검토를 받는다(DP-12).

## 실행

```powershell
cd app/prj001
ruby bin/check.rb
```
