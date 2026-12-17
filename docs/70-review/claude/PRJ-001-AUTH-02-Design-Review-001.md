---
project: PRJ-001
id: AUTH-02-REVIEW-CLAUDE-001
status: review
date: 2026-12-17
baseline: fb4d334
database: SQLite (PostgreSQL 미실행)
---
# PRJ-001 AUTH-02 물리 설계 독립 검토 (Claude)

기준 커밋 `fb4d334`(AUTH-02 산출물은 `592d9b9`). 업무 소스·DDL·ERD·기존 시험은 수정하지 않았다. 반례 코드는 [app/labs/auth02_review](../../../app/labs/auth02_review/review_check.py)에 격리했고 `:memory:` SQLite만 쓴다. 대상은 [ADR-DEV-013](../../30-decisions/ADR-DEV-013-AUTH-Policy.md), [통합 ERD V2.5](../../25-model/PRJ-001-Integrated-ERD-v2.5.md), [AUTH-02](../../25-model/PRJ-001-AUTH-02.md), [실행 결과](../../50-results/PRJ-001-AUTH-02-result.md), [후보 DDL](../../../app/labs/auth02/auth02.draft.sql), [check.py](../../../app/labs/auth02/check.py)이다. 실제 권한 표 적용과 Rails 인증 구현은 하지 않았다.

## 0. 결론

- **세 표의 키·복합 FK·부분 유일 인덱스는 정책 D1~D5를 SQLite에서 의도대로 막는다.** 복합 FK는 필요하고 성능 비용은 작다. 작성자의 42개 단언은 재실행해 모두 통과했다.
- **그러나 지금 설계로는 구현할 수 없는 지점이 둘 있다(High).** ① 성공 감사를 업무 커밋과 같은 트랜잭션에 넣어야 하는데 엔진이 바깥 트랜잭션을 거절한다. ② 재전송 때 최초 실행자를 확인하려면 현재 엔진의 재전송 경로보다 앞선 훅이 필요하다. 둘 다 DDL이 아니라 엔진 호출 계약의 변경이다.
- **보호 트리거 6개는 그대로 채택하지 않을 것을 권고한다.** Rails 연결은 `recursive_triggers`를 켜지 않아 REPLACE로 부여 회수와 사용자 신원 보호를 우회할 수 있음을 실행으로 확인했다(R04, R06). ADR-DEV-004는 트리거를 기각했고 ADR-DEV-013도 보호 장치를 범위 밖으로 뒀다.
- 독립 탐침 26건 중 12건이 결함 후보로 나왔고, 이를 포함해 지적 10건(High 3, Medium 6, Low 1)으로 정리했다. 가장 중요한 구조 문제는 **승인 근거(grant)를 증빙 행이 아닌 별도 감사 행에 두고 조인으로 찾는 점**이다(AU-04). 이 개선은 `count_evidence` 변경이라 별도 승인이 필요하다.
- ChatGPT 설계의 오류로 지적할 것은 §7에 모았다. 핵심은 "롤백한 명령을 참조하지 않는다"는 보장과 "과거 완료 건 재전송 허용"이 엔진·정책과 어긋난다는 점이다.

## 1. 검증 방법

| 구분 | 결과 |
|---|---|
| 기존 AUTH-02 시험 | `python3 app/labs/auth02/check.py` 재실행(실행). T01~T42 42건 통과, SQLite 3.50.4 |
| 신규 독립 시험 | `python3 app/labs/auth02_review/review_check.py` (실행). 26개 탐침: 결함 후보 12, 방어 확인 7, 참고 7 |
| 성능 | 감사 20만 행 단일 트랜잭션 INSERT, 인덱스·트리거 유무별 (실행, 메모리 DB 단일 연결) |
| 코드 분석 | 엔진·Rails 연결 지점은 소스 읽기로 확인(미실행, "예상" 표시) |
| 전체 회귀 | 이번 검토는 앱 소스를 바꾸지 않았다. 직전 `bin/check.rb` 9단계 통과(커밋 fb4d334, GitHub CI 성공)를 기준으로 한다 |
| 미실행 | PostgreSQL, 다중 연결 경합, Ruby 엔진과의 실제 연결, 프로세스 중단 복구 |

check.py는 SQL 판정 로직(`run`, `missing_allowed`)을 Python으로 다시 구현한 시험이다. 통과는 **설계의 자체 일관성**을 보일 뿐 Ruby 엔진·`CountEvidenceStore`와 맞물린다는 증거는 아니다(AU-10).

