"""Offline model of the AUTO-02 gate. No network, subprocess or secrets."""
import json,re
from decimal import Decimal
from pathlib import Path
TASK=json.loads((Path(__file__).parent/'contracts/task.example.json').read_text())
S=TASK['scope_json']
H='d'*40
PATH='app/prj001/test/auto_cases/reservation_test.rb'
CHECKS={'sqlite','postgres','new_test'}
def sample():
    return dict(active=True,base=TASK['base_sha'],spec=TASK['spec_blob_sha'],epoch=1,
        diff=[('A',PATH,'100644')],head=H,verified=H,tree='e'*40,review_tree='e'*40,
        ci={k:'success' for k in sorted(CHECKS)},executed=1,assertions=1,skips=0,
        outcome='REVIEWED',findings=[],pending=False,cost='0.3',reserve='0.4',
        fixes=[],history=[],category=None,signature=None)
def decide(x):
    if x['epoch']!=1:return 'IGNORE_STALE'
    if len(x['diff'])!=1:return 'BLOCKED'
    ddl=False
    for op,path,mode in x['diff']:
        if op!='A' or mode!='100644':return 'BLOCKED'
        if re.fullmatch(r'(?:app/prj001/)?db/migrate/[a-z0-9_]+\.rb',path):
            ddl=True
        elif not re.fullmatch(r'app/prj001/test/auto_cases/[a-z0-9_]+_test\.rb',path):return 'BLOCKED'
    if not x['active'] or x['spec']!=TASK['spec_blob_sha'] or x['base']!=TASK['base_sha']:return 'WAIT_APPROVAL'
    if ddl or x['pending']:return 'WAIT_DECISION'
    if x['head']!=x['verified'] or x['tree']!=x['review_tree']:return 'WAIT_EVIDENCE'
    if not re.fullmatch('[a-f0-9]{40}',x['head']) or not re.fullmatch('[a-f0-9]{40}',x['tree']):return 'BLOCKED'
    if x['outcome']!='REVIEWED' or not CHECKS.issubset(x['ci']):return 'BLOCKED'
    if any(v not in ('success','failure') for v in x['ci'].values()):return 'BLOCKED'
    major=False
    for severity,status in x['findings']:
        if severity not in ('CRITICAL','MAJOR','MINOR'):return 'BLOCKED'
        if status in ('DISPUTED','ESCALATED','WONT_FIX'):return 'WAIT_DECISION'
        if status not in ('RESOLVED','OPEN'):return 'BLOCKED'
        major |= severity!='MINOR' and status=='OPEN'
    failed='failure' in x['ci'].values()
    if not failed and (x['executed']<1 or x['assertions']<1 or x['skips']!=0):return 'BLOCKED'
    kind=x['category'] if failed else ('review' if major else None)
    if failed and kind not in ('compile','test'):return 'BLOCKED'
    if kind:
        if not x['signature']:return 'BLOCKED'
        if x['signature'] in x['history'] or len(x['fixes'])>=S['max_fixes'] or x['fixes'].count(kind)>=S['by_kind'][kind]:return 'WAIT_DECISION'
    if x['cost'] is None or x['reserve'] is None:return 'PAUSED'
    costs=[Decimal(str(x[k])) for k in ('cost','reserve')]
    if any(not c.is_finite() or c<0 for c in costs):return 'BLOCKED'
    if sum(costs)>Decimal(str(S['budget_usd'])):return 'PAUSED'
    return 'RETRY_WAIT' if kind else 'WAIT_MERGE'
def gate(x):
    try:return decide(x)
    except (KeyError,ValueError,TypeError,ArithmeticError):return 'BLOCKED'
if __name__=='__main__':
    rows=[]
    def check(name,expected,**changes):
        actual=gate(dict(sample(),**changes))
        rows.append(dict(case=name,expected=expected,actual=actual))
        if actual!=expected:raise AssertionError(rows[-1])
    check('pass','WAIT_MERGE')
    for name,d in [('delete',('D',PATH,'100644')),('escape',('A','app/prj001/test/auto_cases/../x_test.rb','100644')),('workflow',('A','.github/workflows/x.yml','100644')),('symlink',('A',PATH,'120000')),('modify',('M',PATH,'100644'))]:check(name,'BLOCKED',diff=[d])
    ddl=('A','db/migrate/123_add.rb','100644')
    check('ddl','WAIT_DECISION',diff=[ddl])
    check('ddl_and_delete','BLOCKED',diff=[ddl,('D',PATH,'100644')])
    check('multiple files','BLOCKED',diff=[('A',PATH,'100644'),('A',PATH.replace('reservation','other'),'100644')])
    for k,v in dict(active=False,spec='x',base='x').items():check(k,'WAIT_APPROVAL',**{k:v})
    check('old worker','IGNORE_STALE',epoch=0)
    check('late CI','WAIT_EVIDENCE',verified='0'*40)
    check('other review tree','WAIT_EVIDENCE',review_tree='f'*40)
    for k,v in dict(executed=0,assertions=0,skips=1,outcome='INCOMPLETE',ci={'sqlite':'success'}).items():check(k,'BLOCKED',**{k:v})
    check('disputed','WAIT_DECISION',findings=[('MAJOR','DISPUTED')])
    check('minor','WAIT_MERGE',findings=[('MINOR','OPEN')])
    check('major','RETRY_WAIT',findings=[('MAJOR','OPEN')],signature='review1')
    check('pending','WAIT_DECISION',pending=True)
    check('unsettled','PAUSED',cost=None)
    check('over budget','PAUSED',cost='1.7')
    bad=dict(ci=dict(sample()['ci'],sqlite='failure'),signature='A',category='test')
    check('test failure','RETRY_WAIT',**bad)
    check('A B A','WAIT_DECISION',history=['A','B'],**bad)
    check('category exhausted','WAIT_DECISION',fixes=['test','test'],**bad)
    check('overall exhausted','WAIT_DECISION',fixes=['compile','review','review'],**bad)
    check('recovered','WAIT_MERGE',history=['A'],fixes=['test'],head='a'*40,verified='a'*40,tree='b'*40,review_tree='b'*40)
    print(json.dumps(dict(passed=len(rows),cases=rows),indent=2))
