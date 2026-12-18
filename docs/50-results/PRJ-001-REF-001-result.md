---
status: study
updated: 2026-12-18
---
# PRJ-001-REF-001 · ERPNext 1차 비교 기록

[비교표·EX-007 기대값·후속 과제](../wiki/아키텍처/ERPNext비교.md) · [지식 지도](../wiki/index.md)

2026-12-18 요청 범위는 비교 방법과 1차 소스 분석의 Git·Wiki 기록이다. 기준은 PRJ-001 main d7cda4c, A7 V2.6, EX-007 V2.3과 [ERPNext v15](https://github.com/frappe/erpnext/tree/cd8b39d3787f17594137fa5a09a24ccd09989d6a). Frappe 내부 구현과 설치 DB는 미검증이다.

## 확인 결과

| 검증 ID | 방법과 기대 | 결과 |
|---|---|---|
| REF-001-T01 | GitHub fetch_file로 Bin 정의와 Python 제약 비교 | item_code와 warehouse의 복합 유일성 선언 확인. 설치 DB 적용 여부는 미확인 |
| REF-001-T02 | StockController와 수불 처리 함수, 원장·예약 JSON의 문서 참조 대조 | make_sl_entries 호출과 전표 번호·상세 참조 확인 |
| REF-001-T03 | EX-007 STEP 00~20과 비교표 구간 대조 | 21시점 포함. 최종 보유 기대값 90 − 30 − 50 = 10 |
| REF-001-T04 | GitHub fetch_file로 비교 페이지의 내부 참조와 외부 고정 소스 확인 | 기존 원본·주제와 ERPNext 소스 6개 조회 성공 |

[운영지침](../wiki/운영지침.md)에 따라 지식 지도, 아키텍처/ERPNext비교, 재고구획, 시나리오엔진, Wiki 변경 기록, 프로젝트 작업 일지 및 이 결과서를 갱신했다. 문서 정적 검토만 수행했으며 코드·DDL·Action 변경이 없어 앱 회귀시험과 DB 실행은 생략했다.

다음 REF-002에서는 DocType의 Link·Dynamic Link·Table과 실제 DB 제약을 구분해 관계 목록을 만든다. 화주와 위치 매핑, 예약 수량 계산식, 동시성 및 성능은 미결이다. 설계 변경이나 구현 승인은 없다.
