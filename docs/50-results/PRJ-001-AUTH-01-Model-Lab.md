---
status: review
date: 2026-12-17
---
# AUTH-01 권한 모형 검증 기록

[설계 검토](../25-model/PRJ-001-AUTH-01-Model.md) · main 2ab2278 · ADR-DEV-012 검토안 · AUTH-01a~c, AUTH-02a~d 중 일부 조건을 축소 실험했다.

변경 문서 4개는 AUTH-01-Model, 이 결과서, 00-Start, PRJ-001-Work-Log다. 운영 및 프로젝트 DB의 DML은 예상·실제 모두 0건이다. 메모리 DB에서는 사용자 4명과 권한 부여 7건을 준비하고 회수·재부여 및 감사 행 생성을 시험했다.

## 실행 결과

Python 3.12.16, SQLite 3.55.0 단일 연결. D01~D22 총 22개 단언 통과. D20과 D21은 불완전한 검사가 잘못 허용하는 조건을 재현하므로 True가 예상값이다. 각 단언의 마지막 인수가 사전 기대값이고 출력이 실제값이다.

|ID|검증 대상|기대와 실제|
|---|---|---|
|D01~03, D20|정확한 범위와 역할, 분리 조인의 반례|정상 11, 교차와 역할 불일치 없음, 분리 조인에서 오허용|
|D04~07|시작 경계와 중복 키|29 거절, 30 허용, 미회수 중복·동일 계정 거절|
|D08~10|자가 승인과 타인 승인, 회수 전 실행권|자가 거절, 타인 승인과 실행권 확인 성공|
|D11~13, D21|권한 회수와 재부여|회수일 거절, 새 부여 23, 기존 13 근거 거절, 역할만 보면 허용|
|D14~17|명령 최초 성공자와 재조회 권한|동일인 허용, 같은 역할 타인 거절, 중복 최초 성공 거절, 정지 후 거절|
|D18~19, D22|롤백, FK, 중복 승인|감사 0행, FK 오류 없음, 두 번째 승인 행 차단|

## 한계와 후속 시험

u, g, a는 후보 테이블의 일부 열만 재현한다. 역할은 시험별 단일 권한을 대표한다. 시간 경계 검사를 위해 미래 시각을 넣었다. 모형은 승인 여부 판정만 하며 재고를 소비하지 않는다. D14~17은 주체 검사만 다룬다. D18은 감사 행만 롤백한다. 기존 데이터의 무결성이나 실제 구현 통과로 해석하지 않는다.

Rails 인증, 다중 역할 정책, 실제 명령 해시, 전표·원장 동시 롤백, SQLite 다중 연결, PostgreSQL 경합, 500만 구획 실행계획은 미실행이다. 기존 앱 변경이 없어 ruby bin/check.rb를 실행하지 않았다. 다음 작업은 승인 효력과 감사 근거 보존 방침 확정 후 실제 서비스 인수 시험을 설계하는 것이다.

## 재현 방법

아래 블록을 Python 3 표준 입력으로 실행한다. 사용 명령은 python3 - 이며 최적화 옵션 없이 실행한다.

