---
id: SV-07-RESULT
status: review
date: 2026-12-19
---
# SV-07 · 분리형 마감 물리 설계 검증

[재현용 V1.0 DDL](https://github.com/smg10djr/PRJ-001/blob/8b195c61fd0c1812fbe777185bc980dc339fe027/docs/25-model/PRJ-001-SV-07.md) · [당시 작업서](https://github.com/smg10djr/PRJ-001/blob/8b195c61fd0c1812fbe777185bc980dc339fe027/docs/40-tasks/PRJ-001-SV-07.md)

시험 이후 [PR #51](https://github.com/smg10djr/PRJ-001/pull/51)이 병합되어 문서 반영 시 병합본을 보존했다. 시험 기준 main `40f3c7b3c276fdd6dc42f0c73eca1d175ec5fdd9`. PostgreSQL 16.2 별도 시험 DB에서 기존 스키마 파일 8개와 제안 DDL을 한 트랜잭션에 적재했다. 최초 입력의 party_id 2가 기존 시드와 중복되어 시험 자료에서 기존 키를 재사용한 뒤 재실행했다. 원본은 수정하지 않았다.

|시험|기대와 관측|
|---|---|
|T01 스키마|신규 3표, 기존 2표 확장, PK·FK·CHECK·부분 유일 인덱스 생성 성공|
|T02 잘못된 입력|17회 예상 SQLSTATE 일치. 표식 불완전·OPEN 중 확정, 중복 키, 미등록 구획, 수량 불일치·음수·NaN·초과, 월 키·말일, 통제키·승인·빈 근거·버전 등|
|T03 월 실패와 재시도|2028년 2월 말일 29일. 월 상세와 표식 작성 후 예외를 주입해 둘 다 롤백, 기존 일 표식 29개 유지. 재작성 기말 12|
|T04 불일치|화주 2개 각각 실제 2, 기대 3, 차이 합계 −2. 동일 OPEN 충돌 거절. 해소 후 새 버전 등록 성공|
|T05 무효화|월 버전 증가와 표식 초기화 뒤 이전 상세 공개 쿼리 0행|
|T06 지문|구획 1의 한 행을 정규화해 PostgreSQL과 sha256sum이 같은 값 `40c904925aac7abfd307ca07fb855a5e0ba540de9494762b67a7546127b3d1bd` 산출|

표식 제약에는 고정 시험 지문을 사용했다. T06은 별도 계산이다. 대량 순차 계산, 월 전체 원장 재검산, 실제 Rails 호출, 네트워크 장애, 데이터가 있는 DB 이관, SQLite 동등성과 운영 성능은 이번 DDL 시험에 포함되지 않았다. [이전 잠금·성능 실험](PRJ-001-SV-06-DM-R1.md)은 별도 근거다. 독립 검토와 구현 승인은 대기 중이다.

## 재현

저장소 루트에서 비어 있는 전용 DB를 지정하고 아래 순서로 하나의 SQL 파일을 구성해 `psql -X -v ON_ERROR_STOP=1 -f sv07.sql`로 실행한다. 실제 시험은 같은 순서를 표준입력으로 전달했다.

1. `BEGIN; SET LOCAL plpgsql.check_asserts=on; CREATE SCHEMA sv7; SET LOCAL search_path=sv7;`
2. app/prj001/db_pg 아래 `00_sequences.sql`, `01_schema.sql`, `02_lab.sql`, `07_documents.sql`, `10_shipping.sql`, `12_ex007.sql`, `15_count_evidence.sql`, `16_auth.sql` 순서로 연결
3. 설계서 4절 DDL, 아래 시험 SQL, 마지막에 `ROLLBACK;` 추가

[위키 운영지침](../wiki/운영지침.md)·[지도](../wiki/index.md)·PM-03에 따라 설계·작업서·결과서 신설, 기존 분리 설계·SQL 검증 계획·작업 일지·위키 지도·개발현황·미결사항·재고관리·로드맵·변경 기록 갱신. P단계와 업무 승인 변경 없음.

<details>
<summary>제약 및 복구 시험 SQL</summary>

```sql
INSERT INTO warehouse VALUES(1);
INSERT INTO party VALUES(1),(2) ON CONFLICT DO NOTHING;
INSERT INTO product VALUES(1);
INSERT INTO location VALUES(1,1,'STORAGE');
INSERT INTO stock_avail_ctrl VALUES(1,1,1,0),(1,2,1,0);
INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,stock_status,on_hand_qty,first_business_day)
 VALUES(1,1,1,1,1,'AVAILABLE',12,'2028-02-01');
INSERT INTO be_period(business_day,status) SELECT date '2028-02-01'+i,'OPEN' FROM generate_series(0,28)i;
CREATE FUNCTION reject_sql(q text,code text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 BEGIN EXECUTE q;
 EXCEPTION WHEN OTHERS THEN IF SQLSTATE=code THEN RETURN; END IF; RAISE; END;
 RAISE EXCEPTION 'accepted invalid statement %',q;
END $$;
DO $$
DECLARE d date:='2028-02-29'; h bytea:=sha256('test'::bytea);
BEGIN
 PERFORM reject_sql('update be_period set day_rows=1','23514');
 PERFORM reject_sql('update be_period set day_rows=0,day_verified_at=now(),day_digest=sha256(''x'')','23514');
 INSERT INTO stock_daily VALUES(d,1,10,5,3,0,0,0,0,12,2,1,1,now());
 PERFORM reject_sql('insert into stock_daily select * from stock_daily','23505');
 PERFORM reject_sql('update stock_daily set slice_id=999','23503');
 PERFORM reject_sql('update stock_daily set closing_qty=13','23514');
 PERFORM reject_sql('update stock_daily set allocated_qty=13','23514');
 PERFORM reject_sql('update stock_daily set hold_qty=''NaN''','23514');
 UPDATE be_period SET status='CLOSED',day_verified_at=now(),day_digest=h,
 day_rows=case when business_day=d then 1 else 0 end;
 PERFORM reject_sql('update be_period set month_verified_at=now(),month_rows=1,month_digest=sha256(''x'')','23514');
 BEGIN
  INSERT INTO stock_monthly(business_ym,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision)
   SELECT date '2028-02-01',slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision FROM stock_daily;
  UPDATE be_period SET month_verified_at=now(),month_rows=1,month_digest=h WHERE business_day=d;
  RAISE EXCEPTION SQLSTATE 'P7777';
 EXCEPTION WHEN SQLSTATE 'P7777' THEN NULL; END;
 ASSERT NOT EXISTS(SELECT FROM stock_monthly);
 ASSERT NOT EXISTS(SELECT FROM be_period WHERE month_verified_at IS NOT NULL);
 ASSERT (SELECT count(*)=29 FROM be_period WHERE day_verified_at IS NOT NULL);
 INSERT INTO stock_monthly VALUES(DEFAULT,'2028-02-01',1,10,5,3,0,0,0,0,12,2,1,1,now());
 UPDATE be_period SET month_verified_at=now(),month_rows=1,month_digest=h WHERE business_day=d;
 ASSERT (SELECT month_end=d AND closing_qty=12 FROM stock_monthly);
 PERFORM reject_sql('update stock_monthly set business_ym=''2028-02-02''','23514');
 PERFORM reject_sql('update stock_monthly set business_ym=''2028-03-01''','23503');
 INSERT INTO stock_discrepancy(scope,period_end,revision,rule_code,target,warehouse_id,owner_id,product_id,expected_qty,actual_qty,evidence)
 SELECT 'DAY',d,1,'CTRL_DIFF','CTRL',1,i,1,3,2,'{"source":"test"}'::jsonb FROM generate_series(1,2)i;
 ASSERT (SELECT count(*)=2 AND sum(diff_qty)=-2 FROM stock_discrepancy);
 PERFORM reject_sql('update stock_discrepancy set owner_id=1','23505');
 PERFORM reject_sql('update stock_discrepancy set product_id=null','23503');
 PERFORM reject_sql('update stock_discrepancy set status=''RESOLVED''','23514');
 UPDATE stock_discrepancy SET status='RESOLVED',approval_ref='review-1',resolved_at=clock_timestamp() WHERE owner_id=1;
 INSERT INTO stock_discrepancy(scope,period_end,revision,rule_code,target,warehouse_id,owner_id,product_id,expected_qty,actual_qty,evidence)
 VALUES('DAY',d,2,'CTRL_DIFF','CTRL',1,1,1,4,2,'{"source":"repeat"}');
 ASSERT (SELECT count(*)=2 FROM stock_discrepancy WHERE owner_id=1);
 PERFORM reject_sql('update stock_daily set receipt_qty=-1','23514');
 PERFORM reject_sql('update stock_monthly set closing_qty=1000000000000000','22003');
 PERFORM reject_sql('update stock_daily set revision=0','23514');
 PERFORM reject_sql('update stock_discrepancy set evidence=''{}''','23514');
 UPDATE be_period SET month_rev=month_rev+1,month_verified_at=null,month_rows=null,month_digest=null WHERE business_day=d;
 ASSERT NOT EXISTS(SELECT FROM stock_monthly m JOIN be_period p ON p.business_day=m.month_end
 WHERE p.month_verified_at IS NOT NULL AND p.month_rev=m.revision);
END $$;
SELECT 'SV07 constraints and recovery PASS';
WITH data AS (
 SELECT string_agg(concat_ws('|',slice_id,(opening_qty*1000)::bigint,(receipt_qty*1000)::bigint,
 (shipment_qty*1000)::bigint,(move_in_qty*1000)::bigint,(move_out_qty*1000)::bigint,
 (adjust_in_qty*1000)::bigint,(adjust_out_qty*1000)::bigint,(closing_qty*1000)::bigint,
 (allocated_qty*1000)::bigint,(hold_qty*1000)::bigint),E'\n' ORDER BY slice_id) payload
 FROM stock_daily WHERE business_day='2028-02-29')
SELECT encode(sha256(convert_to(E'v1|DAY|2028-02-29|1|1\n'||payload||E'\n','UTF8')),'hex') FROM data;
```

</details>
