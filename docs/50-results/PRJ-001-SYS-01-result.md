# SYS-01 · 시스템관리 구현 결과

2026-12-27 · [작업서와 실행 방법](../40-tasks/PRJ-001-SYS-01.md) · [결정 및 DDL](../30-decisions/ADR-DEV-032-System-Admin.md)

## 구현

- 로컬 기준 5e9a8d8에서 시작했다. 별도 작업의 문서 커밋 3055fb1을 보존하고 원격 873bd1c에서도 같은 앱 변경을 검증했다.
- app/wms에서 UI 시스템 컨트롤러와 도우미, 10개 화면, 공통 메뉴·검색, 라우트, 시스템 서비스, 설치 SQL, 계정 중지, 로컬 데모 실행기와 시험을 변경했다. 기존 개발 SQLite를 VACUUM INTO로 백업하고 외래키·무결성 검사 후 설치했다. 새 업무 계정이나 역할을 실제 개발 DB에 추가하지 않았다.
- 전역 관리자만 시스템 메뉴를 연다. 그룹 권한은 기존 역할 단위다. 화면에서 임의 URL을 등록하거나 엔진 Action 정의를 편집할 수 없다. 공통코드는 표시용으로 저장하고 업무 상태 전이를 변경하지 않는다. 개발 로그인은 공유 키를 쓰므로 운영 인증에 사용하지 않는다.

## 시험

Windows · Ruby 3.4.8 · SQLite · Chrome. app/wms에서 Tailwind 빌드와 Git 공백 검사를 통과했다.

| 시험 | 기대와 실제 |
|---|---|
| SYS-01·04 | 일반 사용자 GET·POST, 본인 변경, 허용하지 않은 역할·범위·경로를 거절했다. 직접 역할 부여와 회수도 확인했다. |
| SYS-02·03 | 10개 화면과 코드·이력 표시, 메뉴 URL 차단, 중복 그룹 및 기존 직접 부여 보존, 마지막 그룹 역할 회수, 계정 재활성화 후 권한 미복원과 v_auth_errors 0건을 확인했다. |
| SYS-05·06 | 메뉴명·프로그램 중지 반영, DB 백업과 재설치 시 부여 수 보존을 확인했다. |
| SYS-07 | 390px 밝은 테마와 1400px 어두운 테마에서 10개 화면의 가로 넘침을 검사했다. 모바일 폭 그룹 등록과 재방문을 확인했다. 이전 시험의 세션과 테마가 남는 경우를 처리했다. |
| SYS-08 | 두 번째 역할 발급 실패 시 첫 부여와 역할 설정, 감사 기록이 함께 롤백됐다. |

- 원격 기준 `ruby bin/rails test test/integration/ui/system_admin_test.rb test/system --seed 1339` 13건·314개 검증 통과.
- 변경 도중 시작한 로컬 전체 시험 689건에서 AI 제안 DB 오류 화면의 메뉴 표시 회귀 1건이 발생했다. 다음 695건 실행에서는 같은 문제와 실행 도중 추가한 도우미 미인식이 발생했다. 설정이 없는 경우 불필요한 목록 조회를 생략하고 메뉴 권한 판정 실패 시 처리를 중단했다. 수정 후 새 프로세스에서 `ruby bin/rails test test/integration/ui/proposal_screen_test.rb test/integration/ui/system_admin_test.rb test/system --seed 1339` 30건·478개 검증 통과. 수정 전 시작한 전체 시험은 최종본 통과 증적으로 사용하지 않는다.
- 최종 UI 변경 후 로컬 9940003의 앱 코드로 `ruby bin/rails test test/integration/ui test/components` 248건·5,173개 검증 통과. 수정 전 실행을 시작한 통합 작업 폴더의 전체 시험 698건은 제안 화면 337행 오류 1건으로 종료했다. 수정된 통합본 50221d8에서 `ruby bin/rails test test/integration/ui/proposal_screen_test.rb:337 test/integration/ui/system_admin_test.rb` 8건·144개 검증 통과. 최종 전체 재실행과 원격 CI는 미실시다.
- GitHub main 직접 반영은 자동 승인 검토에서 공유 브랜치 게시 권한이 확인되지 않아 거절됐다. 로컬 main과 별도 통합 브랜치 sys-01-integrated에 보관한다.
- 실행기 문법과 로컬 관리자 사전 검사를 확인했다. 상시 서버 실행, 실기기, PostgreSQL, 대량 사용자 성능과 독립 검토는 이번 범위에서 검증하지 않았다. 운영 배포 승인과 별개다.

[위키 운영지침](../wiki/운영지침.md)과 지식 지도를 검토하고 [권한관리](../wiki/업무/권한관리.md), 개발현황, 작업 일지와 위키 변경 기록에 반영했다.

## 2026-12-27 · SYS-01 왼쪽 하위 메뉴

로컬 a509781과 통합본 01e07fa 기준. UserBarComponent, shell 컨트롤러, 화면 검색, 시스템 본문과 시험을 수정했다. 본문 탭 없이 관리자만 하위 메뉴 10개를 보고, 선택 화면을 강조한다. 전체 검색과 기존 /ui/system 주소를 확인했다.

- Chrome 390px 밝은 테마와 1400px 어두운 테마에서 10개 화면의 메뉴 이동, 현재 위치와 가로 넘침을 검증했다. 로컬 시스템관리 통합·브라우저 및 임시 캡처 시험 9건 312개 검증 통과.
- 통합본에서 `ruby bin/rails test test/system test/integration/ui/system_admin_test.rb test/integration/ui/outbound_screen_test.rb` 35건 1,021개 검증 통과. 실제 휴대폰과 전체 Rails 시험은 이번 메뉴 변경에서 실행하지 않았다. GitHub 게시 없이 로컬에 보존했다.
