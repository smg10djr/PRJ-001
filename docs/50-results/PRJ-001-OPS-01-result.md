---
project: PRJ-001
id: OPS-01
status: draft
date: 2026-12-28
---

# OPS-01~05 · 시연 환경, 업무 비서, 개인 로그인, 수량 마감, 운영 준비

사용자는 다섯 분야 개발과 세부 선택을 맡겼다. 아래 구현은 개발·시험 범위다. 운영 승인과 독립 검토는 남아 있다. [SV-07](../25-model/PRJ-001-SV-07.md)의 PG19 기준과 [시연 안내](../40-tasks/PRJ-001-MVP-Demo-Guide.md)를 참조했다.

## 화면 사용

- 시연에서는 기존 비밀로 로그인한다. 시스템관리는 demo-admin, 업무 비서와 AI 제안은 demo-manager를 쓴다. 시스템관리는 관리자에게만 허용한다.
- 현황의 업무 비서에서 반입·적치·출고의 가장 뒤 단계에 있는 대기 작업과 재고 예외 한 건을 안내한다. 해당 화면을 열어 내용을 확인한다. 창고 1, 화주 1 기준이다. 안내는 현재 자료에 규칙을 적용한다.
- 업무일에서 월을 고르면 단위별 일 순증감이 나온다. 내부 이동은 같은 단위에서 상쇄된다. SQLite에서 업무일을 닫아도 수량 확정 표식은 생기지 않는다.
- 마감이 설치된 PG19에서 업무일을 닫으면 일 수량도 함께 확정된다. 모든 날짜를 닫은 뒤 해당 월을 조회해 월 수량 확정을 누른다. 전월이 미확정이면 다음 달 첫 일마감을 거절한다. 월 기초와 수불·조정·기말을 단위별로 표시한다. 과거 확정 자료가 손상되면 복구 후 다시 조회한다.

## 설치와 설정

명령은 app/wms에서 실행한다. 비밀·개인 파일은 저장소에 넣지 않는다.

1. OPS-01 기존 SQLite 시연 서버를 정지하고 `ruby bin/rails wms:upgrade_shortage`를 실행한다. lib/wms/shortage_upgrade.rb가 파일 백업과 무결성 검사 후 부족 이력 제약과 뷰를 함께 교체한다. 재실행은 변경이 없다. 실패 시 원본을 보존하고 백업과 이력을 대조한다.
2. OPS-02 Windows 로컬 SQLite 시연 시작 파일에서 기존 user 모드와 개발 로그인을 설정한 뒤 서버를 시작하기 직전에 `& ./bin/demo-ops.ps1`을 실행한다. MCP 프로그램은 powershell.exe, 인수는 `-NoProfile -File <절대경로>/app/wms/bin/demo-mcp.ps1`이다. Windows 사용자별로 암호화된 토큰은 서버를 시작할 때 교체한다. lib/wms/work_brief.rb와 lib/wms_mcp/server.rb가 work_brief 조회를 제공한다. 반입예정·도착·검수·반입확정 제안은 기존 제안자 확인을 거친다. 적치·출고·재고는 조회와 안내까지다. 외부 언어 모델을 연결하거나 외부로 업무 자료를 보내지 않았다.
3. OPS-03 개인 로그인 전용 서버에서는 WMS_AUTH_MODE=user로 두고 개발 로그인과 시연 MCP를 끈다. 시스템관리에서 만든 활성 사용자 이름을 WMS_SUBJECT에, 저장소 밖의 계정 전용 파일 경로를 WMS_PASSWORD_FILE_PATH에 지정한다. `ruby bin/rails wms:password`에서 15자 이상 72바이트 이하의 비밀번호를 두 번 입력한다. 사용자별로 반복한 뒤 WMS_PASSWORD_FILE에 같은 경로를 설정하고 서버를 시작한다. 파일 권한은 서비스 계정만 읽고 변경하도록 제한한다. 비밀번호 재설정도 같은 명령이다. lib/wms/dev_login.rb에서 bcrypt 검증과 세션 무효화를 처리한다. 기존 WMS 사용자와 역할을 재사용한다. 외부 인증 제공자, 다중 인증, 분산 로그인 제한은 별도다.
4. OPS-04 `ruby bin/rails wms:install_quantities`는 실적이 없고 기초 잔량이 0인 PG19 WMS에서만 사용한다. 업무일이 월중부터 있으면 월초까지 빈 업무일을 추가한다. 서버를 재시작한다. app/prj001/db_pg/20_quantities.sql과 lib/quantity_close.rb, lib/business_days.rb 및 WMS의 month_close.rb, quantity_report.rb가 처리한다. 일별 변동 구획과 월 전체 구획을 저장한다. 과거 자료 이관, 불일치 승인·정정 업무, 장기 이력 최적화와 마감 경합 시험은 미완료다.
5. OPS-05 새 PostgreSQL WMS 번들에 db_pg/19_system.sql을 포함했다. 기준정보 열이 있고 시스템 표가 없는 기존 PostgreSQL 시험 DB는 백업 후 `ruby bin/rails wms:install_pg_system`으로 추가한다. 기준정보 갱신 전 대상 행을 잠근다. 재고 원천 행은 직접 수정하지 않는다.

