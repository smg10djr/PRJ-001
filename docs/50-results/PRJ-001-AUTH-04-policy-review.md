---
status: review
date: 2026-12-17
baseline: 9054833bb71ab374699c7fae0e2cc8de844c2880
---
# AUTH-04 · 병합 전 정책 검토

[브랜치 결과서](https://github.com/smg10djr/PRJ-001/blob/9054833bb71ab374699c7fae0e2cc8de844c2880/docs/50-results/PRJ-001-AUTH-04-result.md) · [승인 기준](../30-decisions/ADR-DEV-014-AUTH-04.md) · [작업서](../40-tasks/PRJ-001-AUTH-04.md)

검토 기준 main c7feb8c, auth-04 9054833. 이 문서는 제안이며 정책 승인과 소스 변경을 포함하지 않는다. 다섯 질문의 순서와 검토 ID는 서로 다르다. 최소 수정 후 병합을 권고한다.

## 1. 실험 스크립트 유지

[check.py](https://github.com/smg10djr/PRJ-001/blob/9054833bb71ab374699c7fae0e2cc8de844c2880/app/labs/auth04/check.py)는 과거 15번 DDL에 D8을 덧붙이고 초안 16번을 읽는다. 임시 복사본에서 python3 -I app/labs/auth04/check.py 실행 시 duplicate column name: approved_grant_id 재현. patch_15 호출을 제거하고 16_auth.draft.sql 대신 실제 db/16_auth.sql을 읽도록 임시 변경하니 Python 3.12.16, SQLite 3.55.0에서 기존 23/23 통과. 저장소 원본은 유지했다.

앞으로는 현행 DDL을 그대로 읽어 검증한다. 열이 없을 때 자동으로 추가하면 배포본에서 열이 사라진 결함을 가릴 수 있다. 구버전 설치본은 과거 커밋과 별도 업그레이드 시험에서 재현한다. 누락 열·복합 FK 변경 시 실패하는지 확인한다.

## 2. R-01 계정 관리자와 범위 관리자 분리

[UserAdmin](https://github.com/smg10djr/PRJ-001/blob/9054833bb71ab374699c7fae0e2cc8de844c2880/app/wms/lib/wms/user_admin.rb)은 grant!·revoke!에서 쌍을 확인하지만 create_user!·disable!·enable!에서는 [Grants.any_open?](https://github.com/smg10djr/PRJ-001/blob/9054833bb71ab374699c7fae0e2cc8de844c2880/app/wms/lib/wms/grants.rb)를 사용한다. 중지는 D11에 따라 모든 부여를 회수한다. 따라서 한 쌍 관리자가 다른 쌍의 업무까지 중단시킬 수 있다. ADR-DEV-014는 계정 동작의 범위와 위임 한계를 명시하지 않아 정책 보완이 필요하다.

- USER_ADMIN은 정확한 쌍의 일반 역할 부여·회수만 허용한다. 지역 업무를 중단하려면 그 쌍의 부여만 회수한다. 관리자 역할 위임과 전역 계정 관리 권한 부여는 일반 grant!로 허용하지 않는다.
- 전역 생성·중지·재활성화는 별도의 신뢰된 운영 권한으로 분리한다. 초기에는 검증된 단회 등록 관리자를 명시적으로 지정하는 운영 경로를 검토한다. BOOTSTRAP 이력 자체를 영구 권한으로 쓰지 않는다. 운영 권한 부재·중지 상태면 거절한다. 자기 관리 금지, 마지막 관리자 보호, 회수·복구 절차를 포함한다.
- 활성 부여 전체가 관리자 범위에 속하는지 검사하는 방식만으로는 부족하다. 중지된 사용자와 신규 사용자는 부여가 0건이다. 범위 밖 사용자의 계정 전체 중지와 재활성화를 금지한다. 실제 전역 중지는 D11을 그대로 유지한다.
- 시험은 A 전용 관리자와 B 전용·A+B 겸임·무부여·중지된 사용자, 관리자 위임, 마지막 관리자 중지, 전역 중지 도중 실패 전량 롤백을 포함한다.

## 3. R-02 감사 분류

[Gateway](https://github.com/smg10djr/PRJ-001/blob/9054833bb71ab374699c7fae0e2cc8de844c2880/app/wms/lib/wms/engine_gateway.rb)는 BUSY를 제외한 호출 내부 BusinessEngine::Error를 [record_denied!](https://github.com/smg10djr/PRJ-001/blob/9054833bb71ab374699c7fae0e2cc8de844c2880/app/wms/lib/wms/execution_policy.rb)로 보낸다. 현 작업서에 일치하며 변경 시 4.2와 시험을 함께 개정한다.

- DENIED는 접근 거절, 회수, 직무 분리 위반, 타인 재전송 등 권한 판단에 한정한다. HTTP 상태나 예외 클래스만으로 분류하지 않는다. 권한 검사 지점에서 구조화된 사유를 반환하고 원문 예외 메시지를 저장하지 않는다.
- 수량·상태 오류와 정상적인 중복 요청 충돌은 별도 업무 오류 로그로, DB 장애·BUSY 소진은 운영 로그로 보낸다. 별도 감사 kind나 테이블은 초기에는 추가하지 않는다. 요청 추적 번호·업무·결과 코드로 대조한다. 토큰·본문은 제외한다.
- 시험은 업무 오류 로그 1건과 DENIED 0건, 권한 거절 DENIED 1건, 내부 재시도 중복 0건, 최종 장애 경보를 각각 확인한다.

## 4. R-03 증빙 거절 기록

[EvidenceService](https://github.com/smg10djr/PRJ-001/blob/9054833bb71ab374699c7fae0e2cc8de844c2880/app/wms/lib/wms/evidence_service.rb)는 성공 감사만 쓴다. 등록·승인·취소 권한 부족과 SELF_APPROVAL을 같은 분류기로 기록한다. 등록은 서버가 보류·검수에서 범위를 얻어 원천 중복 결과를 노출하기 전에 검사한다. 업무 트랜잭션이 완전히 종료된 뒤 별도 트랜잭션에서 최종 거절 1건을 쓴다. 실재하고 검증한 FK만 사용한다. 등록 롤백 시 사라진 증빙 번호를 참조하지 않는다. 실패해도 원래 거절을 유지하고 별도 경보를 남긴다. 관리자 거절에도 동일한 규칙을 권고한다.

## 5. R-04·05 원천 충돌과 요청키

[공통 명령](https://github.com/smg10djr/PRJ-001/blob/9054833bb71ab374699c7fae0e2cc8de844c2880/app/prj001/lib/business_engine.rb)과 [반입확정](https://github.com/smg10djr/PRJ-001/blob/9054833bb71ab374699c7fae0e2cc8de844c2880/app/prj001/lib/receipt_document.rb)은 원천 충돌을 본문에 따라 나눈다. [오류 변환](https://github.com/smg10djr/PRJ-001/blob/9054833bb71ab374699c7fae0e2cc8de844c2880/app/wms/lib/wms/error_mapper.rb)은 409가 같아도 사유가 다르다.

- user 모드에서 다른 키로 이미 사용한 source_id를 제출하면 중복·내용 충돌 모두 외부 409 SOURCE_CONFLICT로 통일한다. 본문, 메시지, line_no 등 부가 정보도 일치시킨다. 내부 사유는 제한된 진단 로그에서만 유지한다. legacy는 종전 계약을 유지한다.
- 같은 키는 현 D13의 최초 실행자·범위 검증을 먼저 수행한다. 타인·근거 누락은 403, 본인 동일 본문은 기존 결과, 본인 변경 본문은 409 REQUEST_CONFLICT. 원천 충돌과 구분한다.
- request_key의 서버 단독 발급은 보류한다. 클라이언트가 첫 제출 전 무작위 UUID v4 등을 만들어 저장하고 타임아웃 시 같은 키로 재전송한다. 기존 ERP 연계의 안정적인 키와 호환성을 유지한다. 무작위 키는 추측 위험만 줄인다. 이미 알려진 키의 선점까지 막아야 하면 인증된 주체·업무에 귀속된 사전 발급이나 신뢰된 연계별 이름 공간을 별도로 설계한다. 단순 서버 발급이나 기존 UK에 user_id를 추가하는 변경은 채택하지 않는다.
- 응답 유실 재전송, 다른 키에서 원천 동일·상이 본문의 외부 응답 비교, 다른 사용자, 일반 명령과 다건 전표, 실제 SQLite 두 연결 경합을 시험한다. 모의 AT12와 구분한다.

## 검증 범위와 순서

병합 전 우선순위는 R-01 및 R-04, R-02·03의 분류와 기록, 스크립트 정리다. R-05의 발급 정책 강화는 AUTH-05에서 다룰 수 있다. 실제 사용자 모드 공개 전 두 연결 경합 및 verifier 설정을 검증한다. AT16은 AI 연결 시, AT18은 P07에서 실행한다.

결과서의 10단계와 시험 건수는 보고치다. 이번 검토는 지정 경로의 정적 대조와 임시 SQLite 실험이며 전체 Ruby 시험 및 브랜치 CI를 독립 확인하지 않았다. 변경은 본 검토서와 작업 일지에 한정했다. PR 생성·브랜치 수정·병합은 수행하지 않았다.

참고 [OWASP 권한 관리](https://cheatsheetseries.owasp.org/cheatsheets/Authorization_Cheat_Sheet.html) · [감사 로그](https://cheatsheetseries.owasp.org/cheatsheets/Logging_Cheat_Sheet.html)
