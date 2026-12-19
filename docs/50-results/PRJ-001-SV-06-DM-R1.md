---
id: SV-06-DM-R1
date: 2026-12-19
status: review
---
# SV-06-DM 보완 검증 1차

**분리 모델 유지.** [최초 실험](PRJ-001-SV-06-DM-Additional.md)의 두 반례를 먼저 재현하고, 같은 시험 DB에서 방어 로직을 추가해 차단을 확인했다. 기준 main `0dc3a7633295edd35c8da7a3f7d8653fb5a80306`, PostgreSQL 16.2, READ COMMITTED, 별도 시험 클러스터. [인수 기준](../40-tasks/PRJ-001-SV-04-DM-Acceptance.md) 중 A02·A05·A06·A08 대상이다. Claude Code의 PR #51과 분리해 진행했다. 엔진·영구 DDL·기존 검산은 그대로 유지한다.

## 무엇이 달라졌는가

|사례|기대 및 실제 관측|
|---|---|
|A02 마감 선행|신규 기간 INSERT가 대기했다가 마감 커밋 후 OPEN|
|A02 개방 선행|마감이 기다리고 재검사 후 12월 5행 26.500 확정|
|A06 입고 1행 유실|기존 25.500 오확정 재현. 보완 후 월 상세 0행, 월 완료 false|
|A06 건수 동일한 수량 변경, 무거래일 누락, 버전 오류, 지문 NULL|각각 BLOCK. 정상 무거래일의 0건은 허용|
|A06 삭제가 먼저 시작됨|월 확정 요청이 대기하고 삭제 커밋 후 BLOCK|
|A06 마감 후 뒤늦은 변경|동일 잠금 절차를 따르는 수정 요청이 대기 후 REJECT. 조회 전용 역할의 DELETE·UPDATE 2종·TRUNCATE 모두 거절|
|A05 정상 대사|실제 [A7 PostgreSQL DDL](../../app/prj001/db_pg/01_schema.sql)에 가상 입고·예약·부분 할당·피킹·반납 7사건 10행. 불일치 0건|
|A05 오류 주입|같은 창고·상품에서 화주별 미할당 2와 3을 뒤바꾸면 통제키 오류 2건. 소진 확보 잔량 오류 1건, 구획 할당 오류 1건. 할당 원장 구획을 NULL로 바꾸면 통제·구획·키 각 1건|
|A06 상쇄|피킹과 반납의 물리 이동량을 모두 2배로 변경하면 잔고 대사 오류 0건. 변경 전 원장 지문 대조에서 사건 6과 7 검출|

기존 6회에 더해 4회 대기를 pg_blocking_pids로 확인했다. A02는 BE_PERIOD에 SHARE ROW EXCLUSIVE를 먼저 획득해 신규 행 등록과 직렬화했다. 월 확정은 이후 일 상세에 SHARE를 얻고 일자별 건수·지문·버전을 대조한다. 잠금만으로는 대기하던 수정이 커밋 후 실행될 수 있어 수정 경로도 월 상태를 다시 확인한다. 이 방식은 기간 전체와 일 상세 전체에 쓰기 경합을 일으킬 수 있다. 실제 거래가 기간 행을 먼저 잠그는 경로와의 교착·대기 비용 검증 전에는 적용하지 않는다.

신규 운영 표는 제안하지 않는다. 일별 지문은 기존 무결성 시험 뷰를 재사용했다. 원장 비교용 임시 사본은 결함 주입 전 정답이다. 일 마감 이후 원본과 증거를 동시에 바꾸는 경우, 승인된 재개방, 실제 애플리케이션 역할과 불량 처분 전 유형은 검증 범위 밖이다. MD5와 문자열 집계는 소량 시험용이며 대량 감사 증거로 선정하지 않았다.

## A08 동일한 일마감 SQL 반복

