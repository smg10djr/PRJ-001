status: DRAFT
id: LITE-00
base: 0000000000000000000000000000000000000000
target: app/prj001/lib/example.rb
test: app/prj001/test/example_test.rb
retries: 2

# 작업 제목

## 요구사항
입력, 기대 결과, 유지할 규칙을 수치 예로 쓴다. (예: 예정 100, 실제 90이면 미입고 10)

## 시험 항목
- [ ] T1 정상: 
- [ ] T2 경계: 
- [ ] T3 거절: 
- [ ] T4 회귀: 기존 `ruby bin/check.rb`가 통과한다

## 확인 필요
(없으면 "없음")

## 결과
(orchestrator가 기록한다: 시험 출력, 재시도 횟수, Codex 검토 요약, PR)
