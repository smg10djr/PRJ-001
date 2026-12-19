# AUTO-03B · 개인 구독 전용 실행 정책 1.3-subscription

2026-12-19부터 이 개인 개발 경로에는 [작업서 스키마](contracts/task.schema.json)와 [예시](contracts/task.example.json)를 우선 적용한다. 이전 AUTO-01 V1.2 및 AUTO-02의 API 예산과 서버 실행 예시는 과거 실증 자료다. 과거 승인 내용을 고쳐서 재사용하지 않는다. 새 작업은 구독 전용 조건과 실제 SHA를 확인해 별도 승인한다.

## 무엇이 달라지는가

- 사용자의 개인 PC에서 로그인된 Claude Code로 구현하고 ChatGPT 로그인 Codex CLI로 검토한다. GitHub에는 승인·코드·CI만 둔다. 구독 토큰과 CLI 인증 파일은 Git이나 Actions에 올리지 않는다. 개인 PC가 꺼지면 새 AI 작업은 진행되지 않는다.
- billing_mode는 SUBSCRIPTION, budget_usd는 0, allow_api_fallback은 false, on_limit은 PAUSED다. 0은 허용 API 예산이다. 구독 실행의 개별 청구액은 NULL, cost_kind는 NOT_APPLICABLE이다. 구독의 잔여 한도 또는 실제 청구액을 산정한 값이 아니다.
- Claude와 Codex 중 하나라도 한도가 소진되면 해당 단계에서 멈춘다. 유료 API, 다른 계정, 다른 공급자로 넘기지 않는다. 한도 복구와 기존 결과 확인 후 해당 단계만 재개한다. 구현이 이미 끝났다면 검토 대기 중에 구현을 반복하지 않는다. 자동 재개 스케줄러는 미연동이다.

## 첫 실행 전 확인

1. [Claude 사용량 설정](https://claude.ai/settings/usage)에서 사용량 크레딧 및 추가 사용을 끈다. Claude Code에는 구독한 claude.ai 계정으로 로그인한다. [구독 범위](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan) · [사용량 크레딧](https://support.claude.com/en/articles/12429409-manage-usage-credits-for-paid-claude-plans)
2. Codex에서 ChatGPT 로그인을 선택한다. ChatGPT 설정의 사용량 또는 Codex 사용량 및 결제에서 자동 충전을 끈다. **기존 크레딧은 한도 초과 후 자동 차감될 수 있다.** 구독분만 사용하려면 사용 가능한 추가 크레딧이 남았거나 잔액이 불명확한 동안 호출을 보류한다. [크레딧 정책](https://help.openai.com/ko-kr/articles/12642688-chatgpt-rate-card-plus-and-pro-plans) · [Codex 인증](https://developers.openai.com/codex/auth/)
3. 별도 로컬 프로필에 API 키, 인증 도우미, 외부 모델 공급자 설정, 프로젝트 훅·플러그인·MCP와 자동 결제 경로가 없는지 확인한다. 기존 사용자 설정을 코드로 삭제하지 않는다. 두 계정 설정을 직접 확인하기 전에는 controls_confirmed를 True로 전달하지 않는다. 이 인수는 호출자의 확인 표시이며 공급자 측 청구 잠금이 아니다.

## PowerShell에서 진단

저장소 루트에서 Python과 jsonschema가 필요하다. CLI를 설치하고 개인 구독 로그인 후 같은 Windows 사용자로 실행한다.

~~~powershell
py -3 -m pip install jsonschema
claude auth status
codex login status
py -3 labs/auto03b_subscription/subscription.py
py -3 labs/auto03b_subscription/test_subscription.py
~~~

인증 출력은 로컬에서만 확인한다. LOGIN_MATCH는 인증 형식 일치만 뜻한다. CHECK_REQUIRED는 미설치·비호환·로그인 불일치·위험 환경 변수 등으로 판단을 보류한 상태다. 예상 형식은 Claude의 authMethod가 claude.ai, apiProvider가 firstParty, subscriptionType이 pro/max/ultra인 JSON과 Codex의 Logged in using ChatGPT다. 버전에 따라 다르면 허용하지 않는다. Windows에서는 .cmd/.bat 래퍼 대신 네이티브 실행 파일을 사용한다.

## 구현 범위

[subscription.py](subscription.py)를 단독 실행하면 인증 진단만 수행한다. invoke는 승인과 작업공간 격리를 끝낸 신뢰된 로컬 호출자가 한 단계씩 사용하는 함수다. 기본값은 실행 보류다. 두 응답은 [Claude](contracts/claude.schema.json) 및 [Codex](contracts/codex.schema.json) 형식으로 재검증한다. OUTPUT_READY는 승인이나 병합 가능 판정이 아니다. 실제 diff, 시험, 반론, 승인 SHA, 선점 검증은 상위 실행기의 책임이다. 모듈은 임의 저장소에서 안전하게 실행할 수 있는 격리 환경을 제공하지 않는다.

한도·로그인 오류·타임아웃 시 PAUSED, 잘못된 작업서·응답 스키마는 BLOCKED다. 통신 실패 뒤에는 외부 작업 증적부터 확인한다. 계정 설정, 사용자별 크레딧이나 잔여량을 자동 조회하지 않으며 이미 시작한 호출 중의 공급자 측 차감까지 제어하지 못한다. 실계정과 GitHub 워크플로는 미연동이다.