500만 구획의 전월 잔량은 각 10개다. 12월 15일 입고 원장 100만 건을 사용했다. 두 분포 모두 최신 일별 행을 DISTINCT ON으로 먼저 구한 뒤 조인한다. 같은 DB에서 분산 2회 후 집중 2회 순서로 일 상세를 비우고 통계를 갱신했다. 매회 신규 적재이며 각 구획의 기초·기말 오류와 합계를 검사했다. shared_buffers 128 MB, work_mem 96 MB. EXPLAIN ANALYZE의 함수 실행 시간이다.

|분포|회차|실행 ms|WAL 바이트|일 상세 행|입고 합|기말 합|오류|
|---|---:|---:|---:|---:|---:|---:|---:|
|분산|1|34819.484|397246001|1000000|1000000|11000000|0|
|분산|2|35124.416|353083242|1000000|1000000|11000000|0|
|집중|1|2981.766|3951321|10000|1000000|1100000|0|
|집중|2|2898.331|3500806|10000|1000000|1100000|0|

기말 합계는 변동 구획만 포함한다. 두 경우의 전체 환산 기말은 5,100만이다. 앞선 시험과 달리 이번에는 일 SQL을 통일했다. 빈 일마감 표에 대한 첫날 실행이며 이전 일자가 누적된 경우, 운영 트랜잭션 혼합, 지문 계산과 잠금까지 포함한 시간은 아니다. 두 번의 실행으로 SLA나 G3를 판정하지 않는다.

## 재현 및 후속 작업

빈 시험 DB에서만 실행한다. 저장소 루트에서 [이전 결과서](PRJ-001-SV-06-DM-Additional.md)의 첫 Python 블록 뒤에 아래 코드를 이어서 python3로 실행한다. psycopg 3과 시험 DB의 세션 종료·역할 생성 권한이 필요하다. 아래 코드의 마지막 출력은 offsetting changes detected PASS다. 별도 빈 DB에서 이전 두 번째 블록으로 생성한 wide.sql의 첫 EXPLAIN부터 끝까지 아래 SQL로 교체하고 `psql -X -v ON_ERROR_STOP=1 -f wide.sql`로 실행한다.

<details>
<summary>경합·무결성·A7 대사 재현용 Python</summary>

