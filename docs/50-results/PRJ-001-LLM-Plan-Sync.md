---
project: PRJ-001
id: LLM-PLAN-SYNC
status: approved
date: 2026-12-22
scope: LLM 입력 설계·작업서 일원화 (문서만, 구현 없음)
---
# LLM 입력 설계·작업서 일원화 결과

[설계서](../20-spec/PRJ-001-LLM-Input-Plan.md) · [작업서](../40-tasks/PRJ-001-LLM-Plan.md) · [결정 001](../30-decisions/PRJ-001-LLM-Input-Decision-001.md) · [지식 지도](../wiki/index.md)

## 1. 배경

ChatGPT 독립 검토 001~003과 Claude 회신을 거쳐 2026-12-22 사용자가 공동 추천 5건을 승인했다. 이 결정과 Claude Code 인계용 계획서·상세 작업서는 저장소 밖(`D:\Development`)에 있었고, 저장소의 설계서와 작업서에는 번복 전 결정(서명 토큰, `agent_id`에 제안자 기록, 도착 조회 `STOCK_READ`)이 남아 있었다. 사용자 요청("일원화 해주세요")에 따라 저장소 문서를 단일 기준으로 만들었다.

## 2. 변경 파일

| 파일 | 변경 |
|---|---|
| `docs/20-spec/PRJ-001-LLM-Input-Plan.md` | §9를 승인 결정 단일 기준으로 재작성. §4 제안·확정 서버 계약, §5 도구 권한, §6 감사 연결을 결정 1~5로 갱신 |
| `docs/40-tasks/PRJ-001-LLM-Plan.md` | 인계용 계획서·상세 작업서를 통합. LLM-00~05, 인증·저장·확정·화면·조회·제안 도구 상세, T01~T18, 시연 시나리오, 장애 대응 |
| `docs/30-decisions/PRJ-001-LLM-Input-Decision-001.md` | 사용자 결정 001 사본(링크만 저장소 경로로 수정) |
| `docs/70-review/chatgpt/PRJ-001-LLM-Input-Review-{001,002,003,Final}.md` | 교차 검토 기록 사본 |
| `docs/70-review/claude/PRJ-001-LLM-Input-Review-002-Response.md` | Claude 회신 사본 |
| 위키 `인증권한`, `미결사항`, `로드맵`, `개발현황`, `log` | 결정 반영과 과제 행 추가 |

저장소 밖의 `PRJ-001-LLM-Input-Claude-Code-Plan.md`, `-Details.md`는 저장소 작업서를 가리키는 안내로 바꿨다. 나머지 외부 검토 원본은 그대로 두었다.

## 3. 기존 문서와 달라진 점

| 결정 | 이전 | 현재 |
|---|---|---|
| 1 · Q3·Q4 | 확정 API 자격 구분 미정 | 제안자 본인 UI 세션 + CSRF만 확정·취소. MCP·Bearer 거절 |
| 2 · Q2 | 무상태 HMAC 서명 토큰, 영구 테이블 범위 밖 | 제안 테이블 1개, 정책 성공 훅에서 조건부 소비(엔진 무변경), 스키마 ADR 필요 |
| 3 · Q11-3 | `channel='AI'`, `agent_id`=제안자 | 제안 행에 제안자, 결과 ID로 UI 최초 COMMAND_COMMITTED와 연결 |
| 4 · Q11-2 | 조회 전부 `STOCK_READ` | 도착 보조 조회 ARRIVAL_REGISTER, 거절 감사 보완 |
| 5 · 화면 | ID·숫자 중심 요약 | 행별 상품명·단위·LOT·도크명·잔량, 행 수·단위별 합계 |
| 시험 | T01~T11, T03 서명 변조, T06 agent_id | T01~T18. T03 서명 가정 제거, T06 결과 ID 연결, T15 트랜잭션 안 재비교 |

## 4. 검증

- 실행 명령 없음(문서만 변경). `ruby bin/check.rb`, `tools/inbound.py check`는 업무 소스·반입 입력 변경이 없어 실행하지 않았다.
- 새 문서의 상대 링크가 존재하는 파일을 가리키는지 확인했다.
- LLM 기능 시험 T01~T18은 미작성·미실행이다.

## 5. 남은 사항

- LLM-00: 제안 테이블·시연 검증기·자격 종류·감사 연결 ADR과 스키마 승인.
- 개발 재개 조건(MVP S2 적치 완료와 사용자 지시) 미충족.
- MCP SDK, Claude Desktop 설정 형식, SQLite transaction_mode 미확인.

위키 참조: 운영지침·지식 지도 / 인증권한·미결사항·로드맵·개발현황·log 갱신.
