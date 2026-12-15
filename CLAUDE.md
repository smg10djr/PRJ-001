# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

@AGENTS.md

## 명령

Python 3.9 이상 필요. 프로젝트 루트에서 실행한다.

```powershell
# 최초 1회: 반입 ERD V1.2 검토본 생성 (docs/50-results/INBOUND-ERD-check-v1.2.md)
py -3 tools/inbound.py build

# 반입 작업 전후: 11개 소스·8개 엔터티 일치 확인
py -3 tools/inbound.py check

# 단위 테스트: 차단 조건 3종 검증
py -3 tools/test_inbound.py -v
```

`check` 실패 시 변경을 멈추고 오류와 경로를 보고한다. 검사 우회, 기준 해시 변경, 생성본 삭제·직접 편집은 금지한다.

## 현재 상태

물류 재고관리의 학습·설계 문서 저장소다. `app/`이 아직 없어 애플리케이션 빌드·린트 명령이 없다. 기술 스택도 미정이다(Java + Spring + MyBatis 또는 Rails 8, Oracle 19c 또는 PostgreSQL — `docs/30-decisions/ADR-001.md`). 반입 업무 ERD V1.2(`ADR-002`, 2026-12-14 승인)가 현재 유일한 approved 설계이며 구현은 미승인이다.

`docs/90-reference`의 Java·Rails ZIP에 든 README와 테스트는 참고 예제의 것이며 이 저장소의 명령이 아니다. 예제의 가정(사전 생성된 구획, 단일 소유자 등)과 DB 동작은 여기서 검증된 적이 없다.

## 문서 구조

`docs/`는 Obsidian 보관함이다. `[[이름]]` 링크는 폴더와 무관하게 파일명으로 연결되므로 파일명을 중복시키거나 바꾸면 링크가 깨진다. frontmatter의 `status`는 study(참고) → draft(제안) → approved(승인) → implemented(구현 근거 연결) / deprecated(대체됨)이다(`10-study/Guide.md`).

추적 흐름은 `INT-00x`(인터뷰, 10-study) → `REQ-00x`와 `TC-00x`(20-spec) → `JOB-00x`(40-tasks) → 결과(50-results, 양식은 `Result.md`)이며 번호가 서로 대응한다. 색인은 `20-spec/Trace.md`, 미결 쟁점은 `30-decisions/Decision.md`다.

첫 구현 경로는 `TASK-001`(분석) → `TASK-002`(반입 이벤트 엔진, 테스트 T1~T6) → `JOB-002`(검수 연동)이다. `ADR-001`의 승인이 선행 조건이다. `JOB-007`의 엔진 검증은 `TASK-002` 결과를 참조하고 새로 만들지 않는다.

`PRJ-001-Obsidian-Review/`는 `docs/`의 복습 노트와 점검 결과를 복사한 묶음이다. 원본은 `docs/` 쪽이다.

## 도메인 모델의 큰 그림

엔터티 카드는 `docs/25-model`, 색인은 `Model.md`다.

- `STOCK_SLICE`(소유자·센터·위치·상품·LOT·재고상태)가 재고의 단위이고, `STOCK_BALANCE`는 구획당 한 행(`ON_HAND_QTY`, `ALLOCATED_QTY`)이다.
- 업무 사건은 `WORK_EVENT`(`SOURCE_SYSTEM` + `SOURCE_KEY`로 재전송 식별, `PAYLOAD_HASH`로 내용 비교), 수량 증감은 `STOCK_LEDGER`(반입확정은 양수 1행, 적치는 음수·양수 2행)다. 이벤트 등록·현재고 갱신·원장 추가는 한 트랜잭션이다.
- 수량이 바뀌는 시점: 도착·검수 합격은 보유를 늘리지 않고 반입확정이 늘린다. 적치·피킹은 센터 안 위치 이동이다. 예약은 신규 가용을 줄이고, 할당은 구획을 지정할 뿐 다시 차감하지 않으며, 반출확정이 보유를 줄인다.
- 확정 상세(`RECEIPT_LINE`) 하나가 이벤트 하나다. 같은 검수의 C1·C2는 서로 다른 키를 갖는다. "확정 합계 ≤ 검수 합격량"은 엔진이 아니라 상위 전표 서비스의 책임이다.

ERD는 두 버전이 있다. 초기 v0.1(60개 엔터티)과 V1.1(33개 카드, `25-model`)은 범위가 다르다. 이름이 같다고 같은 정의로 보거나, 없다고 삭제된 것으로 추정하지 않는다. 특히 기존 `RESERVED_QTY`를 `ALLOCATED_QTY`로 단순 치환하지 않는다.

수량 검산 예시는 `INV-001`(예정 100, 확정 30·25·40·5)을 기준으로 한다. 검토 요청서의 60·30·10 분할은 별개 시나리오이므로 섞지 않는다.