```python
# Append to the first Python block of SV-06-DM-Additional
o.execute("""
alter table be_period add column n bigint,add column sig text,add column rev int;
delete from stock_monthly where business_ym>='2026-12-01';
delete from stock_daily where business_day>='2026-12-01';
update be_period set verified=false,monthly=false;
""")
def lock(c):
 c.execute("lock table be_period in share row exclusive mode")
 gate(c)
def seal(c,d):
 lock(c)
 c.execute("select run_day(%s)",(d,))
 c.execute("""update be_period p set verified=true,n=f.n,sig=f.sig,rev=1
 from fingerprint f where p.business_day=f.business_day and p.business_day=%s""",(d,))
def close_dec(c):
 lock(c)
 c.execute("lock table stock_daily in share mode")
 if one(c,"select monthly from be_period where business_day='2026-12-31'"):return 'DONE'
 if one(c,"""select count(*) from be_period p join fingerprint f using(business_day)
 where business_day between '2026-12-01' and '2026-12-31'
 and p.verified and p.rev=1 and p.n=f.n and p.sig=f.sig""")!=31:return 'BLOCK'
 return month(c)
from datetime import date
for d in range(1,32):
 with o.transaction():seal(o,date(2026,12,d))
assert one(o,"select n from be_period where business_day='2026-12-02'")==0
for bad in [
 "delete from stock_daily where business_day='2026-12-25'",
 "update stock_daily set receipt_qty=receipt_qty+1,closing_qty=closing_qty+1 where business_day='2026-12-25'",
 "delete from be_period where business_day='2026-12-02'",
 "update be_period set rev=0 where business_day='2026-12-02'",
 "update be_period set sig=null where business_day='2026-12-02'"]:
 o.execute('begin')
 o.execute(bad)
 assert close_dec(o)=='BLOCK' and not one(o,monthly_visible)
 o.execute('rollback')
def raw_open(c):
 c.execute("insert into be_period(business_day,verified) values('2027-03-01',false)")
 return 'OPEN'
a.execute('begin')
assert close_dec(a)=='OK'
race(raw_open,'OPEN')
assert totals()==(5,26.5) and tx(o,close_dec)=='DONE'
o.execute("delete from stock_monthly where business_ym='2026-12-01';update be_period set monthly=false")
a.execute("begin;insert into be_period(business_day,verified) values('2027-03-02',false)")
race(close_dec,'OK')
assert totals()==(5,26.5)
o.execute("delete from stock_monthly where business_ym='2026-12-01';update be_period set monthly=false")
def late_change(c):
 lock(c)
 if one(c,"select monthly from be_period where business_day='2026-12-31'"):
  return 'REJECT'
 c.execute("delete from stock_daily where business_day='2026-12-25'")
 return 'WRITTEN'
a.execute('begin')
assert close_dec(a)=='OK'
race(late_change,'REJECT')
assert totals()==(5,26.5)
o.execute("""create role dm_reader nologin;
grant usage on schema dm to dm_reader;
grant select on stock_daily,stock_monthly,be_period to dm_reader;
set role dm_reader""")
assert totals()==(5,26.5)
for sql in ["delete from stock_daily","update stock_monthly set receipt_qty=0","update be_period set monthly=false","truncate stock_daily"]:
 try:o.execute(sql)
 except pg.errors.InsufficientPrivilege:pass
 else:raise AssertionError(sql)
o.execute("reset role")
o.execute("delete from stock_monthly where business_ym='2026-12-01';update be_period set monthly=false")
print("late change and reader permissions PASS")
a.execute("begin;delete from stock_daily where business_day='2026-12-25'")
race(close_dec,'BLOCK')
assert not one(o,monthly_visible)
print('A02/A06 guards PASS')
o.execute("create schema a7;set search_path=a7")
o.execute(Path("app/prj001/db_pg/01_schema.sql").read_text(encoding='utf8'))
o.execute("""insert into warehouse values(1);
insert into party values(1),(2);
insert into product values(1);
insert into location values(1,1,'STORAGE'),(2,1,'STAGING');
insert into stock_avail_ctrl values(1,1,1,2),(1,2,1,3);
insert into outbound_order select i,1,i,i,'o'||i,'TEST',1,'OPEN' from generate_series(1,2)i;
insert into outbound_line select i,1,i,1,i,1,5,0,0 from generate_series(1,2)i;
insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,stock_status,on_hand_qty,allocated_qty)
values(1,1,1,1,1,'AVAILABLE',10,2),(2,1,1,1,2,'AVAILABLE',0,0),(3,1,2,1,1,'AVAILABLE',10,0);
insert into stock_commitment values(1,1,1,1,1,null,'UNALLOCATED',2),(2,1,1,1,1,1,'ALLOCATED',2),(3,1,1,1,1,2,'PICKED',0),(4,2,1,2,1,null,'UNALLOCATED',3);
insert into command_receipt select i,'TEST','r'||i,'h' from generate_series(1,7)i;
insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date)
select i,i,'e'||i,'h',t,date '2026-12-01' from unnest(array['RECEIPT','RECEIPT','RESERVE','RESERVE','ALLOCATE','PICK','PICK_RETURN']) with ordinality v(t,i);
insert into stock_ledger select e,l,s,c,h,q,null,case when q<>0 then now() end from (values
(1,1,1,null,10,0),(2,1,3,null,10,0),(3,1,null,1,0,4),(4,1,null,4,0,3),
(5,1,null,1,0,-2),(5,2,1,2,0,2),(6,1,1,2,-1,-1),(6,2,2,3,1,1),(7,1,2,3,-1,-1),(7,2,1,2,1,1)) v(e,l,s,c,h,q);
create view audit as
with l as (select * from stock_ledger join work_event using(event_id) where effective_date<=date '2026-12-01'),
r as (select commitment_id,sum(commitment_delta) q from l group by 1),
s as (select slice_id,sum(on_hand_delta) h,sum(commitment_delta) q from l group by 1),
u as (select warehouse_id,owner_id,product_id,sum(commitment_delta) q from l join stock_commitment using(commitment_id)
 where l.slice_id is null group by 1,2,3)
select 'commit' kind from stock_commitment left join r using(commitment_id) where open_qty<>coalesce(q,0)
union all select 'slice' from stock_slice left join s using(slice_id) where allocated_qty<>coalesce(q,0) or on_hand_qty<>coalesce(h,0)
union all select 'ctrl' from stock_avail_ctrl left join u using(warehouse_id,owner_id,product_id) where unalloc_reserved_qty<>coalesce(q,0)
union all select 'key' from l join stock_commitment c using(commitment_id) where l.slice_id is distinct from c.slice_id;""")
assert one(o,'select count(*) from audit')==0
for sql,expected in [
 ("update stock_avail_ctrl set unalloc_reserved_qty=5-unalloc_reserved_qty",['ctrl','ctrl']),
 ("update stock_commitment set open_qty=1 where commitment_id=3",['commit']),
 ("update stock_slice set allocated_qty=1 where slice_id=1",['slice']),
 ("update stock_ledger set slice_id=null where event_id=5 and leg_no=2",['ctrl','key','slice'])]:
 o.execute('begin')
 o.execute(sql)
 rows=[x[0] for x in o.execute('select kind from audit order by 1')]
 assert rows==expected,rows
 o.execute('rollback')
print("A05 PASS")
o.execute("""create view source_stamp as
 select event_id,md5(string_agg(to_jsonb(l)::text,',' order by leg_no)) sig
 from stock_ledger l group by event_id;
 create temp table saved as table source_stamp""")
o.execute("begin;update stock_ledger set on_hand_delta=on_hand_delta*2 where event_id in (6,7)")
assert one(o,'select count(*) from audit')==0
assert o.execute("""select event_id from saved full join source_stamp using(event_id)
 where saved.sig is distinct from source_stamp.sig order by 1""").fetchall()==[(6,),(7,)]
o.execute("rollback")
print('offsetting changes detected PASS')
```

