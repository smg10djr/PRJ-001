---
project: PRJ-001
id: LLM-PLAN
status: approved
date: 2026-12-22
baseline: main + PR 92 (LLM 입력 계획 3.3절)
database: SQLite (기능 확인) → PostgreSQL (이후)
---
# LLM 입력 개발 계획 · 준비 사항과 단계 (LLM-01~05)

[LLM 입력 계획(설계 기준)](../20-spec/PRJ-001-LLM-Input-Plan.md) · [MVP 범위 ADR-DEV-024](../30-decisions/ADR-DEV-024-MVP-Scope.md) · [P09-03 작업서(형식 참고)](PRJ-001-P09-03.md) · [인증권한](../wiki/아키텍처/인증권한.md)

**상태: 2026-12-22 사용자가 1.3절 Q11-1~3·Q10·Q12를 "추천대로"로 승인했다. 구현은 승인하지 않았다. 코드는 없고 개발은 ADR-DEV-024에 따라 보류하며 재개는 MVP S2 적치 이후다.** 이 문서는 구현 승인이 아니다. 단계마다 아래 승인 지점을 거친다. 기본 복잡도는 simple-engineering LEVEL 1이다.

## 1. 준비 사항 (착수 전 확인 목록)

### 1.1 코드에서 확인한 사실 (2026-12-22, main 기준)

| 항목 | 확인 결과 | 영향 |
|---|---|---|
| 반입 Action API | `POST /api/v1/inbound-orders`, `arrivals`, `inbound-inspections`, `receipts`, `custody-returns`가 있다. 입력은 ID 기반이다(예: 도착 `lines[].inbound_line_id, actual_product_id, lot_id, arrived_base_qty`). | 제안은 이 입력 형식을 그대로 쓴다. |
| 읽기 API | `stock-slices`, `stock-availability`, `audit-events`, `count-evidences`(목록)만 있다. | 메일 예시에 필요한 **예정 상세·상품·LOT·도크 위치 조회 API는 없다.** |
| 화면용 조회 | `Wms::MasterHints`(마스터 5종, 표당 8줄)와 `Wms::InboundStatusQuery`(최근 20줄, `STOCK_READ` 필요)가 있으나 화면 전용이며 HTTP API가 아니다. | LLM-03에서 API로 여는 조회 범위를 새로 정한다(Q11-2). |
| 인증 | `Wms::Authenticator`는 Bearer 토큰을 `verifier`로 검증하지만, 설정의 `verifier`는 `nil`이고 구현은 시험용 `TestVerifier`뿐이다. 실제 인증기관은 AUTH-05 미결이다. | **MCP 서버가 쓸 개인 토큰을 발급·검증할 방법이 아직 없다**(가장 큰 선행 과제, Q11-1). |
| 감사 열 | `auth_audit.channel`에 `'AI'`가 이미 허용되고 `agent_id` 열과 `ExecutionPolicy(channel:, agent_id:)` 인자가 있다. | 제안자·AI 구분을 **스키마 변경 없이** 기록할 가능성이 크다. 확정 필요(Q11-3). |
| 화면 | MVP S1 `/ui/inbound`와 개발 로그인(`WMS_DEV_LOGIN`)이 있다. 화면은 서비스 객체를 직접 호출한다(M2). | 확정 화면은 이 로그인과 `ExecutionPolicy`를 재사용한다. |

### 1.2 사용자 PC 준비

- [ ] Claude Desktop 설치와 로그인(MCP 서버 설정 파일 위치와 형식은 설치한 버전의 문서로 확인한다. 이 문서는 확인하지 않았다).
- [ ] WMS 로컬 실행 환경(Ruby, 시연 시드, `WMS_DEV_LOGIN=1`, `WMS_BUSINESS_DAY`). [시연 안내](PRJ-001-MVP-Demo-Guide.md)대로 `/ui/inbound`가 열리는지 확인한다.
- [ ] MCP 서버 구현 언어와 SDK. 추천은 Ruby와 공식 MCP SDK(저장소와 같은 언어)이며, 사용 가능한 gem 이름과 버전, stdio 지원은 착수 때 확인한다(미확인).
- [ ] 개인 토큰을 넣을 위치(MCP 설정의 환경변수). 저장소에 올리지 않는다.
- [ ] 업체 메일 예시는 고객 원문을 올리지 않고 가짜 데이터로 시험한다.

### 1.3 착수 전 결정 (추천안 승인, 2026-12-22)

| 번호 | 결정 | 결정 내용 |
|---|---|---|
| Q11-1 | 개인 토큰 발급·검증 방식: ① 시연 모드 전용 로컬 verifier(환경변수로 사용자별 토큰 매핑, production 거부) ② AUTH-05(외부 인증기관) 선행 | ①. 개인 PC 단일 사용자 시연 한정이며 운영은 AUTH-05 이후. ADR 필요. |
| Q11-2 | LLM-03 조회 도구 범위: 반입 예정 상세(미완료 줄), 상품·LOT·도크 위치 목록(화주 범위), 재고 구획. 필요한 동작 코드(`STOCK_READ` 재사용 또는 신규) | `STOCK_READ` 재사용, 열 허용 목록과 건수 한도 적용. 신규 역할은 만들지 않는다. |
| Q11-3 | 제안·AI 구분 기록: `channel='AI'`, `agent_id`=제안자 id를 감사에 쓰는 것(DDL 변경 없음) | 승인. 열 추가가 필요해지면 별도 ADR. |
| Q10 | "WMS에서 보기" 링크·"메뉴 찾기" 도구 | 채택. LLM-03에 포함하며 화면 경로 규칙은 그 단계 설계에서 정한다. |
| Q12 | 개발 보류 해제 범위 | MVP S2 적치 이후 재개. 그 전에는 착수하지 않는다. |

