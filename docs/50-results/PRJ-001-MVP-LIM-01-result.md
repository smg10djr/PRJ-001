# MVP-LIM-01 결과: 알려진 제한 시험 보강

[작업서](../40-tasks/PRJ-001-MVP-LIM-01.md) · [독립 검토](../70-review/chatgpt/PRJ-001-MVP-LIM-01-Review-001.md) · 2026-12-23

## 한 일

- 화면 시험이 없던 보류 거절 `HOLD_LOCATION`, `COUNT_REQUIRED`, `RELEASE_DATE` 를 `/ui/holds` 요청으로 재현하는 시험을 더했다(L-01~L-03).
- 반입확정 재전송의 현재 동작을 고정했다. 같은 내용 재전송은 `REPLAY_ALLOWED`(L-04), API `lines` 형식으로 저장한 요청키를 화면에서 다시 보내면 409 `REQUEST_CONFLICT` 이고 이중 반영은 없다(L-05).
- M4 수정분의 다른 모델 재검토를 마쳤고, 지적된 시험 빈틈을 보강했다(PostgreSQL F2-03, 출고 S3-10).
- 제품 코드, `app/prj001`, DDL은 바꾸지 않았다.

## 검사

`dc7656a` 에서 `check.rb` SQLite 23단계 PASS(`rails` 562 runs, `mvp_system` 1 run), PostgreSQL 5단계 PASS(로컬 18.1 임시 클러스터). SKIP 없음.

## 남은 것

- M4 R1(재전송 `REQUEST_CONFLICT`)은 알려진 제한으로 유지한다. 화면과 API의 결과 JSON 모양 통일 여부는 미결이다.
- 부족 보류를 화면에서 만들거나 해제하는 경로는 없다(실사 필요).
- 사람의 실제 브라우저 확인, PostgreSQL 16에서의 CI 실행은 하지 않았다(푸시하지 않음).
