---
project: PRJ-001
id: REF-004
status: study
updated: 2026-12-18
---
# REF-004 · 현재고와 재고수불원장 심층 비교

[위키 비교](../wiki/아키텍처/ERPNext비교.md) · [재고수불원장](../wiki/데이터모델/재고수불원장.md) · [EX-007 행 추적](PRJ-001-EX-007-Row-Trace.md) · [REF-003](PRJ-001-REF-003-result.md) · [A7 통합 결정](../30-decisions/ADR-INV-003-A7-v2.6.md)

**A7 V2.6의 통합 수량 원장과 현재고를 유지할 것을 권고한다.** STEP 19와 20은 원장 14행과 보유량 10개가 동일하지만 가용량은 5개에서 10개로 변했다. 보류 해제는 원장 밖에서 기록되기 때문이다. 복구 기준에 사건·보류·구획 정보도 포함해야 한다.

검토 대상은 ERPNext version-15 cd8b39d와 PRJ-001 main 5a64929다. ERPNext는 코드 경로를 확인했다. PRJ-001은 Rails 코드와 SQLite DDL을 읽고 EX-007 문서의 수량을 별도 SQLite에서 재구성했다. 양쪽 앱을 실행한 성능 비교는 포함하지 않는다.

## 1. 현재고와 원장의 역할

| 질문 | ERPNext | PRJ-001 |
|---|---|---|
| 현재 얼마인가? | Bin.actual_qty는 상품·창고별 잔량 | STOCK_SLICE.on_hand_qty는 창고·화주·상품·위치·LOT·상태별 잔량 |
| 한 번에 얼마가 변했나? | Stock Ledger Entry(SLE).actual_qty | STOCK_LEDGER.on_hand_delta |
| 처리 직후 잔량은? | SLE.qty_after_transaction | 기준 잔량과 증감으로 계산. 원장에 매번 잔량을 저장하지 않는다. |
| 주문에 확보한 수량은? | Stock Reservation Entry와 Bin의 예약 관련 필드 | STOCK_COMMITMENT.open_qty, STOCK_SLICE.allocated_qty, STOCK_AVAIL_CTRL.unalloc_reserved_qty |
| 증감 근거는? | voucher_type, voucher_no, voucher_detail_no | WORK_EVENT → (event_id, leg_no)와 slice_id·commitment_id |
| 금액은? | valuation_rate, stock_value, stock_value_difference 등 | 검토한 수량 원장에는 원가·회계 금액이 없다. |

ERPNext의 두 actual_qty는 이름이 같아도 의미가 다르다. Bin 잔량과 비교할 때는 취소와 소급 재계산을 반영한 해당 창고의 최신 유효 잔량을 사용한다. PRJ-001은 동일한 집계 범위로 구획을 먼저 합친다. 두 시스템의 화주·창고·인수 범위와 단위를 맞춰야 한다.

## 2. 저장 순서와 트랜잭션

### ERPNext

