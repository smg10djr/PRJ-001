---
project: PRJ-001
id: MVP-M4-REVIEW-001
date: 2026-12-23
target: 867fe7a3ae5e4e6ae6b13e343399e4f1aa0793d4
reviewer: Codex (gpt-6.2-astra)
---
# MVP S2~S5 · FIX-01 독립 검토 001 (M4)

대상: `801bc42..162b0eb` 의 `app/wms`·`harness.yml`(S2~S5)과 `5b29d7a..867fe7a`(FIX-01). 구현과 1차 검증은 Claude, 검토는 Codex가 했다. 아래는 Codex 보고를 주 세션이 옮겨 적은 것이다.

**검토 판정: 수정 필요.**

## 지적

| 번호 | 심각도 | 위치 | 내용 | 처리(사용자 승인 2026-12-23) |
|---|---|---|---|---|
| R1 | High | `inbound_controller.rb` 반입확정 | 구 화면·API의 `lines` 형식으로 성공한 확정을 같은 요청키로 새 화면(한 줄 형식)에서 재전송하면 `REQUEST_CONFLICT`. 이중 반영은 없음. 결과 JSON 모양도 다름 | 코드 유지, 알려진 제한으로 기록. S2~S5 적용에는 시연 DB 재생성이 필요해 이전 화면의 요청키가 남지 않음 |
| R2 | Medium | `error_mapper.rb` `DESTINATION` | 저장된 도착 위치를 읽는 경로(반입확정, 적치·피킹 실행)의 데이터 이상까지 422 업무 거절로 분류 | FIX-02에서 수정 |
| R3 | Medium | `test/pg/pg_rails_run.rb` | PostgreSQL 출고 지시번호 중복을 실제 등록 경로로 시험하지 않음 | FIX-02에서 수정 |
| R4 | Medium | `holds_screen_test.rb`, `outbound_screen_test.rb` 보조 시험 | `status < 500` 만 확인. `COUNT_REQUIRED`·`HOLD_LOCATION`·`RELEASE_DATE` 는 화면 시험 없음 | FIX-02에서 정확한 상태 코드 확인. 화면 시험 3종은 남김 |
| R5 | Low | 세 화면 시험의 E1 항목 | 업무일을 처리 결과가 아닌 기준표에서 읽음 | FIX-02에서 수정 |
| R6 | Low | S2·S3 기록 | "DDL 승인이 필요하다"는 설명이 남음 | FIX-02에서 정정 |

## 검토가 확인한 것

- 직접 실행(SQLite 메모리 DB): 엔진 재전송·거절, EX-007 STEP 00~20·28표 78행·사건 11·원장 14 일치, 현황 조회 실행계획.
- 코드 판독: 폼 값으로 명령·행위자·권한을 바꾸는 경로는 찾지 못함. 현황 조회는 범위 조건·정렬·20건 한도가 있음(한도는 반환 행 수이며 읽는 행 수를 보장하지 않음). S5 시험은 비교기를 바꾸지 않음. Capybara 보정은 한 호출의 `InvalidArgumentError` 에만 적용되며 브라우저 저장소 격리까지 보증하지 않음.
- 확인하지 않은 것: 화면 통합시험, 실제 Chrome, PostgreSQL 16, CI, 동시성, 부하.