```python
import sqlite3
db = sqlite3.connect(":memory:", isolation_level=None)
q = db.execute
db.executescript("""
PRAGMA foreign_keys=ON;
CREATE TABLE u(id INTEGER PRIMARY KEY, issuer TEXT NOT NULL, sub TEXT NOT NULL,
 active INTEGER NOT NULL CHECK(active IN (0,1)), UNIQUE(issuer,sub));
CREATE TABLE g(id INTEGER PRIMARY KEY, uid INTEGER NOT NULL REFERENCES u,
 w INTEGER NOT NULL, o INTEGER NOT NULL, role TEXT NOT NULL,
 start INTEGER NOT NULL, stop INTEGER CHECK(stop>=start));
CREATE UNIQUE INDEX live ON g(uid,w,o,role) WHERE stop IS NULL;
CREATE TABLE a(id INTEGER PRIMARY KEY, kind TEXT NOT NULL, actor INTEGER NOT NULL REFERENCES u,
 gid INTEGER REFERENCES g, ev INTEGER, cmd INTEGER,
 CHECK(kind!='APPROVE' OR (gid IS NOT NULL AND ev IS NOT NULL)),
 CHECK(kind!='FIRST' OR cmd IS NOT NULL));
CREATE UNIQUE INDEX approval ON a(ev) WHERE kind='APPROVE';
CREATE UNIQUE INDEX first_cmd ON a(cmd) WHERE kind='FIRST';
INSERT INTO u VALUES (1,'W','a',1),(2,'W','b',1),(3,'W','c',1),(4,'W','d',1);
INSERT INTO g VALUES (11,1,1,10,'IN',1,NULL),(12,1,2,20,'READ',1,NULL),
 (13,2,1,10,'APP',1,NULL),(14,3,1,10,'EXEC',1,NULL),(15,4,1,10,'EXEC',1,NULL),
 (16,1,1,10,'APP',1,NULL),(17,1,1,10,'READ',30,NULL);
""")
def check(label, actual, expected):
    assert actual == expected, (label,actual,expected)
    print(label, actual)
def blocked(sql):
    try: q(sql)
    except sqlite3.IntegrityError: return True
    return False
def grant(uid,w,o,role,t):
    r=q("""SELECT g.id FROM g JOIN u ON u.id=g.uid
     WHERE u.active=1 AND g.uid=? AND g.w=? AND g.o=? AND g.role=?
       AND start<=? AND (stop IS NULL OR ?<stop)""",(uid,w,o,role,t,t)).fetchone()
    return r[0] if r else None
def consume(actor,t):
    mgr,orig=q("SELECT actor,gid FROM a WHERE kind='APPROVE' AND ev=501").fetchone()
    return actor!=mgr and grant(mgr,1,10,'APP',t)==orig and bool(grant(actor,1,10,'EXEC',t))
def replay(actor,t):
    return bool(grant(actor,1,10,'EXEC',t)) and bool(q(
     "SELECT 1 FROM a WHERE kind='FIRST' AND cmd=701 AND actor=?",(actor,)).fetchone())
check('D01',grant(1,1,10,'IN',10),11)
check('D02',grant(1,1,20,'IN',10),None)
check('D03',grant(1,2,20,'IN',10),None)
check('D04',grant(1,1,10,'READ',29),None)
check('D05',grant(1,1,10,'READ',30),17)
check('D06',blocked("INSERT INTO g VALUES(18,1,1,10,'IN',2,NULL)"),True)
check('D07',blocked("INSERT INTO u VALUES(5,'W','a',1)"),True)
# Registered counter = 1
def approve(uid):
    gid=grant(uid,1,10,'APP',10)
    if uid==1 or not gid: return False
    q("INSERT INTO a VALUES(1,'APPROVE',?,?,501,NULL)",(uid,gid))
    return True
check('D08',approve(1),False)
check('D09',approve(2),True)
check('D10',consume(3,19),True)
q("UPDATE g SET stop=20 WHERE id=13")
check('D11',consume(3,20),False)
q("INSERT INTO g VALUES(23,2,1,10,'APP',21,NULL)")
check('D12',grant(2,1,10,'APP',21),23)
check('D13',consume(3,21),False)
q("INSERT INTO a VALUES(2,'FIRST',3,14,NULL,701)")
check('D14',replay(3,22),True)
check('D15',replay(4,22),False)
check('D16',blocked("INSERT INTO a VALUES(3,'FIRST',4,15,NULL,701)"),True)
q("UPDATE u SET active=0 WHERE id=3")
check('D17',replay(3,23),False)
q('BEGIN')
q("INSERT INTO a VALUES(4,'FIRST',4,15,NULL,702)")
q('ROLLBACK')
check('D18',q("SELECT count(*) FROM a WHERE cmd=702").fetchone()[0],0)
check('D19',q("PRAGMA foreign_key_check").fetchall(),[])
check('D20',bool(q("""SELECT 1 FROM g x JOIN g y ON y.uid=x.uid
 WHERE x.uid=1 AND x.w=1 AND x.role='IN' AND y.o=20
 AND x.stop IS NULL AND y.stop IS NULL AND x.start<=10 AND y.start<=10""").fetchone()),True)
check('D21',bool(grant(2,1,10,'APP',21) and grant(4,1,10,'EXEC',21)),True)
check('D22',blocked("INSERT INTO a VALUES(9,'APPROVE',2,23,501,NULL)"),True)
print(sqlite3.sqlite_version)
```

## 실제 출력

```text
D01 11
D02 None
D03 None
D04 None
D05 17
D06 True
D07 True
D08 False
D09 True
D10 True
D11 False
D12 23
D13 False
D14 True
D15 False
D16 True
D17 False
D18 0
D19 []
D20 True
D21 True
D22 True
3.55.0
```
