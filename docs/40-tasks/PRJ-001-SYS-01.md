# SYS-01 · 시스템 공통관리 10개 화면

2026-12-27 · 사용자가 시스템관리 MVP 개발과 일반 구현 결정을 위임했다. [설계](../30-decisions/ADR-DEV-032-System-Admin.md), [화면 기준](../20-spec/디자인.md), [결과](../50-results/PRJ-001-SYS-01-result.md).

| 과제 | 구현 범위 | 인수 시험 |
|---|---|---|
| SYS-01~03 | app/wms 개발 UI, 추가 SQLite DDL, 메뉴·프로그램과 계정 | SYS-01, 02, 05, 06 |
| SYS-04~06 | 그룹·배정, 그룹 메뉴와 기능, 창고·화주, 최종 권한 | SYS-02~04, 08 |
| SYS-07~08 | 코드 그룹과 상세, 사용자·권한 변경 이력 | SYS-02, 07 |

기존 역할표와 업무 Action 계약을 유지한다. 이번 범위는 프로토타입 10개 화면이다. SYS-09 개인설정·시스템환경, 운영 인증, PostgreSQL은 별도 단계다.

## 개발 환경에서 확인

1. app/wms에서 기존 개발 DB에 한해 `ruby bin/rails runner "puts Wms::SystemInstall.call"`로 백업 후 설치한다. 설치되었다면 already가 출력된다. 새 데모 DB는 기존 시드 절차로 함께 생성한다.
2. `ruby bin/rails tailwindcss:build` 후 기존 개발 서버의 WMS_ACCOUNT_ADMINS에 지정된 활성 계정으로 /ui/system을 연다. 전역 관리자가 없는 표준 로컬 데모는 `ruby bin/wms_system_demo`로 별도 실행한다. 표시된 키는 해당 프로세스에서 공유하는 개발 로그인용이다. 개인 PC에서만 사용하고 종료 시 Ctrl+C를 누른다.
3. 그룹관리 → 그룹별 메뉴·기능권한 → 그룹별 사용자관리 순서로 설정하고 사용자별 최종 권한에서 확인한다. 마지막 그룹을 제외하면 메뉴 제한은 유지된다. 창고·화주 권한관리에서 기본 메뉴로 복원할 수 있다. 계정 중지와 그룹 해제로 회수한 승인은 자동 복구되지 않는다.
4. `ruby bin/rails test test/integration/ui/system_admin_test.rb test/system`으로 확인한다. 전체 시험은 `ruby bin/rails test`로 실행한다.
