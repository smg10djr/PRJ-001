# PRJ-001 · 반입 설계 검증

[프로젝트 시작](docs/00-Start.md) · [개발 지침](AGENTS.md) · [승인 경계](docs/30-decisions/ADR-002.md) · [구현 결정 초안](docs/30-decisions/ADR-001.md)

## 반입 V1.2 검토본 열기

Codex와 PowerShell은 이 파일이 있는 프로젝트 루트에서 사용한다. Python 3.9 이상과 표준 라이브러리만 필요하다. Windows에서 `py -3`을 사용할 수 없으면 같은 버전의 `python`으로 실행한다.

```powershell
py -3 tools/inbound.py build
py -3 tools/inbound.py check
py -3 tools/test_inbound.py -v
```

최초 실행 시 build가 [검토본](docs/50-results/INBOUND-ERD-check-v1.2.md)을 만든다. 이후에는 check로 일치 여부를 확인한다. Obsidian에서는 해당 파일을 읽기 보기로 연다. 기존 Inbound-v1.2-generated.md는 이전 수동 검증 기록이며 검사 대상에서 제외된다.

검사기는 ADR-002, REQ-002, INBOUND-ERD-v1.2와 반입 카드 8개에 대해 승인 상태, 프로젝트, 버전, ADR 범위와 SHA-256을 확인한다. UTF-8 BOM과 줄바꿈 차이는 무시한다. 학습용 검토 자료와 외부 참조 STOCK_SLICE, WORK_EVENT의 상세 구조는 입력에 포함되지 않는다.

실패하면 BLOCK 메시지와 대상 경로를 보존하고 승인본과 차이를 검토한다. 기존 생성본을 삭제하거나 해시를 맞춰 통과시키지 않는다. 차단 테스트는 임시 폴더에서 승인 상태 변경, 컬럼 추가, 생성본 편집을 각각 시험한다.

## 구현 전 확인

PASS는 고정된 V1.2 문서와 검토본의 일치를 뜻한다. 승인자 인증, 업무 규칙의 완전성, DB 스키마와의 일치는 검사하지 않는다. 새 설계 버전은 변경 제안과 승인 기록을 남기고 해당 버전의 검사 기준을 별도로 검토한다.

[검수 출처 작업서 초안](docs/40-tasks/TASK-IN-검수-초안.md)은 요구사항과 테스트를 연결하는 예시다. 물리 설계, 구현 기술, 기능 작업서 승인은 별도로 진행한다.
