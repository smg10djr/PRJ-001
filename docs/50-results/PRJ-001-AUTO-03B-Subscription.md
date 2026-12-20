# AUTO-03B · 개인 구독 전용 실행 시험

기준 main 17de4fabbcd38c9540dd1da66fb34cad9aaf5611. 사용자가 별도 API 과금 없이 기존 구독을 사용하도록 요청했다. [실행 정책과 PC 설정](../../labs/auto03b_subscription/README.md) · [모듈](../../labs/auto03b_subscription/subscription.py) · [모의시험](../../labs/auto03b_subscription/test_subscription.py) · [위키](../wiki/아키텍처/AI개발오케스트레이터.md)

2026-12-19 Python 3.12에서 python labs/auto03b_subscription/test_subscription.py를 실행했다. 실제 CLI 대신 가짜 응답과 환경 변수를 주입했다.

| 시험 | 기대 | 실제 |
|---|---|---|
| claude / codex | 구독 로그인과 유효 출력, 검토 전용 옵션 | 2건 통과 |
| unconfirmed / api_env | 추가 사용 설정 미확인, 키·CI 환경에서 호출 금지 | 2건 통과 |
| console / codex_key / unknown_plan | API 로그인과 미확인 요금제 보류 | 3건 통과 |
| bad_scope / old_task | API 예산·유료 전환·이전 계약 차단 | 2건 통과 |
| claude_limit / codex_limit / timeout | 한도 오류와 응답 불명 시 재호출 없이 PAUSED | 3건 통과 |

기존 계약 14건 및 모의 판정 31건도 종전 입력으로 재확인했다. 기존 모형은 V1.2 전용이며 신규 구독 계약과 혼용하지 않는다. 독립 검토, Windows 실계정 진단, 공급자 실호출, 계정 설정 변경, 선점 및 Git 연동은 미실행이다. 운영지침 및 PM-03에 따라 지도·위키·상태·일지를 갱신했다. WMS와 CI에는 변경이 없다.