## 실행 근거

| 과제 | 시험 및 기대 | 실제 |
|---|---|---|
| OPS-01 | 복사본 업그레이드 후 재실행, 시연 적용 | 재고 합계 88 유지, 불변식 오류 0건. 관리자 화면 200, 일반 관리자 계정 403 |
| OPS-02 | `ruby bin/rails test test/integration/wms_mcp_server_test.rb test/system/masters_browser_test.rb` | 21건 통과. 별도 시연 stdio 호출에서 업무 네 개 반환 |
| OPS-03 | test/integration/ui/personal_login_test.rb, dev_login_test.rb, test/lib/wms/shortage_upgrade_test.rb | 20건 통과. 다른 계정 비밀번호 거부, 인증 정보 제거 후 재로그인 요구 |
| OPS-04 | `ruby bin/rails test test/pg/pg_rails_run.rb` | PG19 34건 317개 검증 통과. 31일 확정, 반입 90 이월, 미마감 거부, 월 중복 이력 방지, 유실 감지, 기존 동시성 회귀 |
| OPS-05 | 같은 PG 시험의 상품 등록·수정·감사, Chrome masters_browser_test.rb와 inbound_documents_test.rb | 등록·수정 성공, 이력 두 건. 브라우저 및 반입 회귀 17건 통과. 390px·1400px 가로 폭, 밝고 어두운 테마 캡처. 실물 휴대폰 미확인 |
| OPS-05 | `psql -X -f test/pg/quantity_scale.sql` | 임시 구획 500만, 변동 100만, 합계 248,500,000 일치. 로컬 단일 합산 3.666초. 전체 월 적재·부하·잠금·WAL·G3 판정 제외 |

## 회귀 시험과 반영

[PR #138](https://github.com/smg10djr/PRJ-001/pull/138)에서 검토한다. 첫 SQLite 전체 시험에서 새 MCP 조회 경로의 목록·건수 두 건과 컨트롤러의 트랜잭션 경계 한 건을 발견했다. 경로 계약을 갱신하고 마감 처리를 별도 서비스로 이동했다. 세 검사 모두 개별 재실행에서 통과했다. 첫 PG16 검사에서 PG-03의 행 잠금 호출 지점이 한 곳 늘었다. 업무일과 월말의 동일한 기간 행 잠금을 BusinessDays.lock_period에 통합했다. 기존 PG-03 검사는 유지했다. 최종 원격 판정은 PR 검사 기록에서 확인한다.

프로젝트 [위키 지침](../wiki/운영지침.md)과 [지도](../wiki/index.md)를 확인하고 권한관리·재고관리·개발현황·변경 기록에 반영했다. PM-02 자동 구간은 보존했다.
