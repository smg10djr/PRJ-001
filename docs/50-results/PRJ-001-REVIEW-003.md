---
id: REVIEW-003
status: verified-local
---
# REVIEW-003 · A7 V2.6 통합 실행본 동기화

[실행 안내](../../app/prj001/README.md) · [재검토 24건](../70-review/chatgpt/PRJ-001-A7-v2.6-ChatGPT-Review-001.md) · [BE-007 검증 계획](../40-tasks/PRJ-001-BE-007.md)

Claude의 C-1 지적에 따라 [소스 커밋 860f7c7](https://github.com/smg10djr/PRJ-001/commit/860f7c7f2802c54e687e7d0c533c6122800be584)에 PRJ-001-A7-v2.6-Integrated.zip의 파일 97개를 app/prj001 아래에 그대로 추가했다. 원본 ZIP SHA-256은 `d014dc4116b19dd6272540f57f602e404fe034617ab5be01d09143001e764efa`이다.

루트 README와 BusinessEngine/be/README에서 실행 위치를 안내한다. 추가 문서는 위 재검토서와 BE-007 작업안, 이 결과서다. 기존 BusinessEngine/be는 A8 BE-001 재현용이다. 설계 문서와 검증 도구가 포함된 app/prj001/docs는 배포 시점 사본이다. 프로젝트 의사결정 기록은 루트 docs에서 확인한다.

## 검증 결과

통합본을 별도 디렉터리에 복사하고 Ruby 3.3, Active Record 8.0.2, SQLite 환경에서 실행했다. app/prj001에서 의존성을 설치한 뒤 아래 Ruby 명령은 bundle exec ruby로도 실행할 수 있다. 실행기가 results를 다시 쓰므로 원본 비교는 실행 전에 한다.

|검사|실행 방법|기대값|실제값|
|---|---|---|---|
|R003-01|ZIP 항목별 바이트 비교 및 GitHub 커밋의 파일별 내용 조회|97개 일치|97개 일치|
|R003-02|ruby3.3 bin/a7.rb|EX-007 20단계, 21시점 × 19수량, 28개 표 78행|일치|
|R003-03|ruby3.3 test/a7_test.rb --seed 1234|74건·514개 검증|실패·오류·건너뜀 모두 0|
|R003-04|ruby3.3 test/replay.rb|문서 재생 28개 표 78행|일치|
|R003-05|ruby3.3 bin/crosswalk.rb|수불 11행과 확보 9행을 통합 14행으로 대응|일치, 이전 식별자 9개 매핑|
|R003-06|python3 -I docs/50-results/verify_a7_v26.py 및 verify_candidates.py|문서와 예제 제약 확인|PASS. NULL 불일치 1건은 진단 검출|

기존 회귀 테스트에 중복 요청과 실패 롤백 사례가 포함된다. Oracle 19c 독립 테스트 계정과 Rails 연결 환경은 제공되지 않아 실제 동시성, DDL 컴파일, 운영 부하 및 이관은 검증하지 않았다. 잠금 구조, 독립 대사 주기, 지정 LOT 예약 정책은 미확정이다. 이번 변경은 실행본 동기화와 개선안 문서화에 한정한다.

P01 진행 현황, 시작 페이지, 개발 가이드와 CLAUDE.md의 기준선 안내도 갱신했다. 기존 개발 전략과 승인 범위는 유지한다. 다음 작업은 P03 / BE-007의 Oracle 경합 재현이다.
