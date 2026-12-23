---
id: MVP-FIX-01
status: approved
base: f282b89
---

# MVP-FIX-01 PostgreSQL 지시번호 중복 응답

## 승인

2026-12-23 사용자 "추천대로 해주세요"(새 작업 브랜치에서 수정, PostgreSQL 시험과 기록 정정, PR 생성. 병합은 CI 결과를 보고 다시 묻는다).

## 목표

PostgreSQL에서 적치지시 번호, 출고 지시번호, 피킹지시 번호가 중복될 때 500 `DB_ERROR` 대신 SQLite와 같이 409 `DOCUMENT_CONFLICT` 를 돌려준다.

## 요구

- `app/prj001/db_pg` 의 두 유일 제약(`warehouse_task`, `outbound_order`)은 이름을 지정하지 않아 PostgreSQL이 이름을 자동으로 붙인다. 그 자동 이름을 `ErrorMapper::DOCUMENT_CONSTRAINTS` 에 넣는다. DDL은 바꾸지 않는다.
- 자동 이름은 63바이트에서 잘린다. 추측에 기대지 말고, PostgreSQL 시험이 실제 카탈로그(`pg_constraint`)의 이름이 목록에 있는지 확인하게 한다.
- 문서 번호가 아닌 유일 제약(기본 키 등)은 지금처럼 500 이어야 한다.
- 앞선 기록의 "DDL 승인이 필요하다"는 설명을 정정한다. 과거 작업 일지 항목은 고치지 말고 새 항목을 덧붙인다. S2·S3 결과서와 작업서 결과란, `미결사항.md` 에는 정정 문장을 더하거나 해당 항목을 해결로 바꾼다.

## 시험

| ID | 조작 | 기대 |
|---|---|---|
| FIX-01 | PostgreSQL에서 같은 출고 지시번호를 새 요청키로 다시 등록 | `DOCUMENT_CONFLICT`(409) |
| FIX-02 | PostgreSQL에서 같은 적치지시·피킹지시 번호를 새 요청키로 다시 등록 | `DOCUMENT_CONFLICT`(409). 실제 명령 경로로 만들기 어렵면 해당 제약 위반을 직접 일으켜 매핑을 확인하고 그 이유를 보고 |
| FIX-03 | 두 제약의 카탈로그 이름 | `DOCUMENT_CONSTRAINTS` 에 있음 |
| FIX-04 | SQLite 기존 시험 | 변화 없음 |

FIX-01~03 은 `app/wms/test/pg` 에 더하며 CI의 PostgreSQL 16 작업에서 실행한다. 로컬에는 PostgreSQL 실행 파일이 없어 NOT_RUN 이다.

## 허용 파일

- `app/wms/lib/wms/error_mapper.rb`, `app/wms/test/`
- `docs/50-results/`, `docs/40-tasks/PRJ-001-MVP-S2.md`, `docs/40-tasks/PRJ-001-MVP-S3.md`, `docs/wiki/`
- 이 작업서의 결과란은 주 세션이 쓴다.

## 제외

`app/prj001` 전체, DDL, 다른 거절 코드, 화면 변경.

## 검사

로컬: `ruby app/prj001/bin/check.rb --only ex007,invariants,rails,mvp_system`. PostgreSQL: CI.

## 결과

**판정: PASS**

- 검토 SHA(reviewedSha): `867fe7a3ae5e4e6ae6b13e343399e4f1aa0793d4`
- 로컬 `check.rb` 23단계 PASS. CI의 PostgreSQL 16에서 `pg_rails` 22 runs / 0 failures 로 FIX-01~03 통과.
- M4 검토에서 FIX-01의 출고 경로 시험이 빠진 점이 지적됐고 [MVP-FIX-02](PRJ-001-MVP-FIX-02.md)에서 보강했다.
