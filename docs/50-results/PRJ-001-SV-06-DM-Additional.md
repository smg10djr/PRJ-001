---
id: SV-06-DM
date: 2026-12-19
status: review
---
# SV-06-DM · 분리형 일·월마감 추가 검증

**판정은 조건부 보류다.** 일·월 테이블은 분리해서 유지한다. 새 업무일 개방과 일 상세 유실에 대한 보호가 없는 축소 SQL을 그대로 사용하면 정확성을 보장할 수 없다. [모델 V1.1](../25-model/PRJ-001-SV-04-Daily-Monthly.md)에서 요구한 통제의 필요성을 확인했다. 실제 A7 운영 장애를 확인한 것은 아니다.

기준 main `8874c90c5577b17189186759ffed3bb5850a442c` · [SV-06 기존 실험](https://github.com/smg10djr/PRJ-001/blob/dc88cb77b8336e633bbbebea5ac989e85f1ecd65/docs/50-results/PRJ-001-SV-06-result.md) §4 · [분리형 기준 SQL](PRJ-001-SV-04-Daily-Monthly-PG.md) · [인수 조건](../40-tasks/PRJ-001-SV-04-DM-Acceptance.md). PR #51의 공통 마감 10건은 비교 자료로 보존했다. 이번 범위는 SV-T14의 분리형 후속 시험이다. 기존 Ruby 경로·검산 감축·마이그레이션은 변경하지 않았다.

## 1. 먼저 막아야 할 두 경우

1. **A06 · 완료 표시만 남은 날.** 정정 후 12월 말 5구획 합계는 26.500이다. 25일 구획 2의 입고 1건을 삭제하고 검증 표시를 유지했다. 월마감은 5행 25.500을 정상 저장했다. 마지막 변동이 사라지면 수불 합계와 최종 잔량 모두 1만큼 줄어 산식도 통과한다. 월 행 수 검사만으로는 검출되지 않는다.
2. **A02 · 기간 신규 등록.** 기존 62일을 날짜순으로 모두 잠가도 다른 세션이 63번째 업무일을 추가했다. 반대로 마감과 신규 등록 모두 동일한 트랜잭션 잠금을 먼저 얻도록 하니 신규 등록이 대기했다. 기존 행 잠금만으로 새 행 생성을 통제할 수 없다.

**권고 순서.** 마감·기간 개방·정정이 공통 경계 잠금을 먼저 획득하고 기간 행을 날짜순으로 잠근 뒤 상태와 후속 실적을 다시 읽는다. 이번 실험의 전역 잠금은 재현용이다. 실제 키 범위와 모든 쓰기 진입점의 적용을 검토한다. 일 확정 시 기존 BE_PERIOD에 버전·상세 수·정렬된 수량 지문을 원자적으로 남기고 무거래일도 0건으로 명시한다. 월 확정 전 달력과 일별 증거를 다시 대조한다. 불일치 시 월 공개를 중단하고 근거를 남긴다. 월 표식은 별도로 관리한다. 새 변경 명단이나 선점 표는 필요하지 않았다.

## 2. 인수 항목별 관측

PostgreSQL 16.2, READ COMMITTED, 별도 시험 DB. V1.1 단일 세션 SQL을 재실행하고 같은 데이터를 여러 연결에서 읽도록 일반 표로 전환했다. 일·월 검증 표식과 기간 잠금은 시험용 보조 로직이다. 아래 결과는 인수 항목 전체의 일괄 통과를 뜻하지 않는다.

|ID|기대와 실제|남은 확인|
|---|---|---|
|A01|거래 선행 시 대기 후 12→13, 재생 추가 0. 마감 선행 시 신규 거래 CLOSED. pg_blocking_pids 확인|실제 COMMAND_RECEIPT 재생과 현재고 대조|
|A02|선행 미완료 GAP, 이후 실적 FUTURE, 24일 마감 뒤 25일 진입, 계획 1행 보존. 신규 개방 우회 재현 후 공통 잠금 대기 확인|신규 개방 차단을 모든 업무 경로에서 보장|
|A03|일·월 각각 커밋 전 세션 강제 종료 후 상세·표식 모두 없음. 두 번째 마감은 대기 후 DONE. 별도 2월 시험에서 COMMIT 응답을 읽지 않고 종료 후 재요청, 일 1행 17.5와 월 6행 28.5 유지|실제 네트워크 단절과 엔진 응답 원문 재생|
|A04|기존 9개 일 상세, 신규·무거래·0 전환·순변동 0·보류·해제·전월 누락 회귀 확인. 2028년 2월 28일까지만 있으면 거절, 29일 포함 시 6행 27.5|실제 영업 달력·이관 근거|
|A05|확보 2011·2012 각각 2, 가상 화주 A·B 미할당 2·3. 피킹·반납 후 두 구획 이동 입출 각 1, 할당 2·0. 미분류 물리 사건 거절|실제 통제 복합키·확보 잔량·불량 처분 유형 전수 매핑이 축소 표에 없음|
|A06|앞의 유실 미탐. 시험용 일 지문 비교로 삭제·같은 건수의 수량 변경·무거래일 표식 삭제 검출. 같은 오류 2회 기록 시 1행. 사건 1020 양쪽 수량을 두 배로 바꿔도 순합 0, 일 지문 불변, 원본 대조 2행 차이|일 지문만으로 원장 변조를 검출할 수 없다. 독립 원장 증거·사건별 대조 및 실제 오류 이력 필요|
|A07|12월 16일 +0.500 반영 중 다른 세션은 REBUILDING, 롤백 뒤에도 미공개. 재실행 후 1월 구획 2의 기초/기말 15/16 → 15.5/16.5. 12월 15일 10과 승인 예시 보존|시험은 무효화 후 일괄 재생. 실제 권한·버전·부분 재개와 조회 우회 통제 필요|
|A08|아래 실측 참조|성능 한도 미정. 장기 혼합 부하와 대량 복구 시간은 별도|

총 6회 대기를 관측했다. 앞선 거래, 마감 후 쓰기, 일 중복, 다음 날 진입, 월 중복, 신규 개방 순이다. 대기 검사는 시간 지연 추정 없이 차단 세션 PID로 판정했다. 일 지문 실험의 MD5는 우발적 변경 비교 예시이며 감사용 위변조 방지 수단으로 채택하지 않는다.

## 3. 500만 구획 월 전체 적재

전월 기말 각 10, 12월 15일 신규 입고 이벤트 100만·통합원장 100만 행, 나머지 일자는 검증 완료로 설정했다. 비분할 일반 표, PK·FK·CHECK 적용, shared_buffers 128 MB, work_mem 96 MB. 집중은 1만 구획에 각 100, 분산은 100만 구획에 각 1이다. 예상 월 500만 행, 수량 5,100만, 구획별 오류 0건이다. 실제 자료는 입고 유형만 사용했다.

**일마감 실행계획 주의.** 빈 일마감 표에 ANALYZE를 수행한 최초 분산 시험은 원본 LATERAL로 2분 이상 일마감을 끝내지 못해 중단했다. 동일 조건에서 재구성한 EXPLAIN은 구획별 순차 스캔 계획이었다. 별도 2만 키 축소 재현에서 빈 표 통계가 있으면 원안 20,000회 순차 스캔 2,572.725ms, 최신행 선집계 1회 231.773ms였다. 통계 수집 전 인덱스 계획에서는 274.804ms와 281.114ms였다. 항상 선집계가 빠르다고 볼 수 없다. 두 쿼리로 기능 회귀를 각각 실행했다.

|측정|집중 · 기존 일 SQL|분산 · 일 최신행 선집계|
|---|---:|---:|
|일마감 호출 시간(psql)|4.333초|33.724초|
|월마감 실행시간(EXPLAIN)|59.215초|56.207초|
|월 행 / 수량 / 오류|5,000,000 / 51,000,000 / 0|5,000,000 / 51,000,000 / 0|
|월 shared hit / read 블록|50,075,193 / 231,634|54,427,855 / 354,848|
|월 temp 읽기 / 쓰기 블록|23,198 / 23,198|39,496 / 39,496|
|월 WAL 바이트(EXPLAIN)|1,554,311,901|1,662,430,250|
|월 단건 / 키 기반 100행(ms)|0.067 / 0.055|0.050 / 0.186|
|월 전체 500만 행 스캔(ms)|803.534|709.774|

각 조건 1회, 별도 클러스터에서 다른 실험과 자원을 일부 공유했다. 분포와 일 SQL이 함께 달라 성능 우열을 판정하지 않는다. 월 SQL은 동일하다. 단건·페이지는 PK, 전체는 전월 포함 1천만 행 순차 스캔이다. 결과 전송·앱 처리 제외. 월 함수 전체의 EXPLAIN 수치이며 월말 일별 지문 검증, 원장 생성 업무 처리, 운영 동시 부하 및 장애 복구 비용은 포함하지 않았다. G3 통과 판정은 유보한다.

## 4. 재현과 후속 조치

빈 전용 DB에서만 수행한다. Python 3, psycopg 3.3.10, psql, PG 환경변수 사용. 첫 블록을 저장소 루트에서 `python3 dm_test.py`로 실행한다. 두 번째는 `python3 make_dm.py`로 생성 후 서로 다른 빈 DB에서 `psql -X -v ON_ERROR_STOP=1 -f hot.sql`과 `psql -X -v ON_ERROR_STOP=1 -f wide.sql`을 각각 실행한다. 이번 실행은 기준 문서에서 추출한 SQL을 직접 주입했다. 생성 SQL 두 개는 실제 실행문과 일치함을 비교했다. 기능 시험은 원본 및 wide의 최신행 조인 치환 후 각각 실행했다. 예상 출력은 대기 6번, A06 unsafe month accepted 25.500, new day bypassed existing row locks, supplement PASS, unread commit PASS다. 반례 재현 성공을 결함 해소로 해석하지 않는다.

<details>
<summary>기능·경합 재현용 Python</summary>

```python
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
from time import monotonic,sleep
import psycopg as pg
src=Path('docs/50-results/PRJ-001-SV-04-Daily-Monthly-PG.md').read_text(encoding='utf8').split('```sql\n')[1].split('```')[0]
def connect():
 c=pg.connect(autocommit=True)
 c.execute("set search_path=dm; set statement_timeout='12s'")
 return c
a,b,o=connect(),connect(),connect()
def one(c,q):
 return c.execute(q).fetchone()[0]
o.execute('create schema dm')
o.execute(src[src.index('CREATE TEMP TABLE'):src.index('\nDO $$')].replace('CREATE TEMP','CREATE').replace('pg_temp.','dm.'))
o.execute("""
alter table be_period add column monthly boolean default false;
update be_period set verified=false;
insert into be_period(business_day,verified) select date '2027-01-01'+i,false from generate_series(0,30)i;
create table evidence(id int primary key,note text);
insert into evidence values(1,'approved +0.500');
create table plan(d date);
insert into plan values('2026-12-23');
""")
def gate(c):
 c.execute("select * from be_period order by business_day for update").fetchall()
def trade(c,d,i):
 gate(c)
 if one(c,f"select exists(select from work_event where event_id={i})"): return 'REPLAY'
 if one(c,f"select verified from be_period where business_day='{d}'") is not False: return 'CLOSED'
 c.execute(f"insert into work_event values({i},'{d}','RECEIPT',null,null);insert into stock_ledger values({i},1,2,null,1,0)")
 return 'OK'
def day(c,d):
 gate(c)
 if one(c,f"select verified from be_period where business_day='{d}'"): return 'DONE'
 if one(c,f"select exists(select from be_period where business_day<'{d}' and not verified)"): return 'GAP'
 if one(c,f"select exists(select from work_event where effective_date>'{d}')"): return 'FUTURE'
 c.execute(f"select run_day('{d}');update be_period set verified=true where business_day='{d}'")
 return 'OK'
def month(c):
 gate(c)
 if one(c,"select monthly from be_period where business_day='2026-12-31'"): return 'DONE'
 c.execute("select run_month('2026-12-01');update be_period set monthly=true where business_day='2026-12-31'")
 return 'OK'
def tx(c,fn):
 with c.transaction(): return fn(c)
def race(fn,expected):
 with ThreadPoolExecutor(1) as pool:
  f=pool.submit(tx,b,fn)
  end=monotonic()+5
  while not one(o,f'select {a.info.backend_pid}=any(pg_blocking_pids({b.info.backend_pid}))'):
   assert monotonic()<end and not f.done()
   sleep(.01)
  a.execute('commit')
  assert f.result()==expected
  print('blocked then',expected)
def crash(fn,visible):
 c=connect()
 c.execute('begin')
 assert fn(c)=='OK' and one(c,visible) and not one(o,visible)
 assert one(o,f'select pg_terminate_backend({c.info.backend_pid},5000)')
 assert not one(o,visible)
 c.close()
def replay(c,lo,hi):
 c.execute(f"""do $$ declare d date:='{lo}'; begin while d<=date '{hi}' loop
 perform run_day(d); update be_period set verified=true where business_day=d;
 d:=d+1; end loop; end $$""")
replay(o,'2026-12-01','2026-12-20')
D='2026-12-21'
E='2026-12-22'
F='2026-12-23'
close=lambda c:day(c,D)
assert tx(o,lambda c:day(c,E))=='GAP'
o.execute('begin')
trade(o,E,3000)
assert close(o)=='FUTURE'
o.execute('rollback')
a.execute('begin')
assert trade(a,D,3001)=='OK'
race(close,'OK')
assert tx(o,lambda c:trade(c,D,3001))=='REPLAY'
assert one(o,"select closing_qty=13 from stock_daily where slice_id=2 and business_day='2026-12-21'")
a.execute('begin')
assert day(a,E)=='OK'
race(lambda c:trade(c,E,3002),'CLOSED')
assert tx(o,lambda c:trade(c,F,3003))=='OK'
daily_visible="select verified or exists(select from stock_daily where business_day='2026-12-23') from be_period where business_day='2026-12-23'"
crash(lambda c:day(c,F),daily_visible)
a.execute('begin')
assert day(a,F)=='OK'
race(lambda c:day(c,F),'DONE')
assert one(o,"select verified and (select count(*)=1 from stock_daily where business_day='2026-12-23' and closing_qty=14) from be_period where business_day='2026-12-23'")
a.execute('begin')
assert day(a,'2026-12-24')=='OK'
race(lambda c:trade(c,'2026-12-25',3004),'OK')
assert one(o,"select count(*) from plan")==1
replay(o,'2026-12-25','2026-12-31')
monthly_visible="select monthly or exists(select from stock_monthly where business_ym='2026-12-01') from be_period where business_day='2026-12-31'"
crash(month,monthly_visible)
a.execute('begin')
assert month(a)=='OK'
race(month,'DONE')
assert one(o,"select monthly from be_period where business_day='2026-12-31'")
def totals():
 return o.execute("select count(*),sum(closing_qty) from stock_monthly where business_ym='2026-12-01'").fetchone()
assert totals()==(5,26)
assert tx(o,month)=='DONE' and tx(o,lambda c:day(c,F))=='DONE'
assert tx(o,lambda c:trade(c,'2027-01-01',3005))=='OK'
replay(o,'2027-01-01','2027-01-31')
o.execute("select run_month('2027-01-01');update be_period set monthly=true where business_day='2027-01-31'")
jan="select opening_qty,closing_qty from stock_monthly where business_ym='2027-01-01' and slice_id=2"
assert o.execute(jan).fetchone()==(15,16)
o.execute("""insert into work_event values(3010,'2026-12-16','ADJUST_IN',null,null);
insert into stock_ledger values(3010,1,2,null,.5,0);
update be_period set verified=false,monthly=false where business_day>='2026-12-16'""")
def rebuild(c):
 c.execute("delete from stock_monthly where business_ym>='2026-12-01';delete from stock_daily where business_day>='2026-12-16'")
 replay(c,'2026-12-16','2026-12-31')
 assert month(c)=='OK'
 replay(c,'2027-01-01','2027-01-31')
 c.execute("select run_month('2027-01-01');update be_period set monthly=true where business_day='2027-01-31'")
view="select case when monthly then 'READY' else 'REBUILDING' end from be_period where business_day='2027-01-31'"
a.execute('begin')
rebuild(a)
assert one(o,view)=='REBUILDING'
a.execute('rollback')
assert one(o,view)=='REBUILDING' and totals()==(5,26)
tx(a,rebuild)
assert one(o,view)=='READY' and o.execute(jan).fetchone()==(15.5,16.5)
assert one(o,"select closing_qty from stock_daily where slice_id=2 and business_day='2026-12-15'")==10
assert one(o,'select note from evidence')=='approved +0.500'
assert totals()==(5,26.5)
o.execute("begin;delete from stock_monthly where business_ym='2026-12-01';delete from stock_daily where business_day='2026-12-25';select run_month('2026-12-01')")
assert totals()==(5,25.5)
print('A06 unsafe month accepted',totals())
o.execute('rollback')
o.execute("""begin;insert into be_period(business_day,verified) select date '2028-02-01'+i,true from generate_series(0,27)i;
insert into stock_monthly select '2028-01-01',slice_id,closing_qty,0,0,0,0,0,0,closing_qty,allocated_qty,hold_qty,now() from stock_monthly where business_ym='2027-01-01'""")
try:
 with o.transaction(): o.execute("select run_month('2028-02-01')")
except pg.errors.RaiseException as ex: assert ex.diag.message_primary=='incomplete'
else: raise AssertionError()
o.execute("insert into be_period values('2028-02-29',true,false); select run_month('2028-02-01')")
assert one(o,"select count(*)=6 and sum(closing_qty)=27.5 from stock_monthly where business_ym='2028-02-01'")
o.execute('rollback')
print('DM tests complete')
# Supplemental destructive probes in disposable transactions
o.execute("""
create view fingerprint as
select p.business_day,count(d.slice_id) n,
md5(coalesce(string_agg((to_jsonb(d)-'closed_at')::text,',' order by d.slice_id),'')) sig
from be_period p left join stock_daily d using(business_day) group by 1;
create table sealed as select * from fingerprint;
create table issues(d date,rule text,primary key(d,rule));
create view broken as
select business_day from sealed full join fingerprint using(business_day)
where (sealed.n,sealed.sig) is distinct from (fingerprint.n,fingerprint.sig)
""")
for mutation in ["delete from stock_daily","update stock_daily set receipt_qty=receipt_qty+1,closing_qty=closing_qty+1"]:
 o.execute('begin')
 o.execute(mutation+" where business_day='2026-12-25'")
 for _ in range(2):
  o.execute("insert into issues select business_day,'OPEN' from broken on conflict do nothing")
 assert one(o,"select count(*) from issues")==1 and one(o,"select count(*) from broken")==1
 o.execute("rollback")
assert one(o,'select count(*) from broken')==0
o.execute("begin;delete from be_period where business_day='2026-12-02'")
assert one(o,'select count(*) from broken')==1
o.execute('rollback')
a.execute('begin')
gate(a)
b.execute("begin; set local lock_timeout='500ms'; insert into be_period values('2027-02-01',false,false)")
assert one(b,"select count(*) from be_period")==63
b.execute('rollback')
a.execute('rollback')
print("new day bypassed existing row locks")
o.execute("""begin;
create table leg_copy as table stock_ledger;
update stock_ledger set on_hand_delta=on_hand_delta*2 where event_id=1020;
""")
assert one(o,'select sum(on_hand_delta)=0 from stock_ledger where event_id=1020')
assert one(o,'select count(*) from (table leg_copy except table stock_ledger) t')==2
assert one(o,'select count(*) from broken')==0
o.execute('rollback')
assert o.execute("select commitment_id,sum(commitment_delta) from stock_ledger group by 1 having sum(commitment_delta)<>0 order by 1").fetchall()==[(2011,2),(2012,2)]
o.execute("""begin;
insert into work_event values(4000,'2027-01-02','RESERVE'),(4001,'2027-01-02','PICK'),(4002,'2027-01-02','PICK_RETURN');
insert into stock_ledger values(4000,1,null,4010,0,3),(4001,1,2,2012,-1,-1),(4001,2,3,4011,1,1),(4002,1,3,4011,-1,-1),(4002,2,2,2012,1,1);
select run_day('2027-01-02');
create view ctrl as select owner_id,sum(commitment_delta) qty from stock_ledger join
(values(2011,'A'),(4010,'B')) k(commitment_id,owner_id) using(commitment_id)
where slice_id is null group by 1""")
assert o.execute('select * from ctrl order by 1').fetchall()==[('A',2),('B',3)]
assert o.execute("select slice_id,move_in_qty,move_out_qty,allocated_qty from stock_daily where business_day='2027-01-02' order by 1").fetchall()==[(2,1,1,2),(3,1,1,0)]
o.execute("rollback")
print('supplement PASS')
# Serialize opening new periods with the same transaction lock.
def open_day(c):
 c.execute("select pg_advisory_xact_lock(6206)")
 c.execute("insert into be_period values('2027-02-01',false,false)")
 return 'OPEN'
a.execute('begin; select pg_advisory_xact_lock(6206)')
gate(a)
race(open_day,'OPEN')
assert tx(o,lambda c:trade(c,'2027-02-01',5001))=='OK'
def lost(fn,seen):
 c=connect()
 c.execute('begin')
 assert fn(c)=='OK'
 c.pgconn.send_query(b'COMMIT')
 while c.pgconn.flush(): sleep(.01)
 end=monotonic()+5
 while not one(o,seen):
  assert monotonic()<end
  sleep(.01)
 c.close() # no get_result()
 assert tx(o,fn)=='DONE'
lost(lambda c:day(c,'2027-02-01'),"select verified from be_period where business_day='2027-02-01'")
assert one(o,"select count(*)=1 from stock_daily where business_day='2027-02-01' and closing_qty=17.5")
o.execute("insert into be_period select date '2027-02-01'+i,true,false from generate_series(1,27)i")
def feb(c):
 gate(c)
 if one(c,"select monthly from be_period where business_day='2027-02-28'"):return 'DONE'
 c.execute("select run_month('2027-02-01');update be_period set monthly=true where business_day='2027-02-28'")
 return 'OK'
lost(feb,"select monthly from be_period where business_day='2027-02-28'")
assert one(o,"select count(*)=6 and sum(closing_qty)=28.5 from stock_monthly where business_ym='2027-02-01'")
print('unread commit PASS')
```

</details>

<details>
<summary>대용량 SQL 생성용 Python</summary>

```python
from pathlib import Path
src=Path('docs/50-results/PRJ-001-SV-04-Daily-Monthly-PG.md').read_text(encoding='utf8').split('```sql\n')[1].split('```')[0]
schema=src[src.index('CREATE TEMP TABLE'):src.index('INSERT INTO be_period')]+src[src.index('CREATE TEMP VIEW'):src.index('\nDO $$')]
schema=schema.replace('CREATE TEMP','CREATE').replace('pg_temp.','dmperf.')
base="""create schema dmperf;
set search_path=dmperf;
set work_mem='96MB';
"""+schema+r"""
\timing on
insert into be_period select date '2026-12-01'+i,true from generate_series(0,30)i;
insert into stock_slice select i,date '2026-11-01' from generate_series(1,5000000)i;
insert into stock_monthly select '2026-11-01',i,10,0,0,0,0,0,0,10,0,0,now() from generate_series(1,5000000)i;
insert into work_event select i,'2026-12-15','RECEIPT',null,null from generate_series(1,1000000)i;
insert into stock_ledger select i,1,1+(i-1)%10000,null,1,0 from generate_series(1,1000000)i;
analyze stock_monthly; analyze stock_slice; analyze stock_ledger; analyze work_event;
select run_day('2026-12-15');
analyze stock_daily;
select pg_current_wal_insert_lsn() as walstart \gset
explain(analyze,buffers,wal,timing off) select run_month('2026-12-01');
select pg_wal_lsn_diff(pg_current_wal_insert_lsn(),:'walstart');
select count(*),sum(closing_qty),count(*) filter(where closing_qty<>case when slice_id<=10000 then 110 else 10 end) from stock_monthly where business_ym='2026-12-01';
analyze stock_monthly;
explain(analyze,buffers,timing off) select * from stock_monthly where business_ym='2026-12-01' and slice_id=56789;
explain(analyze,buffers,timing off) select * from stock_monthly where business_ym='2026-12-01' and slice_id>2500000 order by slice_id limit 100;
explain(analyze,buffers,timing off) select * from stock_monthly where business_ym='2026-12-01';"""
wide=base.replace('i,1,1+(i-1)%10000,null','i,1,i,null').replace('<=10000 then 110','<=1000000 then 11')
wide=wide.replace('LEFT JOIN LATERAL (SELECT * FROM stock_daily x WHERE x.slice_id=f.k','LEFT JOIN (SELECT DISTINCT ON (slice_id) * FROM stock_daily x WHERE true').replace('ORDER BY business_day DESC LIMIT 1)y ON true','ORDER BY slice_id,business_day DESC)y ON y.slice_id=f.k')
wide=wide.replace('select run_day','explain(analyze,buffers,wal,timing off) select run_day').replace('analyze stock_monthly; analyze stock_slice;','analyze stock_slice; analyze stock_monthly;').replace('analyze stock_ledger; analyze work_event;','analyze work_event; analyze stock_ledger;')
for name,sql in [('hot',base),('wide',wide)]:
 Path(name+'.sql').write_text(sql)
```

</details>

다음은 구현 담당이 격리 시험에서 A02·A06 실패를 먼저 차단하고 A05 실제 키를 연결한 뒤 같은 시험을 재실행한다. 기존 실시간 검산을 유지한다. [위키 운영지침](../wiki/운영지침.md)과 [지도](../wiki/index.md), PM-03을 참조했다. 변경 범위는 본 결과서, 분리 설계, 인수 조건, SQL 검증 계획, 작업 일지, 위키 지도·개발현황·미결사항·재고관리·변경 기록이다. 단계 및 업무 승인 변경은 없다.
