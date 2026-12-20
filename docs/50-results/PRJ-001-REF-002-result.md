---
status: study
updated: 2026-12-18
---
# REF-002 · ERPNext 재고 관계 추출 결과

[논리 ERD](../25-model/REF-002/PRJ-001-REF-002-ERD.md) · [색인](../25-model/REF-002/catalog.md) · [위키](../wiki/아키텍처/ERPNext비교.md)

PRJ-001 main 799956b, A7 V2.6, EX-007 V2.3 기준. [ERPNext v15](https://github.com/frappe/erpnext/tree/cd8b39d3787f17594137fa5a09a24ccd09989d6a)의 정적 DocType과 [Frappe v15](https://github.com/frappe/frappe/tree/60bcacf2d515f87b31365c9c236740c1d9d938bb)의 모델·MariaDB 스키마 코드를 참조했다. Frappe는 같은 계열의 별도 소스 참조이며 두 커밋을 설치해 호환성을 시험하지 않았다.

| 검증 | 기대 | 결과 |
|---|---|---|
| REF-002-T01 | 디렉터리 기준과 module 기준이 같은 집합 | 전체 502개 중 Stock 72개 일치. sales_bom 및 sales_bom_item 디렉터리에는 README만 존재 |
| REF-002-T02 | 관계 필드가 중복되지 않고 Table 대상과 Dynamic Link 선택 필드가 존재 | 669개 고유, Table 대상은 모두 자식, 선택 필드 누락 0 |
| REF-002-T03 | 전체 JSON 재탐색 결과와 CSV의 출발점·필드·유형·대상 집합 일치 | 669개 일치. Stock 출발 451개와 다른 모듈 출발 218개 |
| REF-002-T04 | 동일 커밋에서 반복 실행 시 동일 결과 | cmp로 두 CSV 및 색인 바이트 일치 |

소스에서 정의된 참조를 센다. 외부 문서의 동적 대상은 실제 데이터 없이는 Stock으로 확정할 수 없어 incoming에서 제외했다. Python 코드에서만 연결하는 관계와 설치 후 추가되는 필드는 별도 조사 대상이다. 실제 DB의 PK·UK·FK, DML, 동시성, 성능 및 EX-007 재생은 미실행이다.

[운영지침](../wiki/운영지침.md)과 지식 지도를 대조했다. 25-model/REF-002 아래 ERD·색인·CSV 2개, 이 결과서, 위키 지도·ERPNext비교·재고구획·변경 기록과 작업 일지를 반영했다. 앱, DDL, Action 변경은 없다. 다음 REF-003에서 화주·위치·LOT 매핑을 검토한다.

## 재현 방법

별도 임시 경로에 ERPNext를 체크아웃하고 Git HEAD를 확인한다. 아래 Python 3 코드를 ex.py로 저장해 해당 ERPNext 루트에서 `python ex.py`로 실행한다. 현재 디렉터리의 fields.csv, relations.csv, catalog.md를 생성 또는 교체하므로 빈 작업 사본을 쓴다. 실행에는 표준 라이브러리와 Git만 필요하다.

```bash
git clone --depth 1 --branch version-15 https://github.com/frappe/erpnext.git erp15
cd erp15
git fetch --depth 1 origin cd8b39d3787f17594137fa5a09a24ccd09989d6a
git checkout --detach cd8b39d3787f17594137fa5a09a24ccd09989d6a
git rev-parse HEAD
```

```python
import json,collections,pathlib,csv,subprocess
D={};P={}
for p in sorted(pathlib.Path('erpnext').glob('*/doctype/*/*.json')):
 if p.stem!=p.parent.name:continue
 d=json.loads(p.read_text())
 if d.get('doctype')!='DocType':continue
 n=d['name'];assert n not in D;D[n]=d;P[n]=str(p)
S={n for n,p in P.items() if p.startswith('erpnext/stock/')}
def refs(ns):
 for n in sorted(ns):
  for f in D[n].get('fields',[]):
   if f['fieldtype'] in ('Table','Table MultiSelect','Dynamic Link','Link'):yield n,f['fieldname'],f['fieldtype'],f.get('options',''),f.get('reqd',0)
R=list(refs(S));X=[r for r in refs(D.keys()-S) if r[3] in S]
sha=subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip()
assert sha=='cd8b39d3787f17594137fa5a09a24ccd09989d6a'
assert S=={n for n,d in D.items() if d.get('module')=='Stock'}
assert len(S)==72 and len(D)==502 and len(R)==451 and len(X)==218
assert len({(n,a) for n,a,*_ in R+X})==669
for n,a,t,b,q in R+X:
 assert b
 if t.startswith('Table'): assert D[b].get('istable')
 if t=='Dynamic Link':assert any(f['fieldname']==b for f in D[n]['fields'])
def dump(name,rows):
 with open(name,'w',newline='',encoding='utf-8') as out:
  csv.writer(out,lineterminator='\n').writerows(rows)
def kind(n):
 d=D[n]
 return 'Single' if d.get('issingle') else 'Child' if d.get('istable') else 'Document'
fields=[(n,f['fieldname'],f['fieldtype'],f.get('reqd',0),f.get('unique',0),f.get('options','') if f['fieldtype'] in ['Link','Table','Dynamic Link','Table MultiSelect'] else '') for n in sorted(S) for f in D[n]['fields']]
dump('fields.csv',[('doctype','fieldname','type','reqd','unique','target_or_selector')]+fields)
dump('relations.csv',[('scope','source','fieldname','type','target_or_selector','reqd')]+[('dynamic' if t=='Dynamic Link' else 'incoming' if n not in S else 'internal' if b in S else 'outgoing',n,a,t,b,q) for n,a,t,b,q in R+X])
with open('catalog.md','w') as o:
 print('# REF-002 · Stock DocType 72개 원본 색인\n\n[논리 ERD](PRJ-001-REF-002-ERD.md) · [필드](fields.csv) · [관계](relations.csv)\n\n이름을 누르면 고정 커밋의 정의가 열린다. 필드는 화면 배치 요소를 포함하며 L/T/D는 Link, Table, Dynamic Link의 개수다. unique는 JSON의 단일 필드 선언만 센다. Bin의 복합 제약은 별도 Python 코드에 있다.\n',file=o)
 for k in ['Document','Child','Single']:
  names=sorted(n for n in S if kind(n)==k)
  print(f'## {k} ({len(names)})\n\n| DocType | 필드 | L/T/D | autoname | unique |\n|---|---:|---|---|---|',file=o)
  for n in names:
   d=D[n];counts='/'.join(str(sum(i==n and t==typ for i,a,t,b,q in R)) for typ in ['Link','Table','Dynamic Link'])
   u=', '.join(f['fieldname'] for f in d['fields'] if f.get('unique')) or '—'
   print(f"| [{n}](https://github.com/frappe/erpnext/blob/{sha}/{P[n]}) | {len(d['fields'])} | {counts} | {d.get('autoname') or '—'} | {u} |",file=o)
  print(file=o)
print(collections.Counter(kind(n) for n in S),len(fields),len(set(i[0] for i in X)))
```
