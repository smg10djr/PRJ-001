---
id: SV-04-DM-SIM-001
status: review
date: 2026-12-19
baseline: 96659da2e63c8848473037b461815aa800481cc4
---
# 일마감과 월마감 분리 시험

[설계서](../25-model/PRJ-001-SV-04-Daily-Monthly.md) · [종전 마감 실험](PRJ-001-SV-04-Common-Close-result.md)

Python 3 SQLite 메모리 DB에서 두 테이블을 별도로 생성했다. EX-007의 15일 물리 수불에 16일 이후 가상 거래와 전월 기말 7인 무거래 구획 4를 추가했다. 일마감 7행을 입력하고 월마감 4행을 SQL로 생성했다.

|구획|월초|반입|반출|이동입|이동출|월말|기말 할당|기말 보류|
|---|---:|---:|---:|---:|---:|---:|---:|---:|
|1|0|90|0|0|90|0|0|0|
|2|0|5|0|90|83|12|1|0|
|3|0|0|80|83|0|3|0|0|
|4|7|0|0|0|0|7|0|0|
|합계|7|95|80|173|173|22|1|0|

- DM-01 순증감 0인 구획 1의 반입·이동출 90개씩 보존.
- DM-02 구획 2의 할당 2→1, 보류 1→0에서 최종값 1과 0 확인.
- DM-03 일마감이 없는 구획 4는 전월 잔량 7개 이월. 31일 무거래여도 전체 4행 확인.
- DM-04 31일 검증 미완료 시 확정 거절, 완료 후 생성. 동일 월 중복 입력은 PK로 거절.

위 결과는 정수 수량, 고정 달력·구획과 선입력 일마감에 대한 축소 시험이다. 업무 원장 자동 집계, 월중 신설 구획, 치환 재실행, 실제 마감 시각, PostgreSQL 경합 및 500만 구획 성능은 미검증이다. 위키 운영지침과 지식 지도에 따라 재고관리·개발현황·미결사항을 갱신했다.

<details>
<summary>Python 3 재현 코드</summary>

```python
import sqlite3
db=sqlite3.connect(':memory:')
q=db.execute
q('pragma foreign_keys=on')
q('create table stock_slice(slice_id integer primary key)')
q('create table be_period(day text primary key,verified int)')
for k in range(1,5): q('insert into stock_slice values(?)',(k,))
for d in range(1,32): q("insert into be_period values(?,1)",('2026-12-%02d'%d,))
for table,key,check in [('stock_daily','business_day','references be_period(day)'),
                        ('stock_monthly','business_ym',"check(substr(business_ym,9,2)='01')")]:
    q(f"""create table {table}(
    {key} text not null {check},slice_id int not null references stock_slice,
    opening_qty int not null,receipt_qty int not null,shipment_qty int not null,
    move_in_qty int not null,move_out_qty int not null,
    adjust_in_qty int not null,adjust_out_qty int not null,
    closing_qty int not null,allocated_qty int not null,hold_qty int not null,
    primary key({key},slice_id),
    check(closing_qty=opening_qty+receipt_qty-shipment_qty+move_in_qty-move_out_qty+adjust_in_qty-adjust_out_qty))""")
for k in range(1,5):
    n=7 if k==4 else 0
    q("insert into stock_monthly values('2026-11-01',?,?,0,0,0,0,0,0,?,0,0)",(k,n,n))
for day,k,op,rc,sh,mi,mo,end,al,h in [
 (15,1,0,90,0,0,90,0,0,0),(15,2,0,0,0,90,80,10,0,0),(15,3,0,0,80,80,0,0,0,0),
 (16,2,10,5,0,0,3,12,0,0),(16,3,0,0,0,3,0,3,0,0),
 (17,2,12,0,0,0,0,12,2,1),(18,2,12,0,0,0,0,12,1,0)]:
    q("insert into stock_daily values(?,?,?,?,?,?,?,0,0,?,?,?)",
      ('2026-12-%02d'%day,k,op,rc,sh,mi,mo,end,al,h))
db.commit()
def close():
    with db:
        if q("select count(*) from be_period where day between '2026-12-01' and '2026-12-31' and verified=1").fetchone()[0]!=31:
            raise ValueError('incomplete')
        q("""insert into stock_monthly
        with daily as (
          select *,row_number() over(partition by slice_id order by business_day desc) rn
          from stock_daily where business_day between '2026-12-01' and '2026-12-31'
        )
        select '2026-12-01',s.slice_id,p.closing_qty,
          coalesce(sum(d.receipt_qty),0),coalesce(sum(d.shipment_qty),0),
          coalesce(sum(d.move_in_qty),0),coalesce(sum(d.move_out_qty),0),
          coalesce(sum(d.adjust_in_qty),0),coalesce(sum(d.adjust_out_qty),0),
          coalesce(max(case when rn=1 then d.closing_qty end),p.closing_qty),
          coalesce(max(case when rn=1 then d.allocated_qty end),p.allocated_qty),
          coalesce(max(case when rn=1 then d.hold_qty end),p.hold_qty)
        from stock_slice s
        left join stock_monthly p on p.slice_id=s.slice_id and p.business_ym='2026-11-01'
        left join daily d on d.slice_id=s.slice_id
        group by s.slice_id,p.closing_qty,p.allocated_qty,p.hold_qty""")
q("update be_period set verified=0 where day='2026-12-31'")
db.commit()
try: close()
except ValueError: pass
else: raise AssertionError('incomplete')
q("update be_period set verified=1")
db.commit()
close()
try: close()
except sqlite3.IntegrityError: pass
else: raise AssertionError('duplicate')
rows=q("select * from stock_monthly where business_ym='2026-12-01' order by slice_id").fetchall()
assert [r[-3:] for r in rows]==[(0,0,0),(12,1,0),(3,0,0),(7,0,0)]
assert [sum(r[i] for r in rows) for i in range(2,10)]==[7,95,80,173,173,0,0,22]
print(rows)
```

</details>