## 2. 물리 모델 검토

| 항목 | 판단 |
|---|---|
| PK·UK·CHECK | WMS_USER, SCOPE_GRANT, AUTH_AUDIT의 키와 CHECK는 정책과 일치한다. 자기 부여, 계정 중복, 활성·중지 시각 모순, AI 채널 에이전트 누락을 거절했다(R15, R16, T04~05). |
| 복합 FK `(grant_id, checked_user_id, warehouse_id, owner_id)` | **필요하다.** 다른 사용자의 부여를 근거로 쓰는 행은 FK가 거절했다(R15 wrong_user). 부분 NULL은 CHECK 두 개가 막는다(null_user, null_scope). 비용은 부모 UK 인덱스 하나이며 PK와 겹치지만 FK 대상이라 SQLite·PostgreSQL 모두 필요하다. |
| 부분 유일 인덱스 | `uq_grant_open`은 현재 권한 조회에 실제로 쓰인다(R17). 승인·최초 성공 인덱스도 의도대로 동작한다(R19). 부여 이력 조회와 `checked_user_id` 조회는 전체 스캔이다(R18, R20, 참고). |
| 중복 컬럼 | AUTH_AUDIT의 창고·화주·검사 대상은 FK 검증과 거절 행(근거 없음) 때문에 필요하다. 불필요한 중복은 찾지 못했다. |
| 누락된 제약 | 아래 AU-04~AU-09 |
| 승인 근거·최초 성공 근거 보존 | 승인당 1행, 명령당 1행이 DB에서 강제된다. 그러나 그 행이 실제 증빙·명령의 행위자와 맞는지는 DB가 모른다(R07, R08). |
| 회수·재부여 | 회수 후 재부여는 다른 `grant_id`가 되어 기존 증빙을 거절한다(T11~T14). 예약 회수와 재활성화에서 의미가 모호하다(R01, R02). |
| A7 정합 | 기존 7개 엔진 표와 EX-007(28표 78행)은 건드리지 않는다. 외래키는 `command_receipt`, `count_evidence`, `warehouse`, `party`만 참조한다. 그러나 `count_evidence.counted_by/approved_by`는 사용자 표를 참조하지 않는다(R09). |

## 3. 지적 사항

등급: High는 구현 전 해결, Medium은 구현과 병행, Low는 기록. 근거의 R번호는 [review_check.py](../../../app/labs/auth02_review/review_check.py) 출력이다.

