# SYS-02 · 시스템관리 확장 결과

2026-12-27 · [결정 및 DDL](../30-decisions/ADR-DEV-033-System-Console.md) · [선행 결과](PRJ-001-SYS-01-result.md)

## 요구와 범위

사용자가 [smgSys 관리자 화면](https://github.com/smg10djr/smgSys/tree/0a7680cf71df931238d1990e392631eb40c24453/soybean/src/views/system)을 참고한 개선안 전부의 개발을 요청했다. SQLite 프로토타입에 한정한다. 작업 ID는 SYS-02, 브라우저 시험 ID는 SYS-13·14다.

## 구현

- 목록 화면에 검색, 상태 조건, AG Grid, 등록·수정 팝업을 적용했다.
- 그룹별 사용자·메뉴 배정은 미할당·할당 좌우 목록에서 여러 건을 옮긴다. 메뉴 이동과 역할 저장은 서로의 설정을 바꾸지 않는다.
- 부서관리, 공지사항관리, 로그인 이력조회, 메뉴 접속이력을 추가했다. 시스템 메뉴는 14개다. 게시한 공지는 로그인 현황에 표시한다.
- 새 표는 sys_department, sys_staff, sys_notice다. 기존 개발 DB에 설치했다. 로그인·접속 이력은 업무 DB가 아닌 서버 로컬 로그에 두고 최근 1,000건을 표시한다. 인증 키와 실패 시 입력값은 기록하지 않는다.
- 조회 범위: 관리 화면은 요청당 해당 목록을 전체 조회한다(페이지 나눔은 브라우저). 대량 데이터 성능은 측정하지 않았다.

## 시험

Windows · Ruby 3.4.8 · SQLite · Chrome.

| 시험 | 기대와 실제 |
|---|---|
| SYS-13 | 부서·사용자 등록과 수정, 검색, 메뉴·사용자 양방향 배정, 최종 권한 확인. 통과 |
| SYS-14 | 메뉴·프로그램 수정, 코드 그룹·상세 등록, 공지 게시, 이력 조회. 통과 |
| `bin/check.rb` | rails 700건·16,387개, mvp_system 7건·302개 통과. **전체 판정은 FAIL**: a7 196건 중 1건 `TZInfo::DataSourceNotFound` |
| `bin/check.rb --fast` | EX-007 28표 78행, 불변식 통과 |
| 공통코드 열 너비 수정 후 | system_console_test.rb + system_admin_test.rb 13건·309개 통과 |
| 원격 main 6365d4d에 합친 sys-01-integrated | `ruby bin/rails test test/system test/integration test/components` 512건·14,917개 통과 |

a7 실패는 app/prj001/Gemfile에 Windows용 tzinfo-data가 없어서 생긴다. 이번 변경은 app/prj001을 건드리지 않았다. 자료를 불러온 상태에서 test/business_days_test.rb 14건·181개가 통과했다.

## 미검증

PostgreSQL(pg_* 단계 건너뜀), 원격 CI, 실제 휴대 기기, 대량 데이터, 독립 검토, 운영 인증.

## 위키

[위키 운영지침](../wiki/운영지침.md)과 [지식 지도](../wiki/index.md)를 참조하고 [권한관리](../wiki/업무/권한관리.md), [개발현황](../wiki/프로젝트관리/개발현황.md), 위키 변경 기록, 작업 일지에 반영했다.