</details>

<details>
<summary>일마감 반복 측정 SQL</summary>

```sql
analyze stock_daily;
explain(analyze,buffers,wal,timing off) select run_day('2026-12-15');
select count(*),sum(receipt_qty),sum(closing_qty),count(*) filter(where opening_qty<>10 or closing_qty<>11) from stock_daily;
truncate stock_daily;
analyze stock_daily;
explain(analyze,buffers,wal,timing off) select run_day('2026-12-15');
select count(*),sum(receipt_qty),sum(closing_qty),count(*) filter(where opening_qty<>10 or closing_qty<>11) from stock_daily;
truncate stock_daily;
truncate stock_ledger;
insert into stock_ledger select i,1,1+(i-1)%10000,null,1,0 from generate_series(1,1000000)i;
analyze stock_ledger;
analyze stock_daily;
explain(analyze,buffers,wal,timing off) select run_day('2026-12-15');
select count(*),sum(receipt_qty),sum(closing_qty),count(*) filter(where opening_qty<>10 or closing_qty<>110) from stock_daily;
truncate stock_daily;
analyze stock_daily;
explain(analyze,buffers,wal,timing off) select run_day('2026-12-15');
select count(*),sum(receipt_qty),sum(closing_qty),count(*) filter(where opening_qty<>10 or closing_qty<>110) from stock_daily;
truncate stock_daily;
```

</details>

다음은 구현 담당이 실제 거래·기간 개방·정정 경로의 잠금 순서를 맞추고 A7 업무 호출과 월 검증을 연결한 격리 회귀 시험을 수행한다. 대량에서는 일 지문 비용과 거래 대기시간을 함께 측정한다. [위키 운영지침](../wiki/운영지침.md), [지도](../wiki/index.md), PM-03에 따라 이 결과서와 분리 설계, 인수 조건, SQL 검증 계획, 작업 일지, 위키 지도·개발현황·미결사항·재고관리·변경 기록을 갱신했다. 단계 및 승인 변경은 없다.
