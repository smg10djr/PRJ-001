---
id: SV-04-DM-PG-001
status: review
date: 2026-12-19
baseline: 07de5cfa08df360416284e312937ea33f671cbf1
---
# 일·월 분리 마감 PostgreSQL 16 검증

[설계 V1.1](../25-model/PRJ-001-SV-04-Daily-Monthly.md) · [인수 기준](../40-tasks/PRJ-001-SV-04-DM-Acceptance.md) · [선행 SQLite 시험](PRJ-001-SV-04-Daily-Monthly-result.md)

**판정** 분리한 두 표의 집계 산식과 예외 처리 모형을 단일 세션에서 확인했다. 기존 [PR 51의 SV-06 결과](https://github.com/smg10djr/PRJ-001/blob/dc88cb77b8336e633bbbebea5ac989e85f1ecd65/docs/50-results/PRJ-001-SV-06-result.md)는 공통 마감 실험이다. 그 결과의 두 세션 시험을 이 분리안의 통과로 옮기지 않는다.

## 기능 시험

환경은 PostgreSQL 16.2, pgserver 0.1.4의 독립 임시 클러스터, postgres --single -j, plpgsql.check_asserts=on이다. 서버 소켓 생성 제한으로 동시 세션을 열지 못했다. 아래 스크립트는 깨끗한 전용 시험 DB에서 블록별로 별도 실행한다. psql에서는 ON_ERROR_STOP을 켠다. 임시 객체와 ROLLBACK만 사용한다. 스크립트의 날짜는 시험용이다.

[EX-007](PRJ-001-EX-007-Row-Trace.md)의 12월 15일 11개 사건과 원장 14행에서 필요한 열을 옮겼다. 16일 이후는 가상 거래다. 전월 구획 4의 7개와 월중 신설 구획 5를 포함해 앞서 사용한 3구획 실험과 합계가 다르다.

|시험|기대와 관측|
|---|---|
|PG-DM-01 일 집계|12월 변동 9행. 15일 구획 1의 반입 90·이동출 90·기말 0 보존|
|PG-DM-02 예약과 보류|17일 구획 2 할당 2·보류 1, 미할당 순잔량 2. 18일 보류만 해제. 월말 할당 2·보류 0|
|PG-DM-03 확정 전제|31일 미검증과 기존 구획 전월 자료 누락을 각각 거절|
|PG-DM-04 원자성|월 INSERT 뒤 강제 예외 시 0행, 재실행 5행, 추가 실행 PK 중복 거절|
|PG-DM-05 대상 범위|무거래 구획 4의 7개 이월. 신설 구획 5는 0 + 1.125 − 0.125 = 1.000. 다음 해 생성 구획 6 제외|
|PG-DM-06 소급|16일 +0.500 정정 후 재생. 15일 보관장 10 유지, 월말 12→12.500, 전체 23→23.500|
|PG-DM-07 미분류|미등록 유형의 물리 증감이 있으면 일마감 거절|
|PG-DM-08 단건 조회|정정 후 15일 구획 2는 10, 월말 구획 2는 12.500, 월말 구획 4는 7. 실행 결과 DM-PG PASS|

|구획|월초|최초 월말|정정 월말|
|---|---:|---:|---:|
|1|0|0|0|
|2|0|12|12.500|
|3|0|3|3|
|4|7|7|7|
|5|0|1|1|
|합계|7|23|23.500|

**한계** 입력 자료와 검증 표식을 모사했다. 일마감은 이미 일자 경계가 확보된 상태의 집계 코드다. 기간 잠금, 승인·증거 저장, 운영 오류 등록, 통제키 원본 대조, 마감 지문 및 복수 월 연쇄 재생은 별도 시험이다. 이 모형에서 ADJUST_IN은 소급 증감 시험용이다. CHECK_DISPOSE·SHORTAGE_COUNT·REVERSE 등 미포함 유형은 운영 매핑이 확정되어야 한다. 운영 배치에서 시험용 삭제·재삽입을 그대로 사용하지 않는다.

## 대량 조회 한정 실험

전월 500만 구획에 각각 10개를 두고 20만 구획이 5일간 매일 1개씩 증가하는 일마감 100만 행을 생성했다. DISTINCT ON으로 마지막 값을 골라 전월 전체와 조인하고 건수·합계를 DB 안에서 계산했다. 매회 500만 구획, 5,100만 개를 확인했다.

|1회|2회|3회|중앙값|
|---:|---:|---:|---:|
|2541.933 ms|2359.372 ms|2387.896 ms|2387.896 ms|

임시 테이블·메모리 파일시스템, work_mem 64MB, 사전 ANALYZE, 단일 세션 연속 3회다. 초기 적재, 클라이언트 전송, 상세 전체 출력과 월마감 쓰기는 제외했다. 일마감 100만 행은 5일치 요약 데이터다. 일 신규 통합원장 100만 행 처리나 G3 통과로 해석할 수 없다.

<details>
<summary>기능 시험 SQL · 축소 DDL, 일·월 집계, 정정 및 검증</summary>

```sql
BEGIN;
SET LOCAL plpgsql.check_asserts=on;
SET LOCAL search_path=pg_temp,pg_catalog;
CREATE TEMP TABLE be_period(business_day date PRIMARY KEY,verified boolean);
CREATE TEMP TABLE stock_slice(slice_id bigint PRIMARY KEY,first_day date NOT NULL);
CREATE TEMP TABLE work_event(event_id bigint PRIMARY KEY,effective_date date,event_type text,hold_id bigint,hold_qty_delta numeric);
CREATE TEMP TABLE stock_hold(hold_id bigint PRIMARY KEY,slice_id bigint);
CREATE TEMP TABLE stock_ledger(event_id bigint,leg_no int,slice_id bigint,commitment_id bigint,on_hand_delta numeric,commitment_delta numeric,PRIMARY KEY(event_id,leg_no));
CREATE TEMP TABLE stock_daily(
 business_day date NOT NULL REFERENCES be_period(business_day),
 slice_id bigint NOT NULL REFERENCES stock_slice(slice_id),
 opening_qty numeric(18,3) NOT NULL CHECK(opening_qty>=0),
 receipt_qty numeric(18,3) NOT NULL CHECK(receipt_qty>=0),
 shipment_qty numeric(18,3) NOT NULL CHECK(shipment_qty>=0),
 move_in_qty numeric(18,3) NOT NULL CHECK(move_in_qty>=0),
 move_out_qty numeric(18,3) NOT NULL CHECK(move_out_qty>=0),
 adjust_in_qty numeric(18,3) NOT NULL CHECK(adjust_in_qty>=0),
 adjust_out_qty numeric(18,3) NOT NULL CHECK(adjust_out_qty>=0),
 closing_qty numeric(18,3) NOT NULL CHECK(closing_qty>=0),
 allocated_qty numeric(18,3) NOT NULL CHECK(allocated_qty>=0),
 hold_qty numeric(18,3) NOT NULL CHECK(hold_qty>=0),
 closed_at timestamptz NOT NULL DEFAULT current_timestamp,
 PRIMARY KEY(business_day,slice_id),
 CHECK(closing_qty=opening_qty+receipt_qty-shipment_qty+move_in_qty-move_out_qty+adjust_in_qty-adjust_out_qty),
 CHECK(allocated_qty<=closing_qty)
);
CREATE TEMP TABLE stock_monthly(
 business_ym date NOT NULL CHECK(extract(day from business_ym)=1),
 slice_id bigint NOT NULL REFERENCES stock_slice(slice_id),
 opening_qty numeric(18,3) NOT NULL CHECK(opening_qty>=0),
 receipt_qty numeric(18,3) NOT NULL CHECK(receipt_qty>=0),
 shipment_qty numeric(18,3) NOT NULL CHECK(shipment_qty>=0),
 move_in_qty numeric(18,3) NOT NULL CHECK(move_in_qty>=0),
 move_out_qty numeric(18,3) NOT NULL CHECK(move_out_qty>=0),
 adjust_in_qty numeric(18,3) NOT NULL CHECK(adjust_in_qty>=0),
 adjust_out_qty numeric(18,3) NOT NULL CHECK(adjust_out_qty>=0),
 closing_qty numeric(18,3) NOT NULL CHECK(closing_qty>=0),
 allocated_qty numeric(18,3) NOT NULL CHECK(allocated_qty>=0),
 hold_qty numeric(18,3) NOT NULL CHECK(hold_qty>=0),
 closed_at timestamptz NOT NULL DEFAULT current_timestamp,
 PRIMARY KEY(business_ym,slice_id),
 CHECK(closing_qty=opening_qty+receipt_qty-shipment_qty+move_in_qty-move_out_qty+adjust_in_qty-adjust_out_qty),
 CHECK(allocated_qty<=closing_qty)
);
CREATE INDEX ix_daily_history ON stock_daily(slice_id,business_day DESC);
INSERT INTO be_period SELECT date '2026-12-01'+i,i<30 FROM generate_series(0,30)i;
INSERT INTO stock_slice SELECT i,date '2026-11-01' FROM generate_series(1,4)i;
INSERT INTO stock_slice VALUES(5,'2026-12-19'),(6,'2027-01-01');
INSERT INTO stock_monthly SELECT '2026-11-01',i,n,0,0,0,0,0,0,n,0,0,now()
 FROM (VALUES(1,0),(2,0),(3,0),(4,7)) v(i,n);
INSERT INTO stock_hold VALUES(1044,2),(2010,2);
INSERT INTO work_event VALUES
 (1010,'2026-12-15','RECEIPT',NULL,NULL),
 (1020,'2026-12-15','PUTAWAY',NULL,NULL),
 (1022,'2026-12-15','PUTAWAY',NULL,NULL),
 (1027,'2026-12-15','RESERVE',NULL,NULL),
 (1030,'2026-12-15','ALLOCATE',NULL,NULL),
 (1036,'2026-12-15','PICK',NULL,NULL),
 (1041,'2026-12-15','SHIP',NULL,NULL),
 (1045,'2026-12-15','HOLD',1044,5),
 (1047,'2026-12-15','PICK',NULL,NULL),
 (1051,'2026-12-15','SHIP',NULL,NULL),
 (1054,'2026-12-15','RELEASE_HOLD',1044,-5),
 (2000,'2026-12-16','RECEIPT',NULL,NULL),(2001,'2026-12-16','PUTAWAY',NULL,NULL),
 (2002,'2026-12-17','RESERVE',NULL,NULL),(2003,'2026-12-17','ALLOCATE',NULL,NULL),
 (2004,'2026-12-17','HOLD',2010,1),(2005,'2026-12-18','RELEASE_HOLD',2010,-1),
 (2006,'2026-12-19','RECEIPT',NULL,NULL),(2007,'2026-12-20','ADJUST_OUT',NULL,NULL);
INSERT INTO stock_ledger VALUES
 (1010,1,1,NULL,90,0),
 (1020,1,1,NULL,-60,0),
 (1020,2,2,NULL,60,0),
 (1022,1,1,NULL,-30,0),
 (1022,2,2,NULL,30,0),
 (1027,1,NULL,1028,0,80),
 (1030,1,NULL,1028,0,-80),
 (1030,2,2,1031,0,80),
 (1036,1,2,1031,-50,-50),
 (1036,2,3,1037,50,50),
 (1041,1,3,1037,-30,-30),
 (1047,1,2,1031,-30,-30),
 (1047,2,3,1037,30,30),
 (1051,1,3,1037,-50,-50),
 (2000,1,2,NULL,5,0),(2001,1,2,NULL,-3,0),(2001,2,3,NULL,3,0),
 (2002,1,NULL,2011,0,4),(2003,1,NULL,2011,0,-2),(2003,2,2,2012,0,2),
 (2006,1,5,NULL,1.125,0),(2007,1,5,NULL,-0.125,0);
-- Only the event types used by this fixture are enabled.
CREATE TEMP VIEW daily_input AS
 SELECT e.effective_date d,l.slice_id k,e.event_type t,l.on_hand_delta h,l.commitment_delta a,0::numeric b
 FROM work_event e JOIN stock_ledger l USING(event_id) WHERE l.slice_id IS NOT NULL
 UNION ALL
 SELECT e.effective_date,h.slice_id,e.event_type,0,0,e.hold_qty_delta
 FROM work_event e JOIN stock_hold h USING(hold_id);
CREATE FUNCTION pg_temp.run_day(dt date) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 IF EXISTS(SELECT 1 FROM daily_input WHERE d=dt AND h<>0 AND NOT
   ((t='RECEIPT' AND h>0) OR (t IN ('PUTAWAY','PICK','PICK_RETURN')) OR
    (t IN ('SHIP','ADJUST_OUT') AND h<0) OR (t='ADJUST_IN' AND h>0)))
 THEN RAISE EXCEPTION 'unknown flow'; END IF;
 INSERT INTO stock_daily
 WITH f AS (
  SELECT k,
   sum(CASE WHEN t='RECEIPT' THEN h ELSE 0 END) rc,
   sum(CASE WHEN t='SHIP' THEN -h ELSE 0 END) sh,
   sum(CASE WHEN t IN ('PUTAWAY','PICK','PICK_RETURN') AND h>0 THEN h ELSE 0 END) mi,
   sum(CASE WHEN t IN ('PUTAWAY','PICK','PICK_RETURN') AND h<0 THEN -h ELSE 0 END) mo,
   sum(CASE WHEN t='ADJUST_IN' THEN h ELSE 0 END) ai,
   sum(CASE WHEN t='ADJUST_OUT' THEN -h ELSE 0 END) ao,
   sum(h) net,sum(a) alloc,sum(b) held
  FROM daily_input WHERE d=dt GROUP BY k
 ), b AS (
  SELECT f.*,
   coalesce(y.closing_qty,p.closing_qty,CASE WHEN s.first_day=dt THEN 0 END) op,
   coalesce(y.allocated_qty,p.allocated_qty,CASE WHEN s.first_day=dt THEN 0 END) al,
   coalesce(y.hold_qty,p.hold_qty,CASE WHEN s.first_day=dt THEN 0 END) ho
  FROM f JOIN stock_slice s ON s.slice_id=f.k
  LEFT JOIN LATERAL (SELECT * FROM stock_daily x WHERE x.slice_id=f.k
   AND x.business_day>=date_trunc('month',dt)::date AND x.business_day<dt
   ORDER BY business_day DESC LIMIT 1)y ON true
  LEFT JOIN stock_monthly p ON p.slice_id=f.k AND p.business_ym=(date_trunc('month',dt)-interval '1 month')::date
 )
 SELECT dt,k,op,rc,sh,mi,mo,ai,ao,op+net,al+alloc,ho+held,now() FROM b;
END $$;
CREATE FUNCTION pg_temp.run_month(m date) RETURNS void LANGUAGE plpgsql AS $$
DECLARE nxt date:=(m+interval '1 month')::date;
BEGIN
 IF (SELECT count(*) FROM be_period WHERE business_day>=m AND business_day<nxt AND verified)<>nxt-m
 THEN RAISE EXCEPTION 'incomplete'; END IF;
 INSERT INTO stock_monthly
 WITH f AS (
  SELECT slice_id,sum(receipt_qty) rc,sum(shipment_qty) sh,sum(move_in_qty) mi,
   sum(move_out_qty) mo,sum(adjust_in_qty) ai,sum(adjust_out_qty) ao
  FROM stock_daily WHERE business_day>=m AND business_day<nxt GROUP BY slice_id
 ), last_d AS (
  SELECT DISTINCT ON (slice_id) * FROM stock_daily
  WHERE business_day>=m AND business_day<nxt ORDER BY slice_id,business_day DESC
 )
 SELECT m,s.slice_id,coalesce(p.closing_qty,CASE WHEN s.first_day>=m THEN 0 END),
  coalesce(rc,0),coalesce(sh,0),coalesce(mi,0),coalesce(mo,0),coalesce(ai,0),coalesce(ao,0),
  coalesce(d.closing_qty,p.closing_qty,0),coalesce(d.allocated_qty,p.allocated_qty,0),
  coalesce(d.hold_qty,p.hold_qty,0),now()
 FROM stock_slice s LEFT JOIN stock_monthly p ON s.slice_id=p.slice_id AND p.business_ym=(m-interval '1 month')::date
 LEFT JOIN f ON f.slice_id=s.slice_id LEFT JOIN last_d d ON d.slice_id=s.slice_id
 WHERE s.first_day<nxt;
END $$;
DO $$
DECLARE m date:='2026-12-01'; i int;
BEGIN
 FOR i IN 0..30 LOOP PERFORM pg_temp.run_day(m+i); END LOOP;
 ASSERT (SELECT count(*)=9 FROM stock_daily);
 ASSERT (SELECT receipt_qty=90 AND move_out_qty=90 AND closing_qty=0 FROM stock_daily WHERE business_day=m+14 AND slice_id=1);
 ASSERT (SELECT hold_qty=1 AND allocated_qty=2 FROM stock_daily WHERE business_day=m+16 AND slice_id=2);
 ASSERT (SELECT sum(commitment_delta)=2 FROM stock_ledger WHERE slice_id IS NULL);
 BEGIN
  PERFORM pg_temp.run_month(m); RAISE EXCEPTION 'missed incomplete';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'incomplete' THEN RAISE; END IF; END;
 UPDATE be_period SET verified=true WHERE business_day=m+30;
 BEGIN
  DELETE FROM stock_monthly WHERE business_ym='2026-11-01' AND slice_id=4;
  PERFORM pg_temp.run_month(m); RAISE EXCEPTION 'missed missing prior';
 EXCEPTION WHEN not_null_violation THEN NULL; END;
 BEGIN
  PERFORM pg_temp.run_month(m); RAISE EXCEPTION 'interrupt';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'interrupt' THEN RAISE; END IF; END;
 ASSERT NOT EXISTS(SELECT FROM stock_monthly WHERE business_ym=m);
 PERFORM pg_temp.run_month(m);
 BEGIN
  PERFORM pg_temp.run_month(m); RAISE EXCEPTION 'missed duplicate';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 ASSERT (SELECT count(*)=5 AND sum(closing_qty)=23 AND sum(allocated_qty)=2 AND sum(hold_qty)=0 FROM stock_monthly WHERE business_ym=m);
 ASSERT (SELECT closing_qty=7 FROM stock_monthly WHERE business_ym=m AND slice_id=4);
 ASSERT (SELECT opening_qty=0 AND closing_qty=1 AND adjust_out_qty=0.125 FROM stock_monthly WHERE business_ym=m AND slice_id=5);
 ASSERT (SELECT closing_qty=12 FROM stock_daily WHERE slice_id=2 AND business_day<=m+17 ORDER BY business_day DESC LIMIT 1);
 -- Approved historical correction represented by an independent adjustment.
 INSERT INTO work_event VALUES (2018,m+15,'ADJUST_IN',NULL,NULL);
 INSERT INTO stock_ledger VALUES (2018,1,2,NULL,0.500,0);
 UPDATE be_period SET verified=false WHERE business_day>=m+15;
 DELETE FROM stock_monthly WHERE business_ym=m;
 DELETE FROM stock_daily WHERE business_day>=m+15;
 FOR i IN 15..30 LOOP
   PERFORM pg_temp.run_day(m+i);
   UPDATE be_period SET verified=true WHERE business_day=m+i;
 END LOOP;
 PERFORM pg_temp.run_month(m);
 ASSERT (SELECT closing_qty=10 FROM stock_daily WHERE business_day=m+14 AND slice_id=2);
 ASSERT (SELECT closing_qty=12.500 FROM stock_monthly WHERE business_ym=m AND slice_id=2);
 ASSERT (SELECT sum(closing_qty)=23.500 FROM stock_monthly WHERE business_ym=m);
 BEGIN
  INSERT INTO work_event VALUES(2020,m+27,'UNKNOWN',NULL,NULL);
  INSERT INTO stock_ledger VALUES(2020,1,2,NULL,1,0);
  PERFORM pg_temp.run_day(m+27); RAISE EXCEPTION 'unclassified accepted';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'unknown flow' THEN RAISE; END IF; END;
END $$;
SELECT slice_id,opening_qty,closing_qty,allocated_qty,hold_qty FROM stock_monthly WHERE business_ym='2026-12-01' ORDER BY 1;
PREPARE asof_dm(bigint,date,date) AS
WITH candidates AS (
  (SELECT business_day AS d, closing_qty, allocated_qty, hold_qty
     FROM stock_daily
    WHERE slice_id=$1 AND business_day BETWEEN $2 AND $3
    ORDER BY business_day DESC LIMIT 1)
  UNION ALL
  SELECT ($2::date - 1), closing_qty, allocated_qty, hold_qty
    FROM stock_monthly
   WHERE slice_id=$1 AND business_ym=($2::date - interval '1 month')::date
)
SELECT * FROM candidates ORDER BY d DESC LIMIT 1;

EXECUTE asof_dm(2,'2026-12-01','2026-12-15');
EXECUTE asof_dm(2,'2026-12-01','2026-12-31');
EXECUTE asof_dm(4,'2026-12-01','2026-12-31');
DEALLOCATE asof_dm;
SELECT 'DM-PG PASS' AS result;
ROLLBACK;
```

</details>

<details>
<summary>500만 구획 잔량 복원 시험 SQL</summary>

```sql
BEGIN;
SET LOCAL work_mem='64MB';
CREATE TEMP TABLE prev(slice_id bigint primary key,qty numeric(18,3) not null);
CREATE TEMP TABLE dl(day date,slice_id bigint,qty numeric(18,3) not null,primary key(day,slice_id));
INSERT INTO prev SELECT i,10 FROM generate_series(1,5000000) i;
INSERT INTO dl SELECT date '2026-12-01'+((i-1)/200000),1+((i-1)%200000)*5,10+((i-1)/200000)+1 FROM generate_series(1,1000000) i;
ANALYZE prev;
ANALYZE dl;
CREATE TEMP TABLE measured(n bigint,total numeric,elapsed_ms numeric);
DO $$
DECLARE t timestamptz; n bigint; total numeric;
BEGIN
 FOR i IN 1..3 LOOP
  t:=clock_timestamp();
  SELECT count(*),sum(coalesce(d.qty,p.qty)) INTO n,total
  FROM prev p LEFT JOIN (
    SELECT DISTINCT ON(slice_id) slice_id,qty FROM dl WHERE day <= DATE '2026-12-31'
    ORDER BY slice_id,day DESC
  ) d USING(slice_id);
  IF n<>5000000 OR total<>51000000 THEN RAISE EXCEPTION 'count or balance mismatch'; END IF;
  INSERT INTO measured VALUES(n,total,1000*extract(epoch from clock_timestamp()-t));
 END LOOP;
END $$;
SELECT * FROM measured;
ROLLBACK;
```

</details>

[위키 지침](../wiki/운영지침.md)과 [지식 지도](../wiki/index.md)를 확인하고 개발현황·미결사항·재고관리와 연결했다. 프로젝트 엔진과 영구 스키마는 그대로다.