### AU-01 · 성공 감사를 업무 트랜잭션에 넣을 수 없다 → High (설계, 엔진 계약 변경 필요)
- 재현(예상): `Executor#run`은 바깥 트랜잭션이 열려 있으면 `OUTER_TRANSACTION`으로 거절한다([business_engine.rb:123](../../../app/prj001/lib/business_engine.rb#L123)). 서비스가 감사 INSERT를 같은 트랜잭션에 넣으려 transaction으로 감싸면 엔진이 거절한다. 감싸지 않으면 감사와 업무가 별도 커밋이다.
- 영향: 엔진 성공 후 감사 INSERT 실패 → D5의 "최초 명령 성공 근거"가 없다(재전송은 NOT_ORIGIN으로 닫히지만 근거 영구 보존이 깨진다). 감사만 성공하고 업무가 롤백되면 존재하지 않는 명령을 참조한다.
- 개선안(추천): 엔진에 `after_apply` 콜백을 추가해 `execute`의 트랜잭션 안(결과 저장 직전)에서 감사 행을 쓰게 한다. `approved_actor`가 이미 트랜잭션 안에서 호출되므로 승인자 재검사 감사(`APPROVER_RECHECK`)는 같은 방식으로 가능하다. 대안은 감사 INSERT를 `approval` 콜백 안에서 쓰는 것이나 최초 성공 시점이 아니라 검증 시점이 된다.

### AU-02 · 재전송 최초 실행자 확인 위치와 과거 명령 정책 → High (엔진 계약 변경 + 정책 결정)
- 재현(예상): `execute`는 `CommandReceipt.find_by(@key)`가 있으면 해시만 확인하고 `replay`로 반환한다. `approval`·`evidence` 콜백보다 앞이다([business_engine.rb:195-197](../../../app/prj001/lib/business_engine.rb#L195)). 요청 해시에 행위자가 없으므로 **같은 키·본문을 다른 사용자가 보내도 결과가 나간다.** AUTH-02의 NOT_ORIGIN 판정을 넣을 자리가 없다.
- 영향: 감사 설계는 `COMMAND_COMMITTED`가 없는 과거 명령은 모두 NOT_ORIGIN이다. [독립 검토 001의 SC-04](../chatgpt/PRJ-001-P06-B-02-Review-001.md)와 [작업서 SC-03/04](../../40-tasks/PRJ-001-P06-B-02-SC.md)의 "과거 완료 건은 해시·권한이 유효하면 재현"과 충돌한다.
- 개선안: 재전송 직전에 호출되는 `replay_check(command_id, scope)` 콜백을 추가한다. 과거 명령(근거 행 없음)은 현재 권한과 해시만 확인하고 재현할지, 닫을지를 정책으로 정한다. 소급 근거는 만들지 않는다.

### AU-03 · 보호 트리거 6개의 연결 설정 의존 → High (운영 위험, 트리거 채택 시)
- 재현(실행): `recursive_triggers=0`에서 `INSERT OR REPLACE`로 회수한 부여를 되살렸고(R04) 사용자 번호를 다른 외부 계정으로 바꿨다(R06). `=1`이면 거절한다(R05). 문서도 이 전제를 적었다([AUTH-02 §4](../../25-model/PRJ-001-AUTH-02.md)).
- 근거: Rails 설정은 풀·시간제한·즉시 트랜잭션만 지정한다([database.yml](../../../app/wms/config/database.yml)). `recursive_triggers`를 켜는 곳은 저장소에 없다(lab 설치기 제외).
- 개선안: §5 참고. 채택하더라도 모든 연결 초기화에 PRAGMA를 두고 시험으로 고정해야 하며, ADR-DEV-004·CLAUDE.md의 "트리거를 추가하지 않는다"를 별도 결정으로 바꿔야 한다.

### AU-04 · 승인 근거가 증빙 행에 없다 → Medium (설계, DDL 변경 승인 필요)
- 재현(실행): 승인 대기(PENDING) 증빙에 `APPROVAL_COMMITTED` 감사 행을 넣을 수 있다(R08). 명령 실행자와 무관한 `COMMAND_COMMITTED` 행도 선점할 수 있고 그 뒤 진짜 행은 UNIQUE로 거절된다(R07). `counted_by/approved_by`는 사용자 FK가 없다(R09).
- 영향: 소비 시 조회 조건(`a.actor_id=e.approved_by AND …`)은 서비스 SQL이다. DB 쓰기 권한을 가진 호출자가 선점·위조할 수 있다. D3의 판정이 별도 표의 조인에 의존한다.
- 개선안(추천): `count_evidence`에 `approved_grant_id`를 두고 `approve`의 조건부 UPDATE가 같은 문장에서 설정한다. 소비 UPDATE의 WHERE에 `approved_grant_id=<현재 확인한 부여 번호>`를 더하면 D3 판정과 소비가 한 문장이다. 감사 행은 설명용으로 남긴다. 이 변경은 15번 DDL 변경이므로 승인이 필요하다.

### AU-05 · 계정 재활성화가 과거 부여를 되살린다 → Medium (정책 결정)
- 재현(실행): `DISABLED → ACTIVE` 갱신이 허용되고 회수하지 않은 부여가 다시 유효해진다(R02). `disabled_at`도 사후 수정된다(R03).
- 개선안: 중지 시 미회수 부여를 같은 트랜잭션에서 회수하거나 재활성화를 금지하고 새 사용자 번호를 쓴다. [AUTH-02 §4](../../25-model/PRJ-001-AUTH-02.md)가 이미 필요성을 적었으나 DDL·서비스 규칙이 없다.

### AU-06 · 예약 회수의 의미 → Medium (정책 결정)
- 재현(실행): `revoked_at`이 미래여도 허용되며 조회는 `revoked_at IS NULL`만 보므로 즉시 회수와 같다(R01).
- 개선안: 예약 회수를 쓰지 않는다고 못박고 서비스는 `revoked_at=현재 시각`만 기록한다. 예약이 필요하면 조회 조건에 시각 비교를 넣는다.

### AU-07 · 영구 보존과 개인정보 → Medium (정책 결정)
- 근거: 사용자 `subject`(외부 계정 식별자)가 삭제 불가 표에 영구 저장된다. 사용자 삭제 방지와 보존 요구가 삭제·비식별 요청과 충돌할 수 있다.
- 개선안: 외부 식별자를 가명 키로 분리하는 방안과 보존 기간 정책을 결정한다. 이 작업은 법무 판단이 필요해 이번 검토에서 결론을 내지 않는다.

### AU-08 · 과거 숫자 행위자와 미종결 증빙 이관 → Medium (이관)
- 재현(실행): 기존 시험과 서비스의 `counted_by=5`, `approved_by=7`에 대응하는 `wms_user` 행이 없다(R24).
- 영향(예상): AUTH 적용 후 이미 `APPROVED`인 증빙은 승인 근거가 없어 소비할 수 없다. [ADR-DEV-011](../../30-decisions/ADR-DEV-011-Count-Required.md)의 소급 발급 금지에 맞게 취소 후 재관측·재승인으로 처리한다.
- 개선안: 사전 점검에서 미종결 `PENDING/APPROVED` 증빙과 보류 목록을 뽑아 이관 전 정리 대상으로 보고한다.

### AU-09 · 가벼운 제약 누락 → Low
- 부여자(`granted_by`)가 중지 계정이어도 허용된다(R11). 부여자 권한 검증과 최초 관리자 등록은 별도 운영 정책이다.
- 부여 감사 행의 `actor_id`가 `scope_grant.granted_by`와 일치하는지 DB가 모른다(R14, 회수도 같음).
- `role_code`는 비공백 문자열이면 모두 허용한다. 오타 역할은 조회에 걸리지 않는 안전한 쪽이다(R10). D2에 따라 코드로 검증한다.
- 같은 사람이 계정을 둘 가지면 D4(승인자 분리)를 DB로 막을 수 없다(R12). 계정 발급 정책으로 해결한다.
- 부여 이력(`user_id`)과 `checked_user_id` 조회는 인덱스가 없다(R18, R20). 화면과 감사 조회가 생기면 추가한다.

### AU-10 · check.py가 증명하는 범위 → Medium (시험 계획)
- 근거: `run`, `approve`, `missing_allowed`는 Python 재구현이다. MISSING은 권한 판정만 실행하고 실제 차감은 하지 않는다(결과서도 인정). 프로세스 중단, 다중 연결, 인증 토큰, 요청 해시는 범위 밖이다.
- 개선안: 구현 시 Ruby 엔진 쪽에 같은 시나리오(SC-03/ME-03의 두 연결 경합 포함)를 `p06_test.rb` 방식으로 만든다. 현재 `bin/check.rb` 9단계에는 AUTH 시험이 없다.

## 4. 보호 트리거 6개 검토

| 트리거 | 실제 적용 필요성 | 서비스 계층 대체 | SQLite 제약 / PostgreSQL | REPLACE·이력 |
|---|---|---|---|---|
| `auth_origin_update` | D5의 직접 보호. 서비스 코드가 UPDATE를 쓰지 않는다면 "우발적 수정" 방지용 | 서비스에서 해당 행에 UPDATE 미발행 + 시험으로 고정. 의도적 직접 SQL은 못 막음 | SQLite는 DB 권한이 없어 트리거가 유일한 DB 보호. PostgreSQL은 `REVOKE UPDATE`와 열 단위 권한이 더 단순하고 plpgsql 함수가 필요 없음 | 갱신 경로라 REPLACE와 무관 |
| `auth_origin_delete` | 위와 같음 | 서비스 미발행 | PostgreSQL `REVOKE DELETE` | **`recursive_triggers=0`이면 REPLACE가 삭제 트리거를 건너뜀**(check.py는 켜진 상태만 시험) |
| `grant_no_rewrite` | **6개 중 가장 가치가 큼.** 권한 행의 사용자·역할·범위가 바뀌면 D3 판정의 전제가 무너진다 | 회수는 `WHERE revoked_at IS NULL` 조건부 UPDATE 1행으로 가능, 나머지 열은 서비스가 UPDATE하지 않음 | PostgreSQL은 열 권한(`UPDATE(revoked_at, revoked_by)`)으로 대체 가능. "한 번만 회수"는 조건부 UPDATE | REPLACE로 우회됨(R04): INSERT가 기존 행을 지우고 되살림 |
| `grant_no_delete` | FK가 이미 감사 행이 참조하는 부여의 삭제를 막는다(R25). 감사 행이 없는 부여만 보호가 추가됨 | 서비스 미발행, 부여마다 `GRANTED` 감사를 같은 트랜잭션에 쓰도록 규칙화 | `REVOKE DELETE` | 위와 같음 |
| `user_identity_fixed` | 신원 재할당 방지. 사용자 번호를 다른 사람에게 넘기면 과거 근거가 오해됨 | 서비스 미발행 | 열 권한(`UPDATE(status, disabled_at)`) | REPLACE로 계정 재지정 가능(R06) |
| `user_no_delete` | FK가 부여·감사가 참조하는 사용자를 막는다(R25). 미참조 사용자만 추가됨 | 서비스 미발행 | `REVOKE DELETE` | 위와 같음 |

- **대용량 INSERT 영향**: 6개 모두 BEFORE UPDATE/DELETE라 INSERT 경로에는 실행되지 않는다. 20만 행 단일 트랜잭션 INSERT는 트리거 포함 3.64초, 트리거 없음 4.20초, 보조 인덱스 없음 3.94초로 차이가 측정 노이즈 안이다(R22). 비원점 감사 행 5만 건 UPDATE도 0.05초와 0.03초(R23). SQLite 메모리 DB 단일 연결 값이며 쓰기 처리량·PostgreSQL 판정이 아니다. 트리거 비용은 문제가 아니라 **연결 설정 의존과 정책 충돌**이 문제다.
- **REPLACE 대책**: 트리거를 쓰더라도 삭제 트리거에만 의존하지 말고 `BEFORE INSERT … WHEN EXISTS(기존 PK)`로 중복 PK 삽입을 거절하는 방식이 설정과 무관하게 REPLACE를 막는다(R26). 대가는 INSERT마다 PK 조회 1회다.
- **권고**: ① 이번 단계에서는 트리거를 적용하지 않는다. ② SQLite 프로토타입은 서비스 규칙과 FK, 위 시험 고정으로 운영하고 ③ PostgreSQL 전환(P07)에서 DB 권한과 열 권한으로 같은 보호를 구현한다. ④ 그래도 SQLite에서 DB 보호가 필요하면 `grant_no_rewrite`와 REPLACE 방지용 BEFORE INSERT 두 개만 별도 승인으로 검토한다.

## 5. 실제 구현 영향도 (예상, 소스 읽기)

| 항목 | 현재 | 필요한 변경 |
|---|---|---|
| Rails 인증·사용자 식별 | [base_controller.rb](../../../app/wms/app/controllers/api/base_controller.rb)의 `authenticate!`는 단일 Bearer 토큰 비교뿐이다. 사용자·세션·`current_user` 없음 | 토큰을 `WMS_USER`로 해석하는 인증 단계. 단일 토큰을 계속 둘지, 전환 시 기존 반입확정 시험([receipts_test.rb](../../../app/wms/test/integration/api/v1/receipts_test.rb))을 어떻게 유지할지 결정 |
| `authorize` | [access_policy.rb](../../../app/wms/lib/wms/access_policy.rb)의 환경변수 `창고:화주` 목록, `RECEIPT_CONFIRM`만 허용 | 요청마다 사용자·역할·범위로 만든 람다. 엔진은 `(code, scope)`만 넘기며 `scope`에는 `product_id`가 포함되지만 부여는 창고·화주 쌍이라 문제없다 |
| `approval` | `approved_actor`가 `(code, scope, facts)`로 호출([business_engine.rb:37](../../../app/prj001/lib/business_engine.rb#L37)). 실행자 ID가 입력에 없다 | 요청별 클로저로 실행자·채널을 캡처. D4(승인자≠등록자≠실행자)와 승인자 현재 권한 재검사를 여기서 한다 |
| `permission` | `CountEvidenceStore.approve/cancel(permission:)` 호출형 | 같은 서비스에서 만들어 전달. 등록·승인·취소 감사를 같은 트랜잭션에서 쓰도록 `register/approve/cancel`에 감사 훅 필요 |
| `CountEvidenceStore.source` | 증빙 조회 콜백. `stored_count_evidence`가 DB 원본과 대조([business_engine.rb:43](../../../app/prj001/lib/business_engine.rb#L43)) | 변경 불필요. 승인 근거를 증빙 행에 두면(AU-04) `lookup`에 `approved_grant_id`만 추가 |
| SHORTAGE_COUNT·MISSING 검사 | `resolve_count`·`verify_missing_evidence`가 `approved_actor` 호출 | 두 곳의 공통 지점이므로 한 곳에서 처리 가능. `@event`가 교체되기 전 부모 사건 ID 확보 규칙은 그대로 |
| COMMAND_RECEIPT 재전송 | 행위자 열 없음, 해시에 행위자 없음 | AU-02의 재전송 훅과 `COMMAND_COMMITTED` 조회. 과거 명령 정책 결정 |
| 새 표 적재 | [engine_schema.rb](../../../app/wms/lib/wms/engine_schema.rb) 목록, `sqlite_check`(EX-007)는 15번을 읽지 않음 | 새 파일 추가 시 Rails 적재 목록만 변경. EX-007 28표·78행은 유지될 것으로 예상 |
| 이관·복구 | — | 백업 → 숫자 행위자 매핑(AU-08) → 미종결 증빙 격리 → 적재 → 거절 시험 → 쓰기 재개. 신규 근거와 회수 내역을 보전한 채 복구 |

## 6. 분류 요약

| 구분 | 항목 |
|---|---|
| 구현 전 해결 | AU-01, AU-02, AU-03(트리거 채택 여부 결정) |
| 구현과 병행 | AU-04(DDL 승인 필요), AU-05, AU-06, AU-08, AU-10 |
| 정책 결정 필요 | AU-02 과거 명령, AU-05, AU-06, AU-07, 단일 토큰 전환 방식, 최초 관리자·부여자 권한 |
| PostgreSQL 전환(P07) | 부여 회수와 소비 경합 두 세션 시험, DB 권한·열 권한 보호, 인덱스 쓰기 비용 |
| 현재 설계 유지 가능 | 세 표의 PK·UK·복합 FK, 부분 유일 인덱스, 자기 부여·계정 중복·AI 채널 CHECK, 회수·재부여의 D3 판정, 증빙 소비 후 재전송 |
| 기록만 | AU-09 |

## 7. ChatGPT 설계에 대한 독립 지적

1. **"롤백한 신규 명령을 참조하지 않는다"(AUTH-02 §1)는 AU-01의 엔진 변경 없이는 성립하지 않는다.** 설계 문서는 같은 트랜잭션을 전제하지만 엔진 계약이 이를 허용하지 않는다.
2. **재전송 설계가 과거 명령을 닫는다.** 검토 001의 SC-04와 어긋나며 AU-02의 결정이 필요하다.
3. **보호 트리거를 "신규 세 표에만 둔 후보"라고 낮춰 설명하지만** ADR-DEV-004의 트리거 기각과 CLAUDE.md의 규칙을 다시 열어야 하는 제안이다. 범위와 승인 상태를 문서에 명시해야 한다.
4. **recursive_triggers 전제**를 문서가 적었지만 Rails 설정에는 없다. 권고가 아니라 구현 필수 조건이다.
5. **승인 근거를 별도 감사 표의 조인으로 찾는 구조**는 D3·D5의 핵심 판정을 서비스 SQL에 맡긴다(AU-04). 증빙 행에 근거를 두는 편이 단순하고 원자적이다.
6. 결과서의 환경 표기(SQLite 3.55.0, Python 3.12.16)는 이 환경(SQLite 3.50.4, Python 3.14.2)과 다르다. 결과는 같았고 영향은 없다. 재현 문서에는 버전을 "실행 시 출력"으로 적는 편이 안전하다.

## 8. 추가 승인이 필요한 사항 (제안, 승인 아님)

| 번호 | 사항 | 필요한 결정 |
|---|---|---|
| A1 | WMS_USER·SCOPE_GRANT·AUTH_AUDIT 실제 DDL 파일 추가 | 물리 설계·마이그레이션 승인 |
| A2 | 보호 트리거 6개 채택 여부 (권고: 미채택, 필요 시 2개) | ADR-DEV-004 예외 승인 |
| A3 | 엔진에 `after_apply`·`replay_check` 콜백 추가 | 엔진 호출 계약 변경 승인 |
| A4 | `count_evidence`에 `approved_grant_id` 추가 | 15번 DDL 변경 승인 |
| A5 | 재활성화, 예약 회수, 과거 명령 재전송, 보존·개인정보, 최초 관리자 | 업무·운영 정책 결정 |
| A6 | Rails 인증 제공자와 단일 토큰 전환 방식 | 구현 범위 승인 |

SHORTAGE_COUNT·MISSING 증빙 필수화는 별도 승인 범위로 이미 구현을 마쳤다([결과서](../../50-results/PRJ-001-P06-B-02-SC-result.md)). 이번 검토는 그 구현과 충돌하는 지점을 찾지 못했다. 다만 `stored_count_evidence`의 `ev==stored` 대조는 AU-04 개선(승인 근거 열 추가) 시 `lookup` 반환값과 함께 갱신해야 한다.
