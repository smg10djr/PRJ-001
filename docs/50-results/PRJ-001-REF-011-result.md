# REF-011 · 동시성·잠금·멱등성

[요약](PRJ-001-REF-011-Summary.md) · [비교 위키](../wiki/아키텍처/ERPNext비교.md) · [종합 판단](PRJ-001-REF-016-result.md) · [재현 코드와 시험 범위](PRJ-001-REF-007-016-checks.md)

**동일 요청의 재전송과 서로 다른 주문의 재고 경합은 별개로 검증한다.**

재전송은 요청 키와 저장한 결과로 처리한다. 서로 다른 두 주문이 가용 10개에 각각 8개를 요청할 때는 창고·화주·상품 통제 행에서 잔량을 다시 검사해야 한다. 요청 키가 다르면 중복 방지 제약만으로 초과 예약을 막을 수 없다.

## 코드 대조

ERPNext lock_bins는 존재하는 Bin 이름을 정렬해 FOR UPDATE로 잠근다. 아직 없는 Bin은 같은 방법으로 잠글 수 없어 _create_bin이 SAVEPOINT와 유일성 충돌 후 재조회로 처리한다. 이 함수가 모든 전표 경로에서 동일한 시점에 호출된다고 가정하지 않는다.

PRJ-001은 source_system과 request_key의 복합 유일성, 내용 해시와 결과를 사용한다. 같은 키의 충돌은 실패 트랜잭션 종료 후 정책을 다시 적용해 재현한다. 업무사건의 source_key는 요청 키와 역할이 다르다. 여러 지시·구획을 건드리는 경로에서는 자원별 정렬과 종류 간 잠금 순서를 함께 점검해야 한다.

| 상황 | 올바른 판정 | 이번 근거 |
|---|---|---|
| A 미커밋, B 같은 키 | B가 선행 완료 전에 중복 반영하지 않음 | SQLite 독립 연결, 대기 0에서 locked |
| A 커밋 후 B 재시도 | 접수 1행 보존 | 같은 원천·키로 다른 PK를 넣어 UNIQUE 확인 |
| A 롤백 후 B 재시도 | B가 동일 키 등록 가능 | 두 번째 시험 키로 확인 |
| 같은 키에 다른 본문 | REQUEST_CONFLICT | Ruby replay 소스 |
| 성공 후 응답 유실 | 현재 권한 확인 후 저장 결과 재현 | 기존 P07-D PostgreSQL 결과서 참조 |

## 운영 이행 시험

**11-A** · 두 SQLite 연결의 실행 순서를 통제한 실험이다. 독립 스레드 처리량, PostgreSQL 행 잠금이나 Rails 응답을 재측정하지 않았다. 저장소의 P07-D는 PostgreSQL 16 연결 단절 전후의 결과를 별도로 보고한다.

**다음 회귀시험** · 동일 가용 10에 다른 두 키로 각 8을 동시에 요청한다. 전량 처리 정책에서는 한 건 성공, 최종 가용 2, 열린 예약 8이 기준이다. 서로 반대 방향으로 구획 두 개를 이동할 때도 정렬된 잠금 순서와 실패 후 전체 롤백을 비교한다. 재시도 횟수·잠금 대기·중복 처리·거절 사유를 따로 기록한다.

## 근거와 검증 범위

[Bin 잠금과 생성](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/utils.py#L316-L368) · [명령 재현](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/lib/business_engine.rb#L228-L283) · [예약 잠금](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/lib/business_engine.rb#L476-L512) · [재시도 분류](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/wms/lib/wms/busy.rb) · [PostgreSQL 이식 결정](../30-decisions/ADR-DEV-018-P07-PostgreSQL.md) · [기존 단절 시험](PRJ-001-P07-D-result.md)

기준은 PRJ-001 8bf8df6과 ERPNext v15 cd8b39d다. SQLite 시험과 앱 소스 검토를 구분했다. ERPNext·Rails 앱 및 PostgreSQL은 이번에 실행하지 않았다.
