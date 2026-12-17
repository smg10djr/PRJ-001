# PRJ-001 — 시나리오 기반 WMS / ERP 업무처리 플랫폼

**[WMS 지식 지도에서 시작](docs/wiki/index.md)** · [문서 작성 규칙](docs/wiki/운영지침.md) · [브랜치별 개발현황](docs/wiki/프로젝트관리/개발현황.md)

**현재 목표: 기본 WMS Prototype V1.0 완성.** A7 V2.6 설계를 기준으로 구현 및 검증하고, 자동화 물류 기능은 이후 별도 단계로 확장한다.

## 시작 문서

- [작업 대화 요약 및 검증 이력](docs/50-results/PRJ-001-Work-Log.md) · [P03-01 실험 결과](docs/50-results/PRJ-001-P03-01-result.md)

- [최상위 개발 가이드](docs/00-Development-Guide.md) — DP-01~15, 로드맵 P01~15, 검증 게이트 G1~4
- [Obsidian 시작 페이지](docs/00-Start.md)
- [현재 구현 현황 및 다음 작업](docs/40-tasks/PRJ-001-Prototype-Progress.md)
- [AI 개발 규칙](AGENTS.md) · [Claude 안내](CLAUDE.md)
- [확장 백로그](docs/60-extension/PRJ-001-Extension-Backlog.md)

## 승인한 업무 정책

[10건의 결정](docs/30-decisions/ADR-DEV-003-WMS-Policies.md) · [A7 설계 영향](docs/25-model/PRJ-001-A7-Policy-ERD.md) · [EX-008 시험안](docs/40-tasks/PRJ-001-EX-008.md) · [사전 검증](docs/50-results/PRJ-001-DEC-010.md)

## 데이터베이스

[승인 인덱스 3개](docs/30-decisions/ADR-DEV-004-SQLite-Indexes.md) · [P03-01-A 적용 결과](docs/50-results/PRJ-001-P03-01-A.md)

**현재는 SQLite로 프로토타입을 개발하고, 기능 검증 후 PostgreSQL로 전환한다.** Rails 8과 Hotwire는 유지한다. 지금은 별도 DB 서버나 접속 정보 없이 Ruby와 SQLite로 실습할 수 있다.

```sh
cd app/prj001
bundle install
bundle exec ruby test/sqlite_check.rb
bundle exec ruby test/a7_test.rb --seed 1234
```

[DB 결정 및 전환 조건](docs/30-decisions/ADR-DEV-002-SQLite-PostgreSQL.md) · [검증 결과](docs/50-results/PRJ-001-DB-SWITCH-001.md) · [SQLite 실행 SQL](app/prj001/db)

## 현행 설계와 검증 상태

목표 스택: Rails 8 / Hotwire / SQLite → PostgreSQL. A7 설계 7개 엔진 테이블 / 28개 기본 업무 엔터티. [A7 실행본](app/prj001/README.md)은 SQLite에서 EX-007과 74건·514개 검증을 통과했다. 기존 BusinessEngine/be는 A8 예제로 보존한다. PostgreSQL 실행·동시성·성능은 미검증이다. 자세한 차이는 [독립 검토 보고서](docs/70-review/claude/PRJ-001-Design-Review-A7-v2.6.md)를 참고한다.

[P01 검증 결과](docs/50-results/PRJ-001-REVIEW-003.md) · [검토 24건과 개선 순서](docs/70-review/chatgpt/PRJ-001-A7-v2.6-ChatGPT-Review-001.md) · [P03 BE-007 잠금과 검산 개선안](docs/40-tasks/PRJ-001-BE-007.md)

## 설계 자료

- [A7 V2.6 엔진](docs/25-model/PRJ-001-Inventory-Engine-v2.6.md)
- [통합 ERD V2.3](docs/25-model/PRJ-001-Integrated-ERD-v2.3.md)
- [EX-007 V2.3](docs/50-results/PRJ-001-EX-007-Full-Data-Simulation-v2.3.md)
- [통합 결정](docs/30-decisions/ADR-INV-003-A7-v2.6.md)
- [추가 축소 검토](docs/25-model/PRJ-001-DM-005-Minimal-Entity-Review-v1.0.md)
- [문서 검증](docs/50-results/PRJ-001-A7-v2.6-Check.md)

기존 A8 → A7 개정은 원장 통합만 적용했다. 추가 축소 후보는 미적용. `db003` DDL은 빈 테스트 스키마 후보로 운영 DB에 실행하지 않는다. 구 ERD/DB/문서는 역사본이다. 기존 문서 재생 명령: `python docs/50-results/verify_a7_v26.py`, `python docs/50-results/verify_candidates.py` (실제 DB 검증 아님).
