---
status: review
date: 2026-12-17
baseline: bea9028
---
# P06-B-02 실사 증빙 필수화 영향도 독립 검토

[ADR-DEV-010](../../30-decisions/ADR-DEV-010-Count-Evidence.md) · [결과서](../../50-results/PRJ-001-P06-B-02-result.md) · [CI](https://github.com/smg10djr/PRJ-001/actions/runs/50019203190/job/154188045697)

## 판정

영향도 조사와 SQLite 9단계 통과 기록은 일치한다. 엔진 184건과 Rails 46건은 변경 전 기준이다. GitHub 소스와 CI 로그를 대조했으며 신규 회귀 시험을 실행하지 않았다. 아래 MISSING 변경은 추가 범위 제안이다.

|질문|권고 및 근거|
|---|---|
|1 범위|기승인 SHORTAGE_COUNT부터 적용한다. MISSING도 같은 완료 기준을 권고하며 별도 변경 단위로 구분한다. PASS·DAMAGE·WRONG_PICK을 실사 증빙 필수로 바꾸지 않는다.|
|2 비영속 증빙|재고 변경 성공 경로는 WMS에 저장된 승인 증빙만 허용한다. 테스트 대역은 조회 실패·잘못된 응답 등 거절 시험에 쓸 수 있다.|
|3 기존 분기|승인자만 확인하는 성공 분기를 제거하고 verify_count_evidence로 일원화한다. 콜백 미연결·빈 결과·미등록·비영속은 EVIDENCE_REQUIRED로 거절한다. 조회 장애 시에도 승인 경로로 우회하지 않는다.|
|4 시험|기존 판정과 수량 단언을 보존하고 준비 데이터를 변경한다. 요청마다 새 ID를 발급하면 재전송 검증이 무효가 된다.|
|5 재전송|현행 순서를 유지한다. 권한 및 범위를 확인한 뒤 완료 결과를 조회하고 신규 명령에만 증빙을 소비한다.|

## 코드 근거와 보완

- [실사 확정](https://github.com/smg10djr/PRJ-001/blob/bea9028bc7aeca8e320bbd4f894b17128e682376/app/prj001/lib/restrictions.rb#L128-L187)은 미연결·미등록 조합에서 승인만으로 진행할 수 있다. 비영속 대역을 주입하면 목적 검사와 조건부 소비가 생략된다. 감모량 0도 SHORTAGE_COUNT 부모 사건으로 소비한다.
- [감모 처분](https://github.com/smg10djr/PRJ-001/blob/bea9028bc7aeca8e320bbd4f894b17128e682376/app/prj001/lib/outbound_changes.rb#L241-L313)은 비영속일 때 목적·현재 불량 잔량 대조와 저장소 소비가 생략된다. CHECK_ACTION은 남는다. 두 업무 모두 persistent 표시만 신뢰하지 말고 서버 저장 행을 기준으로 검증한다. [consume!](https://github.com/smg10djr/PRJ-001/blob/bea9028bc7aeca8e320bbd4f894b17128e682376/app/prj001/lib/count_evidence.rb#L114-L126)의 조건부 갱신이 정확히 1행이어야 하고 실패 시 명령 전체를 롤백한다.
- [실행 준비](https://github.com/smg10djr/PRJ-001/blob/bea9028bc7aeca8e320bbd4f894b17128e682376/app/prj001/lib/business_engine.rb#L93-L107)에서 업무 코드·시나리오 버전·정규화 입력으로 해시를 만들고 범위와 권한을 확인한다. [실행 및 재현](https://github.com/smg10djr/PRJ-001/blob/bea9028bc7aeca8e320bbd4f894b17128e682376/app/prj001/lib/business_engine.rb#L164-L188)에서 WMS와 request_key로 조회하고 기존 건이면 해시와 결과를 확인한다. 신규 건에서만 업무일과 시나리오를 실행한다. 유일성 경합도 롤백 후 기존 결과를 재조회한다. 과거 명령은 대상 조회 가능, 현재 권한 유효, 해시 동일, 완료 결과 존재가 전제다. 과거 이력에 증빙을 소급 생성하지 않는다.
- [Rails 게이트웨이](../../../app/wms/lib/wms/engine_gateway.rb)는 반입확정만 연결한다. [접근 정책](../../../app/wms/lib/wms/access_policy.rb)은 창고·화주 쌍과 명령을 확인한다. 개인 신원과 승인 권한은 별도 AUTH-01 과제다. 단일 토큰에 개인 승인 권한을 부여하지 않는다. 사용자별 재현 권한도 AUTH-01에서 정한다.

## Claude Code 회귀 인수 기준

|ID|시험 준비 및 기대 결과|
|---|---|
|SC-01|열린 보류와 정상 수량으로 콜백 없음, 미등록, 비영속을 각각 시험한다. 승인자가 유효해도 거절하고 신규 사건과 재고 변경이 없어야 한다.|
|SC-02|유효한 저장 증빙과 approval 미연결로 MANAGER_REQUIRED를 보존한다. 범위 초과 COUNT_VARIANCE, 이미 해제된 보류 NOT_OPEN_SHORTAGE는 기존 선행 판정을 유지한다.|
|SC-03|변경 전 형식의 완료 명령을 준비한다. 동일 키·내용은 기존 결과, 다른 내용은 REQUEST_CONFLICT, 권한 철회는 DENIED, 결과 누락은 INCOMPLETE를 기대한다. 재현 시 신규 소비·사건·원장 0건을 확인한다.|
|SC-04|register → approve로 발급받은 ID를 재사용한다. 정상·차이 0·관측 0·소수 수량·실패 후 재시도·동시 소비를 검증한다. 롤백 뒤 승인 상태와 잔량을 대조한다.|
|ME-01|MISSING 확대 시 EX8-12A~E와 p06 test_09~10의 대역 의존성을 점검한다. 잔량 변경 및 재사용 거절, 출하량 보존, CHECK_ACTION과 소비의 동시 롤백을 유지한다. 기존 test_11~13도 재실행한다.|
|ME-02|불량 10개 중 5개 감모 후 나머지 5개도 감모하는 시험은 첫 관측 이후 새 이동이 발생한다. 두 번째 증빙은 변경된 잔량과 원장 기준으로 재관측·재승인한다.|

app/prj001에서 ruby bin/p06.rb 및 ruby bin/check.rb -v를 실행한다. 별도 lab의 과거 예제는 영향 목록에 구분한다. 기존 시험 삭제·건너뜀, DDL, 시나리오 버전·해시, P09-02 변경은 이번 제안에서 제외한다.
