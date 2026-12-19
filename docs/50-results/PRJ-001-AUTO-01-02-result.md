# AUTO-01·02 대화 정리 및 모의 검증 기록

2026-12-19 · [위키 문답과 설계 변경 이력](../wiki/아키텍처/AI개발오케스트레이터.md) · [통합안](../20-spec/automation/AUTO-01-v1.2.md) · [실행안](../20-spec/automation/AUTO-02-v1.0.md)

기준 main e9755828eb18fe95183c1d5ad6a993e495436694. 변경 범위는 docs 안의 설계서·도형, 재현 자료, 위키·현황 및 일지다. [전체 변경 이력](https://github.com/smg10djr/PRJ-001/commits/main/docs/20-spec/automation)에서 관리한다. Claude의 ERD V1.1 수정 의견을 AUTO-01에 반영했다. 최종판과 실행 모형에 대한 별도 독립 검토는 수행 전이다.

## 재현

저장소 루트에서 Python 3.12.16으로 재실행했다. 형식 검사는 jsonschema가 필요하며 모의 판정은 표준 라이브러리만 사용한다.

```sh
python docs/50-results/automation/check_contracts.py
python docs/50-results/automation/simulate.py
```

| ID | 입력과 기대 | 재실행 결과 |
|---|---|---|
| AUTO-01 | [계약 검사](automation/check_contracts.py)에서 정상 응답 수용, 임의 명령·필수값 누락·범위 확대 거부 | Claude 4, Codex 4, 작업서 6건 모두 기대와 일치 |
| AUTO-02 | [판정 모형](automation/simulate.py)에서 변경 범위, 선점, 시험·검토 증적, 비용, 반복 실패 판정 | 31건 모두 기대와 일치. [기대값과 실제값](automation/results.json)과 출력 비교 일치 |

[작업서 예시](automation/contracts/task.example.json) · [작업서 규격](automation/contracts/task.schema.json) · [Claude 규격](automation/contracts/claude.schema.json) · [Codex 규격](automation/contracts/codex.schema.json) · [독립 실습용 수동 예제](automation/dry-run.yml)

예제는 별도 실습 저장소 루트를 전제로 작성했고 docs에 보관하므로 이 경로에서 Actions로 실행되지 않는다. 자동화 설치·유료 AI 연동·실제 PR 작성은 기록 요청의 범위 밖이다. 형식 검사와 모의 판정은 WMS 시험 수나 AUTO-01 인수시험 T01~T17의 통과 수에 합산하지 않는다.

[운영지침](../wiki/운영지침.md), [지도](../wiki/index.md), [PM-03](../40-tasks/PRJ-001-PM-03.md)을 적용해 아키텍처·개발현황·작업 일지·위키 변경 기록을 연동했다. PM-02 자동 구간과 WMS 구현 단계는 유지했다.
