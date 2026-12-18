# REF-008 · 재고이동·보류·해제

[요약](PRJ-001-REF-008-Summary.md) · [비교 위키](../wiki/아키텍처/ERPNext비교.md) · [종합 판단](PRJ-001-REF-016-result.md) · [재현 코드와 시험 범위](PRJ-001-REF-007-016-checks.md)

**일반 보류는 수량을 제한하고 피킹 부족은 해당 구획을 차단한다.**

보관장 보유 40, 할당 30에서 일반 보류 5를 적용하면 가용은 5다. 똑같은 수량을 PICK_SHORTAGE로 시험하면 구획 전체가 제외되어 가용은 0이다. 미할당 예약 3까지 남아 있으면 raw_available은 −3이다. 이 차이는 추가 확보가 필요한 부족량으로 노출한다.

## 수량 이동과 사용 제한

ERPNext Stock Entry는 출발·도착 원장 목록을 만들고 제출 시 출발 처리 후 필요한 묶음 평가를 다시 계산하고 도착을 처리한다. 취소 시 순서를 뒤집는다. Stock Reservation Entry는 원문서에 대한 확보를 표현한다. 이 두 경로에서 PRJ-001의 실사 종결 조건까지 동일하다고 볼 근거는 없다.

| 상황 | PRJ-001 기록 | 총보유 | 해제 조건 |
|---|---|---:|---|
| 적치·피킹 | 하나의 WORK_EVENT와 출발·도착 STOCK_LEDGER | 불변 | 반대 이동은 별도 업무 |
| 일반 보류 | STOCK_HOLD와 HOLD 사건 | 불변 | 활성 보류에 RELEASE_HOLD |
| 피킹 부족 | 부족 보류 및 구획 통제 | 실사 전 불변 | 실사 확인과 승인 |
| 감모 확정 | 보류 종결과 ADJUST_OUT | 실제 손실만 감소 | 승인 증빙 한 번 소비 |

## 예외 판단

출고장에 이미 이동한 50개를 보관장의 새 주문 가용량에 더하지 않는다. 부족 구획에 남은 할당 30개는 자동 소멸하지 않는다. 다른 구획으로의 재배정과 주문 감량은 별도 판단이다. ERP 연계 시 일반 보류를 가상의 창고 이동으로 변환하면 물리 이동이 없는 곳에 수불이 생긴다.

**08-A** · 동일 초기 상태에서 사유별 계산을 비교했다. 보유 합 90은 불변이고 가용 5, 0, −3을 확인했다. 사유 변경과 예약 3은 뷰의 경계 시험용 직접 입력이다. 실제 보류 전환 명령을 실행한 것은 아니다.

**08-B** · release_hold는 이미 해제된 행과 피킹 부족의 일반 해제를 막고 개시일 이전의 해제를 검사한다. 실사 후 해제 직전 같은 구획으로 적치를 시도하는 경합, 동일 해제 재전송은 별도 앱 시험 항목이다. 수량 부족 경고와 외부에 약속할 수 있는 수량을 나누고 내부 음수는 보존한다.

## 근거와 검증 범위

[Stock Entry](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_entry/stock_entry.py#L2809-L2833) · [예약](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_reservation_entry/stock_reservation_entry.py#L70-L94) · [보류·해제](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/lib/restrictions.rb#L32-L174) · [가용량 뷰](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/db/01_schema.sql#L110-L123) · [부족 처리](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/lib/outbound_changes.rb) · [예외 정책](../30-decisions/ADR-DEV-007-Outbound-Exceptions.md)

기준은 PRJ-001 8bf8df6과 ERPNext v15 cd8b39d다. SQLite 시험과 앱 소스 검토를 구분했다. ERPNext·Rails 앱 및 PostgreSQL은 이번에 실행하지 않았다.