[make_sl_entries](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/stock_ledger.py#L126-L188)는 취소 여부와 후속 수불 존재를 확인하고 make_entry로 SLE를 제출한다. 재고상품은 Bin을 찾거나 만든 뒤 repost_current_voucher와 update_bin_qty를 호출한다. [Bin 갱신](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/bin/bin.py#L258-L319)은 현재 전표 처리에서 갱신된 수량을 사용하고, 후속 수불이 있거나 취소인 경우 취소되지 않은 SLE를 posting_datetime, creation 내림차순으로 찾아 첫 qty_after_transaction을 읽는다. 호출 순서만으로 요청 전체의 커밋 경계는 확정하지 않았다.

### PRJ-001

```mermaid
flowchart TD
  A["명령 시작 · 권한 확인"] --> B{"접수 키 존재?"}
  B -->|예| C["재실행 권한·요청 내용 확인 후 기존 결과 반환"]
  B -->|아니요| D["명령 등록 · 업무일 개방 확인"]
  D --> E["계획 실행 · 대상 잠금과 검증"]
  E --> F["업무사건 생성"]
  F --> G["실물 이동 시 원장 행 기록"]
  G --> H["구획별 조건부 현재고 갱신"]
  H --> I["수량 검산 · 결과와 성공 감사 저장"]
  I --> J["트랜잭션 종료"]
```

[execute](https://github.com/smg10djr/PRJ-001/blob/5a649293ec14ed260a3c496a5ba82cae0ce7596e/app/prj001/lib/business_engine.rb#L252-L278)는 ActiveRecord 트랜잭션으로 명령을 처리한다. [post](https://github.com/smg10djr/PRJ-001/blob/5a649293ec14ed260a3c496a5ba82cae0ce7596e/app/prj001/lib/business_engine.rb#L439-L460)는 이동의 각 행마다 원장 기록 후 기존 보유량을 조건으로 현재고를 수정한다. 갱신 건수가 1이 아니면 STALE_BALANCE로 거절한다. [verify](https://github.com/smg10djr/PRJ-001/blob/5a649293ec14ed260a3c496a5ba82cae0ce7596e/app/prj001/lib/business_engine.rb#L564-L581)는 해당 경로에서 원장 합과 보유량, 이동 합계 0 등을 검사한다. 예외가 트랜잭션 밖으로 전파되면 해당 명령 전체가 롤백된다. 예약·보류·출하에는 별도 검증 분기가 있다. [출하 코드](https://github.com/smg10djr/PRJ-001/blob/5a649293ec14ed260a3c496a5ba82cae0ce7596e/app/prj001/lib/shipping.rb) · [보류 코드](https://github.com/smg10djr/PRJ-001/blob/5a649293ec14ed260a3c496a5ba82cae0ce7596e/app/prj001/lib/restrictions.rb)

## 3. 원장 14행을 읽는 방법

[SQLite DDL](https://github.com/smg10djr/PRJ-001/blob/5a649293ec14ed260a3c496a5ba82cae0ce7596e/app/prj001/db/01_schema.sql#L67-L100)에서 두 증감은 독립적이다. 실물 변화 11행과 확보 변화 9행 중 6행에 두 값이 모두 있어 물리 행은 11 + 9 − 6 = 14행이다. V_STOCK_LEDGER와 V_STOCK_COMMITMENT_TXN을 단순 합산하면 중복이 생긴다.

| STEP | 사건 | 구획 | 실물 증감 | 확보 증감 | 의미 |
|---|---:|---|---:|---:|---|
| 10 | 1027 | 미지정 | 0 | +80 | 미할당 예약 |
| 11 | 1030 | 미지정 | 0 | −80 | 미할당 잔량 소진 |
| 11 | 1030 | 보관장 | 0 | +80 | 지정 구획 할당 |
| 13 | 1036 | 보관장 | −50 | −50 | 피킹 출발 |
| 13 | 1036 | 출고장 | +50 | +50 | 피킹 도착 |
| 15 | 1041 | 출고장 | −30 | −30 | 출하 확정 |
| 16 | 1045 | 보관장 | 원장 없음 | 원장 없음 | 보류 사건 +5 |
| 20 | 1054 | 보관장 | 원장 없음 | 원장 없음 | 해제 사건 −5 |

피킹 50개는 창고 전체에서 보유량과 확보량 모두 변하지 않는다. 출하가 확정돼야 총보유가 줄어든다. 예약과 할당을 각각 가용에서 차감하면 80개를 두 번 빼게 된다.

## 4. 무엇을 복구할 수 있는가?

| 복원 대상 | 필수 근거 | 한계 |
|---|---|---|
| 구획별 보유량 | 기초 + slice_id별 on_hand_delta 합 | 구획 마스터가 없으면 상품·화주·위치로 해석할 수 없다. |
| 확보별 잔량 | 기초 + commitment_id별 commitment_delta 합 | 주문 상세·단계 복구에는 확보 원본이 필요하다. |
| 구획 할당량 | 구획이 지정된 확보 증감 누계 | 미할당 예약은 slice_id가 NULL이다. 화주별 분류에 확보 정보가 필요하다. |
| 가용량 | 위치 유형·상태·활성 보류·피킹 부족·미할당 예약을 함께 반영 | 단순 보류와 구획 전체 차단을 구분해야 한다. |
| 원가와 회계 | 원가 근거, 평가 방식, 시점, 통화와 전표 연결 | 수량 원장으로 유일하게 결정할 수 없다. |

다음 SQL은 기초가 0이고 전체 이력이 남아 있는 구획을 점검한다. 행이 없으면 비교한 수량이 일치한다. 운영 복구 시에는 동일한 읽기 기준시점을 고정하고, 이력을 잘랐다면 검증된 기준 잔량에 이후 증감만 더한다.

```sql
WITH movement AS (
  SELECT slice_id, SUM(on_hand_delta) AS hand, SUM(commitment_delta) AS allocated
  FROM stock_ledger
  WHERE slice_id IS NOT NULL
  GROUP BY slice_id
)
SELECT s.slice_id, s.on_hand_qty, COALESCE(m.hand,0) AS rebuilt_hand,
       s.allocated_qty, COALESCE(m.allocated,0) AS rebuilt_allocated
FROM stock_slice s LEFT JOIN movement m ON m.slice_id = s.slice_id
WHERE s.on_hand_qty <> COALESCE(m.hand,0)
   OR s.allocated_qty <> COALESCE(m.allocated,0);
```

별도로 미할당 확보, 고아 원장, 누락 사건과 전표를 검사한다. 원장과 현재고가 함께 누락되면 위 쿼리만으로는 발견할 수 없다. SQLite 소수 수량은 운영 검산 시 프로젝트의 소수 3자리 규칙을 적용한다.

## 5. EX-007 검증 결과

STEP 00은 문서의 초기값 0을 사용했다. STEP 01~20은 각 단계 INSERT에서 사건과 원장 증감을 읽고 커밋 후 요약과 대조했다. 위치 순서는 입고장 / 보관장 / 출고장, 확보 순서는 미할당 / 할당 / 피킹이다. 보류는 보관장 2에 일반 보류만 있는 이 사례에서 사건 증감을 누계했다.

| STEP | 보유 | 구획 할당 | 확보 잔량 | 보류 | 가용 |
|---|---|---|---|---:|---:|
| 00 | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 | 0 |
| 01 | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 | 0 |
| 02 | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 | 0 |
| 03 | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 | 0 |
| 04 | 90 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 | 0 |
| 05 | 90 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 | 0 |
| 06 | 90 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 | 0 |
| 07 | 30 / 60 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 | 60 |
| 08 | 0 / 90 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 | 90 |
| 09 | 0 / 90 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 | 90 |
| 10 | 0 / 90 / 0 | 0 / 0 / 0 | 80 / 0 / 0 | 0 | 10 |
| 11 | 0 / 90 / 0 | 0 / 80 / 0 | 0 / 80 / 0 | 0 | 10 |
| 12 | 0 / 90 / 0 | 0 / 80 / 0 | 0 / 80 / 0 | 0 | 10 |
| 13 | 0 / 40 / 50 | 0 / 30 / 50 | 0 / 30 / 50 | 0 | 10 |
| 14 | 0 / 40 / 50 | 0 / 30 / 50 | 0 / 30 / 50 | 0 | 10 |
| 15 | 0 / 40 / 20 | 0 / 30 / 20 | 0 / 30 / 20 | 0 | 10 |
| 16 | 0 / 40 / 20 | 0 / 30 / 20 | 0 / 30 / 20 | 5 | 5 |
| 17 | 0 / 10 / 50 | 0 / 0 / 50 | 0 / 0 / 50 | 5 | 5 |
| 18 | 0 / 10 / 50 | 0 / 0 / 50 | 0 / 0 / 50 | 5 | 5 |
| 19 | 0 / 10 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 5 | 5 |
| 20 | 0 / 10 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 | 10 |

- **T01** · 11개 사건과 14개 원장 행을 추출했다. 초기 시점 포함 21 × 10개 수량 비교가 모두 일치했다. 같은 문서의 서로 다른 표기를 검산한 결과다.
- **T02** · 보류 사건을 빼면 STEP 16~19의 가용량이 각각 5개 과대 계산된다. 최종 상태만 보면 발견되지 않는다.
- **T03** · 임시 복사본에서 피킹 1036의 도착만 제거하면 최종 보유는 [0, 10, −50]이다. 양쪽을 모두 제거하면 [0, 60, −50]으로 전체 합은 여전히 10이다. 창고 합계만 확인하면 누락을 놓친다.
- **T04** · 두 삭제를 각각 롤백하고 [0, 10, 0] 복귀를 확인했다. 이는 시험용 SQLite 테이블의 롤백이며 Rails 장애 복구 시험은 아니다.

## 6. 취소·소급·평가를 ERP와 연결하는 방법

[ERPNext 취소 처리](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/stock_ledger.py#L141-L171)는 기존 전표의 [활성 행에 취소 표시](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/stock_ledger.py#L289-L296)를 하고 수량 부호를 뒤집는 경로를 갖는다. [재평가 작업](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/repost_item_valuation/repost_item_valuation.py#L563-L594)은 후속 수불과 회계 전표를 다시 처리한다. [평가 분기](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/stock_ledger.py#L1424-L1458)에는 이동평균과 [FIFO·LIFO](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/stock_ledger.py#L2261-L2264) 경로가 있다.

PRJ-001에는 effective_date, posted_at과 REVERSE의 original_event_id 제약, [반출 취소·피킹 반납](https://github.com/smg10djr/PRJ-001/blob/5a649293ec14ed260a3c496a5ba82cae0ce7596e/app/prj001/lib/outbound_changes.rb)이 있다. 이것만으로 모든 전표의 역분개·후속 원가 재계산이 구현됐다고 볼 수 없다. 마감일 개방 확인과 과거 시점 재산정은 구별한다.

**권고** · 수량 사건을 유지하고 평가 결과를 사건·원장 행과 연결한다. 10개씩 100원, 200원에 입고하고 10개 출하하면 잔량은 모두 10개다. FIFO의 기말 금액은 2,000원, 이동평균은 1,500원이다. 금액을 복구하려면 입고 원가와 평가 규칙이 필요하다. 단순 예약에는 수량 확보만 남기고, 소유권 이전과 단순 위치 이동의 회계 처리 여부는 별도 정책으로 확정한다. 소급 시 유효일·기록시각·동률 순서와 재평가 완료 범위를 기록한다. 같은 날의 사건 순서를 ID만으로 단정하지 않는다.

## 7. 500만 현재고·100만 원장 조회 실험

SQLite 3.55.0, /tmp 메모리 파일시스템, 단일 연결, 정수 수량, 축소 테이블 두 개로 측정했다. 1회 예열 후 5회 중앙값이다. 1번 구획은 10만 행을 연속 배치했고 나머지 90만 구획은 한 행씩, 나머지 현재고는 0이다. 원장은 모두 +1이다.

| 읽기 작업 | 결과 | 중앙값 |
|---|---:|---:|
| 현재고 PK 조회 | 100,000 | 0.00443 ms |
| 이력 1행 구획 합산 | 1 | 0.00436 ms |
| 이력 10만 행 구획 합산 | 100,000 | 8.32 ms |
| 원장 100만 행 단순 합 | 1,000,000 | 37.87 ms |
| 구획별 집계와 500만 현재고 대조 | 불일치 0 | 1,654.59 ms |

구획별 합산 두 쿼리는 같은 (slice_id, event_id) 인덱스를 사용했다. 이력이 집중되면 읽을 행 수가 커진다. 전체 대조는 원장 인덱스 순회, 구획별 집계 결과 생성, 현재고 전체 순회를 거쳤다. 위 수치는 일 100만 건 쓰기 처리량이나 PostgreSQL 운영 응답시간을 입증하지 않는다.

**우선순위** · [현재 검증 경로](../wiki/아키텍처/시나리오엔진.md)의 구획별 누적 SUM을 실제 PostgreSQL에서 먼저 계측한다. 같은 구획에 이력이 쌓이는 경우와 여러 구획에 고르게 분산된 경우를 나누고, 동시 요청의 대기시간과 p95·p99를 함께 측정한다. 실시간 사건 검증, 변경 구획 대조, 전체 대조의 누락 탐지 능력을 비교한 뒤 검산 범위를 결정한다. 기존 검증을 생략하거나 인덱스를 추가하는 변경은 하지 않았다.

## 8. 검증 기록과 후속 과제

[운영지침](../wiki/운영지침.md)을 확인하고 결과서·지식 지도·ERPNext 비교·재고수불원장·재고관리·변경 기록·작업 일지를 갱신했다. 구현과 DDL은 유지했다. 다음 REF-005에서는 입고 100개 중 합격 90개와 미인수 10개가 각 시스템의 수불로 기록되는 시점을 대조한다.

<details>
<summary>EX-007 SQLite 재현 코드</summary>

아래 코드를 check004.py로 저장하고 저장소 루트에서 `python check004.py docs/50-results/PRJ-001-EX-007-Row-Trace.md`를 실행한다. 시험 명령은 `python /tmp/check004.py /tmp/trace004.md`였다. 입력은 [고정 커밋의 행 추적 문서](https://github.com/smg10djr/PRJ-001/blob/5a649293ec14ed260a3c496a5ba82cae0ce7596e/docs/50-results/PRJ-001-EX-007-Row-Trace.md)다. 이 자료의 정수 수량과 단계 형식에 맞춘 검사다.

```python
import re, sqlite3, sys
from pathlib import Path
t=Path(sys.argv[1]).read_text(encoding='utf-8')
steps=re.split(r'^### STEP \d\d ',t.split('<a name="ex007-final">')[0],flags=re.M)[1:]
assert len(steps)==21
db=sqlite3.connect(':memory:')
q=db.execute
q('create table leg(e int,k int,s int,c int,h int,a int,primary key(e,k))')
events=set()
bad=[]
hold=0
def totals(col,qty,ids):
    return [q(f'select coalesce(sum({qty}),0) from leg where {col}=?',(i,)).fetchone()[0] for i in ids]
for n,step in enumerate(steps):
    for line in step.splitlines():
        if '| INSERT | [' not in line: continue
        def val(key):
            m=re.search(r'\b'+key+r'[= ](-?\d+)',line)
            return int(m[1]) if m else None
        if '[WORK_EVENT ' in line:
            events.add(val('event_id'))
            hold+=val('hold_qty_delta') or 0
        if '[STOCK_LEDGER ' in line:
            row=[val(i) for i in 'event_id leg_no slice_id commitment_id on_hand_delta commitment_delta'.split()]
            assert row[0] in events
            q('insert into leg values(?,?,?,?,?,?)',row)
    h=totals('s','h',[1,2,3])
    a=totals('s','a',[1,2,3])
    c=totals('c','a',[1028,1031,1037])
    # EX-007 only: slice 2 is storage, one ordinary hold on slice 2.
    raw=h[1]-a[1]-c[0]
    actual=h+a+c+[raw-hold]
    if n:
        summary=next(l for l in step.splitlines() if l.startswith('**커밋 후**'))
        want=list(map(int,re.findall(r'-?\d+',summary.split(' · 검수')[0])))
        want.append(int(re.search(r'가용 (\d+)',summary)[1]))
    else:
        want=[0]*10
    assert actual==want,(n,actual,want)
    if raw!=want[-1]: bad.append(n)
    print(n,*actual,hold)
assert bad==[16,17,18,19] and len(events)==11
assert q('select count(*),sum(h<>0),sum(a<>0),sum(h<>0 and a<>0) from leg').fetchone()==(14,11,9,6)
assert q('select sum(h) from leg where e=1036').fetchone()==(0,)
db.commit()
for sql,want in [('delete from leg where e=1036 and k=2',[0,10,-50]),
                 ('delete from leg where e=1036',[0,60,-50])]:
    db.execute(sql)
    assert totals('s','h',[1,2,3])==want
    db.rollback()
assert totals('s','h',[1,2,3])==[0,10,0]
print('PASS',sqlite3.sqlite_version)
```

</details>

<details>
<summary>축소 테이블 조회 실험 코드</summary>

`python /tmp/perf004.py`로 실행했다. 임시 디렉터리에 시험 DB를 만들고 종료 시 정리한다.

```python
import sqlite3, statistics, time, tempfile
with tempfile.TemporaryDirectory() as d:
    db = sqlite3.connect(d + '/read.db')
    db.executescript("""
    CREATE TABLE bal(slice_id INTEGER PRIMARY KEY, qty INTEGER);
    CREATE TABLE leg(event_id INTEGER, leg_no INTEGER, slice_id INTEGER,
      delta INTEGER, PRIMARY KEY(event_id,leg_no));
    WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<5000000)
    INSERT INTO bal SELECT i,CASE WHEN i=1 THEN 100000 WHEN i<=900001 THEN 1 ELSE 0 END FROM n;
    INSERT INTO leg SELECT slice_id,1,CASE WHEN slice_id<=100000 THEN 1 ELSE slice_id-99999 END,1
      FROM bal WHERE slice_id<=1000000;
    CREATE INDEX ix ON leg(slice_id,event_id);
    ANALYZE;
    """)
    for label,sql,want in [
        ('pk','select qty from bal where slice_id=1',100000),
        ('one','select sum(delta) from leg where slice_id=2',1),
        ('hot','select sum(delta) from leg where slice_id=1',100000),
        ('all','select sum(delta) from leg',1000000),
        ('reconcile','''with x as (select slice_id,sum(delta) q from leg group by slice_id)
        select count(*) from bal left join x using(slice_id) where qty<>coalesce(q,0)''',0)]:
        print(label,db.execute('explain query plan '+sql).fetchall())
        times=[]
        for i in range(6):
            start=time.perf_counter_ns()
            assert db.execute(sql).fetchone()[0]==want
            times.append((time.perf_counter_ns()-start)/1e6)
        print(label,round(statistics.median(times[1:]),5),'ms')
    db.close()
```

</details>
