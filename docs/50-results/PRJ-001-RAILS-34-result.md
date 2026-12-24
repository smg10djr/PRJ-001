# RAILS-34 · Windows Ruby 3.4.8 Rails 회귀 검사

2026-12-23 · main 1787213 기준 · 로컬 orch/rails-ruby34 · 시험 커밋 2c650bc

[LLM 작업서](../40-tasks/PRJ-001-LLM-Plan.md)의 제안 로그 보호와 MCP 시작 거절 동작을 유지한다. 운영 코드, DB, 의존성은 변경하지 않았다.

| 시험 및 변경 파일 | 기대 및 조치 | 실제 |
|---|---|---|
| LLM-01 T06 · app/wms/test/integration/ui/proposal_confirm_test.rb | submission_id와 sub-001 쌍을 확인하고 비밀값은 배제한다. 해시 화살표 양쪽의 공백만 허용했다. | 로그 검증과 기존 비밀값 검사 통과 |
| MCP 시작 거절 · app/wms/test/integration/wms_mcp_server_test.rb | 빈 토큰, 짧은 토큰, 잘못된 포트에서 실패 종료 및 표준 출력 없음. Ruby 시작 경고와 분리해 각 입력의 정확한 MCP 오류 한 줄을 확인한다. | 세 경우 모두 통과. fiddle 경고 자체는 남아 있다. |

- app/wms에서 ruby bin/rails test test/integration/wms_mcp_server_test.rb:251 test/integration/ui/proposal_confirm_test.rb:13 실행. 수정 전 2건 실패(종료 1), 수정 후 2건 39단언 통과(종료 0).
- app/prj001에서 ruby bin/check.rb 실행. 종료 0, SQLite 22단계 통과. Rails 462건 9,524단언, 실패·오류·건너뜀 0.
- DATABASE_URL 미설정으로 PostgreSQL 5묶음 미실행. Ruby 3.3과 LITE-02 결합 상태는 미검증. 독립 검토, 원격 반영, 병합 없음.