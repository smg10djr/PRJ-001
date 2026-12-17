# Wiki 변경 기록

[지식 지도](index.md) · [운영지침](운영지침.md) · [프로젝트 작업 일지](../50-results/PRJ-001-Work-Log.md)

## [2026-12-17] ingest | WIKI-01 최초 구성

main 5f7b159의 문서 및 DDL과 auth-04 9054833 결과서를 구분해 17개 주제를 연결했다. [조사와 점검 범위](../50-results/PRJ-001-WIKI-01-result.md)

## [2026-12-17] update | AUTH-04 F 구현 반영

auth-04 a3ae604의 F 결과를 권한관리·인증권한·동시성제어·개발현황·미결사항에 통합했다. 승인 문서와 시험 증적은 그대로 두었다. [결과서](../50-results/PRJ-001-AUTH-04-F-result.md)

## [2026-12-17] update | AUTH-04 F 독립 재검토 후속

병합 보류 판정에 따라 전역 설정 검증, 거절 기록 보존, 잠금 대기 관측 시험을 보강했다. 증빙 원천의 범위 간 신호는 정책 질문으로 남겼다. 권한관리·동시성제어·개발현황·미결사항에 반영. [결과서 14절](../50-results/PRJ-001-AUTH-04-F-result.md)

## [2026-12-17] decision | AUTH-04 병합과 증빙 원천 범위 A안

PR 14(AUTH-04 F)를 Claude 독립 재검토 뒤 main에 병합했다(b4b0925). 증빙 원천 식별자는 전역 유일을 유지하는 [ADR-DEV-016](../30-decisions/ADR-DEV-016-Evidence-Source-Scope.md)을 기록하고 권한관리·재고실사·개발현황·미결사항에 반영했다. 후속 low 3건과 감시 권고는 미결사항에 남겼다.

## [2026-12-17] update | AUTH-04 후속 L1~L3 해결

main 64c70c5에서 auth-04-fix를 만들어 독립 검토의 low 3건(문자열 사용자 id, 항상 참인 단언, RecordNotFound 분류)을 고쳤다. 미결사항에서 해결로 옮겼다. [결과서 15절](../50-results/PRJ-001-AUTH-04-F-result.md)

## [2026-12-17] update | P09-02 반입 업무 API 구현

main 50eeaf7에서 p09-02 브랜치로 예정·도착·검수·반송 POST 4개를 구현했다(SQLite, 병합 전). 엔진·DDL·역할 표는 그대로이고 legacy·user 모드 권한과 거절 기록(D18~D21)을 연결했다. 제안 3건(PLAN_REQUIRED, DOCUMENT_CONFLICT, SCOPE)은 사용자 확인 후 구현. 반입·권한관리·개발현황·로드맵·미결사항에 반영. [결과서](../50-results/PRJ-001-P09-02-result.md)

## [2026-12-18] update | P09-02 PR 17 독립 검토 반영

같은 키가 이미 있으면 PLAN_REQUIRED 선검사를 건너뛰어 NOT_OWNER·REQUEST_CONFLICT가 우선하도록 고쳤다(M1). 제안 3건은 "사용자 확인 후 구현"으로 정리했다(L4). 다른 화주 존재 노출(L1), 문서번호 유일키(L2), 전역 SCOPE 매핑(L3)은 고치지 않고 [미결사항](프로젝트관리/미결사항.md)에 정책 질문으로 남겼다. [결과서 12절](../50-results/PRJ-001-P09-02-result.md)

## [2026-12-18] update | P09-02 검토 반영 CI 통과

독립 검토 반영 커밋 616fcb9에서 PR 17의 `bin/check.rb (SQLite)`가 통과했다. [개발현황](프로젝트관리/개발현황.md)과 [결과서 12절](../50-results/PRJ-001-P09-02-result.md)에 반영했다. SQLite만 확인한 결과다.
