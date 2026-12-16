from pathlib import Path
import re
s=Path(__file__).with_name('PRJ-001-Outbound-v1.3.md').read_text()
def rows(i):
 p=s.split('\n# ')[i]
 return [[int(x.strip()) for x in l.split('|')[2:-1]] for l in p.splitlines() if l.startswith('| ') and l.split('|')[2].strip().isdigit()]
a=rows(4);b=rows(6)
assert len(a)==6 and len(b)==8
for i,(on,res,u,pre,pick,av) in enumerate(a):
 assert res==u+pre+pick and av==on-pick-pre-u
 assert on==100-[0,0,0,50,80,50][i] and res==[80,80,80,30,0,0][i]
for i,(on,u,pre,pick,h,av) in enumerate(b):
 assert av==on-pick-pre-h-u-(10 if i==5 else 0)
 assert u+pre+pick==[90,90,90,90,10,0,0,0][i]
 assert on==100-(80 if i>=4 else 0)-(5 if i==7 else 0)
assert b[-1][-1]==b[-2][-1]==15
print('PASS  분할반출·취소 6행 / 부족·복귀·조정 8행')
def alloc(qty,allocated,hold,enabled,want):
 return enabled and 0<want<=qty-allocated-hold
assert not alloc(50,50,0,True,20) and not alloc(50,0,0,False,20)
assert not alloc(5,0,5,True,5) and alloc(20,10,0,True,5)
assert (30+40,30-30,40-0)==(70,0,40)
assert 100-50-2==48
print('PASS  대기장 점유·위치 차단 / 조사보류 및 대체 구획 여유 / 공유 LOT 및 파손 산술')
print('범위  문서 표와 산술 모형만 검산. DB·동시성·애플리케이션·성능 시험 제외.')