## 2. 목표

MCP 서버가 조회와 제안만 하고, 로그인한 사용자가 화면에서 확정할 때만 엔진이 실행되는 경로를 반입 Action(도착 등록 우선)으로 만든다. 엔진·권한·스키마는 바꾸지 않는다. 계획 [3.3절](../20-spec/PRJ-001-LLM-Input-Plan.md)의 메일 예시를 시연한다.

## 3. 단계

| ID | 내용 | 산출물 | 승인 지점 |
|---|---|---|---|
| LLM-01 | 제안·확정 서버 API. 서명 토큰(요청키·Action·입력·제안자·환경·만료를 HMAC으로 묶음), 제안 생성·조회·취소·확정, 대기 상한 20, 끄기 스위치 | `Wms::Proposal`(서명·검증), 컨트롤러, ErrorMapper 항목, 시험 | Q11-1·3 승인, ADR(제안 API와 토큰 형식) |
| LLM-02 | 확정 화면. "AI 제안" 목록·미리보기·확정·취소, "AI가 제안함" 표시, 확정 시 `ExecutionPolicy(channel:'UI', agent_id: 제안자)`로 엔진 호출 | `ui/proposals` 화면(ViewComponent), 시험 | LLM-01 병합 |
| LLM-03 | MCP 서버 조회 도구와 이를 위한 읽기 API. 허용 목록 열, 건수 한도, 권한 범위 | 조회 API, MCP 어댑터(조회), 시험 | Q11-2·Q10, SQL-01~12 점검 |
| LLM-04 | 제안 도구(반입 Action 4종 중 도착 등록부터), 거절 사유 응답 | MCP 제안 도구, 시험 | LLM-02·03 병합 |
| LLM-05 | 메일 예시 시연과 결과서. 가짜 메일 → 제안 → 확정 → 재고 화면 확인 | 결과서, 시연 안내 | 독립 검토 1회 |

단계마다 `ruby bin/check.rb` 통과가 완료 기준이며 새 시험 묶음은 `harness.yml`에 등록한다. MCP 서버를 별도 디렉터리로 두면 그 시험도 같은 방식으로 등록한다. 독립 검토는 ADR-DEV-024 M4의 "MVP 끝에 한 번"을 따른다.

## 4. 시험 계획 (ID LLM-Txx, 모두 미작성·미실행)

| ID | 확인 | 단계 |
|---|---|---|
| LLM-T01 | 제안만으로 재고·원장·엔진 테이블이 변하지 않는다 | 01 |
| LLM-T02 | MCP 자격(채널 AI·제안 토큰)으로 확정 호출하면 거절 | 01 |
| LLM-T03 | 만료 후 확정 거절, 제안 내용 변조(서명 불일치) 거절 | 01 |
| LLM-T04 | 다른 사용자·다른 환경 토큰으로 확정 거절 | 01 |
| LLM-T05 | 같은 요청키 재확정은 저장 결과, 내용이 다르면 `REQUEST_CONFLICT` | 01 |
| LLM-T06 | 확정 감사에 확정자와 제안자(agent_id)가 남고 요청키 원문은 남지 않는다(해시) | 01 |
| LLM-T07 | 권한 밖 창고·화주 제안 거절, 대기 20건 초과 거절, 끄기 스위치 off면 제안 도구 없음 | 01 |
| LLM-T08 | 확정 화면의 미리보기가 서버 계산 값이며 LLM 텍스트를 쓰지 않는다 | 02 |
| LLM-T09 | 조회 응답은 허용 목록 열만 포함, 건수 한도 준수, 권한 밖 창고는 보이지 않음 | 03 |
| LLM-T10 | 도착 등록 제안의 거절 사유(문서번호 중복, 누적 초과, 상품·LOT 불일치)가 사유 코드로 응답 | 04 |
| LLM-T11 | 확정 시 BUSY 재시도는 정책 객체를 새로 만들고 `OUTER_TRANSACTION`을 지킨다(E2·E6) | 01 |

재고 변경은 기존 엔진 Action만 쓰므로 중복 요청·실패 롤백·경합은 기존 엔진 시험에 의존하고 새 시험은 제안·확정 경계에 한정한다. PostgreSQL 동시성 시험은 이번 범위에 넣지 않으며 미검증으로 남긴다(E5).

## 5. 범위 밖

- 확정·승인·취소 MCP 도구, 범용 문서 생성, 재고 직접 조정.
- 영구 테이블·컬럼·인덱스 추가(필요해지면 별도 ADR). 트리거 추가 금지.
- 반출·실사·보류 제안 도구, 브라우저 대화창(후속안), 운영 인증(AUTH-05), 대량 부하 시험(P08).

## 6. 근거와 한계

- 근거: 위 1.1의 코드 확인 파일은 `app/wms/config/initializers/wms.rb`, `lib/wms/authenticator.rb`, `lib/wms/master_hints.rb`, `lib/wms/inbound_status_query.rb`, `lib/wms/execution_policy.rb`, `app/prj001/db/16_auth.sql`(auth_audit)다.
- Claude Desktop 설정 형식과 MCP SDK의 gem 이름·버전은 확인하지 않았다. 착수 때 해당 버전의 문서로 확인한다.
- 이 작업서는 결정까지만 담으며 구현·스키마 변경·배포 권한을 주지 않는다.
