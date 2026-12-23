# app/wms 작업 규칙

루트 `CLAUDE.md`에서 옮겼다. `app/wms` 아래 파일을 다룰 때만 읽힌다.

## P09 엔진 연결 규칙 (2026-12-17)

Rails API·화면에서 `app/prj001` 엔진을 부를 때 지킨다. 근거와 확인 방법은 [P09 작업 문서](../../docs/40-tasks/PRJ-001-P09.md)에 있다.

- E1 `authorize`, `approval`, `partial_policy`, `business_day`는 서버가 만든다. 요청 파라미터에서 받지 않는다. 실제 역할·증빙 검사 연결 전에는 실사·검수 처분 화면을 시험용으로만 연다.
- E2 엔진 호출을 `transaction`으로 감싸지 않는다(`OUTER_TRANSACTION`). 엔진 호출 시험은 transactional tests를 끈다.
- E3 `request_key`는 폼 생성 시 발급하고 재전송 때 그대로 보낸다. `REQUEST_CONFLICT`는 사용자에게 알린다.
- E4 엔진 사유 코드, `RecordNotFound`, SQLite BUSY를 한 곳에서 API 응답으로 바꾼다. BUSY만 같은 키로 제한 재시도한다.
- E5 SQLite는 기능 확인용이다. 동시성·성능 판정은 P07·P08(PostgreSQL)에서 한다.
- E6 (AUTH-04) `authorize:` 자리에는 요청마다 만든 정책 객체(`Wms::ExecutionPolicy`, 다섯 훅)를 넘긴다. user 모드에서 Proc를 엔진에 넘기지 않는다(Proc는 legacy 모드와 기존 시험 전용이며 엔진이 `Legacy`로 감싼다). 성공·재현 감사 행은 엔진 트랜잭션 안에서 쓰고, 거절 감사 행은 롤백 뒤 새 트랜잭션에서 쓴다. BUSY 재시도는 정책 객체를 새로 만든다. 권한 3표에 `REPLACE`·`DELETE`를 쓰지 않는다.
- 실사 허용 범위는 [ADR-DEV-028](../../docs/30-decisions/ADR-DEV-028-Count-Beyond-Shortage.md)을 따른다. 그 구획의 다른 할당과 보류 이상, 장부 이하만 받고 밖은 `COUNT_VARIANCE`로 거절한다. 화면은 사유와 허용 범위를 보여 준다. 장부 초과 처리를 새로 구현하지 않는다.
