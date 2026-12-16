---
project: PRJ-001
id: ADR-DEV-002
status: approved
date: 2026-12-16
---
# SQLite 프로토타입과 PostgreSQL 전환

사용자는 DB 비용 부담을 줄이고 기능 개발을 빠르게 진행하기 위해 Oracle 19c 목표를 PostgreSQL로 변경했다. 프로토타입 개발 DB는 SQLite다. 이 결정은 ADR-DEV-001과 이전 명세 중 DB 선택 및 적용 순서만 대체한다. 기존 업무 승인 범위, A7 V2.6, ERD V2.3, Rails 8과 Hotwire는 유지한다.

|단계|DB|완료 조건|
|---|---|---|
|현재 · 프로토타입|SQLite|EX-007, 명령 재처리, 롤백, 반입·반출 흐름과 최소 API·화면을 검증한다.|
|기능 확인 후 · 이식|PostgreSQL|독립 스키마를 준비하고 동일 입력으로 결과를 대조한다.|
|운영 준비|PostgreSQL|다중 세션, 장애 복구, 대량 처리와 운영 비용을 확인한다.|

## 이식 시 확인할 사항

- PostgreSQL 전환 시 Rails의 pg 어댑터와 연결 환경을 구성한다. 개발용 SQLite 파일을 운영 DB로 직접 배포하지 않는다.
- SQLite 실습의 lab_seq와 last_insert_rowid()를 PostgreSQL 시퀀스 또는 IDENTITY 기반 키 발급으로 교체한다. 기존 키를 이관할 때는 다음 발급값 충돌 여부를 검사한다.
- 수량은 NUMERIC(18,3)을 기준으로 소수 세 자리, 음수, 반올림과 범위 초과를 시험한다. SQLite의 선언만으로 정밀도가 보장된다고 가정하지 않는다.
- 업무일 및 시각, NULL이 포함된 구획·미할당 확보의 유일성, 부분 유일 인덱스, FK와 오류 뷰를 확인한다. 구버전 DB 전용 SQL을 그대로 적용하지 않는다.
- EX-007의 20단계, 업무 28개 표 78행, 최종 보유·가용 10개, 사건 11개와 원장 14행을 대조한다. 테스트 생성 ID는 업무 식별자로 대응한다.
- BE-007에서 동일 상품 초과 예약과 다른 상품 병렬 처리, 마감 대기, 교착 후 전체 롤백을 별도 연결로 시험한다. G2·G3는 PostgreSQL 실측 전까지 미검증으로 둔다.

[현재 실행 코드](../../app/prj001/README.md) · [변경 결과](../50-results/PRJ-001-DB-SWITCH-001.md) · [이전 실행 기준](https://github.com/smg10djr/PRJ-001/tree/79bdb314698db9852c9b370a4631b609153df942/app/prj001)
