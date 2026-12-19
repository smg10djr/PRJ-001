# SV-07 V1.1 PG19 재검증 재현 자료 (Review-002)

대상: SV-07 V1.1 (b334e20), origin/main 6f67395. DB: PostgreSQL 19 전용 클러스터(포트 55438)와 공유 PG19(5433)의 `prj001_sv07_r1`. 영구 DDL은 시험 DB에만 적용했고 저장소의 `app/prj001/db*`와 엔진은 바뀌지 않았다.

|파일|용도|
|---|---|
|ddl_v11.sql|V1.1 DDL 블록(설계서 발췌)|
|base_a7.sql|A7 PG 기초 스키마 8개 번들|
|check_sql.sql|V1.1 5절 검사 질의|
|ref_v11.sql|마감 SQL 참조 구현(schema sv07r)|
|r1_func.py (인자 PORT DB)|기능·동시성 시험 A~H. 결과 r1_func_out.txt, r1_func_shared19_out.txt|
|r1_engine_probe.rb|실제 Ruby 엔진 연계(app/prj001에서 실행)|
|p_build.sql, p_gen_ledger.sql|500만 구획·월 스냅샷·원장 120만 행 생성|
|p_closer.py|일·월 마감 단계별 시간·WAL|
|p_mixed.py|엔진 형태 SQL 모사 8작업자 + 마감 혼합 부하. 결과 p_mixed_*.json|
|p_day_wide_alone*.json|마감 단독 측정|

실행 환경 파일(pgdata, 로그)은 올리지 않았다. 혼합 부하의 작업자는 실제 Ruby 엔진이 아니라 엔진의 잠금·쓰기 순서를 모사한 SQL이다.
