"""V1.4 reduced relational and quantity contract tests (SQLite, not Oracle)."""
import sqlite3
from collections import defaultdict

c = sqlite3.connect(':memory:')
c.execute('PRAGMA foreign_keys=ON')
c.executescript('''
CREATE TABLE orders(id TEXT PRIMARY KEY NOT NULL);
CREATE TABLE lines(id TEXT PRIMARY KEY NOT NULL, oid TEXT NOT NULL REFERENCES orders(id), UNIQUE(id,oid));
CREATE TABLE slices(id TEXT PRIMARY KEY NOT NULL);
CREATE TABLE commitments(id TEXT PRIMARY KEY NOT NULL, line TEXT NOT NULL REFERENCES lines(id), slice TEXT REFERENCES slices(id), UNIQUE(id,line,slice));
CREATE TABLE events(id TEXT PRIMARY KEY NOT NULL);
CREATE TABLE shipment(id TEXT PRIMARY KEY NOT NULL, oid TEXT NOT NULL REFERENCES orders(id), event TEXT NOT NULL UNIQUE REFERENCES events(id), UNIQUE(id,oid));
CREATE TABLE shipment_line(sh TEXT NOT NULL, seq INTEGER NOT NULL, oid TEXT NOT NULL, line TEXT NOT NULL, com TEXT NOT NULL, slice TEXT NOT NULL REFERENCES slices(id), qty INTEGER NOT NULL CHECK(qty>0), PRIMARY KEY(sh,seq), UNIQUE(sh,seq,com), FOREIGN KEY(sh,oid) REFERENCES shipment(id,oid), FOREIGN KEY(line,oid) REFERENCES lines(id,oid), FOREIGN KEY(com,line,slice) REFERENCES commitments(id,line,slice));
CREATE TABLE checks(id TEXT PRIMARY KEY NOT NULL, com TEXT NOT NULL REFERENCES commitments(id), pass INTEGER NOT NULL, UNIQUE(id,com));
CREATE TABLE check_use(sh TEXT NOT NULL, seq INTEGER NOT NULL, chk TEXT NOT NULL, com TEXT NOT NULL, qty INTEGER NOT NULL CHECK(qty>0), PRIMARY KEY(sh,seq,chk), FOREIGN KEY(sh,seq,com) REFERENCES shipment_line(sh,seq,com), FOREIGN KEY(chk,com) REFERENCES checks(id,com));
INSERT INTO orders VALUES ('OB1'),('OB2');
INSERT INTO lines VALUES ('OL1','OB1'),('OL2','OB2'),('OL3','OB1');
INSERT INTO slices VALUES ('S1'),('S2'),('S3');
INSERT INTO commitments VALUES ('C0','OL1',NULL),('C1','OL1','S1'),('C2','OL1','S2'),('C3','OL2','S2'),('C4','OL3','S3');
INSERT INTO events VALUES ('E2'),('E4'),('E5');
INSERT INTO shipment VALUES ('SH1','OB1','E2'),('SH2','OB1','E4');
INSERT INTO shipment_line VALUES ('SH1',1,'OB1','OL1','C2','S2',30),('SH2',1,'OB1','OL1','C2','S2',50);
INSERT INTO checks VALUES ('Q1','C2',50),('Q2','C2',30),('Q3','C3',10);
INSERT INTO check_use VALUES ('SH1',1,'Q1','C2',30),('SH2',1,'Q1','C2',20),('SH2',1,'Q2','C2',30);
''')
assert c.execute("select count(*) from shipment where oid='OB1'").fetchone()[0] == 2
assert c.execute('select sum(qty) from shipment_line').fetchone()[0]==80
assert not c.execute('select id from checks q where q.pass < coalesce((select sum(qty) from check_use u where u.chk=q.id),0)').fetchall()
assert not c.execute('select sh from shipment_line l where l.qty <> coalesce((select sum(qty) from check_use u where u.sh=l.sh and u.seq=l.seq),0)').fetchall()
print('PASS positive split shipments, 80 shipped, check use matches')

def reject(name, sql):
    try:
        c.execute(sql)
    except sqlite3.IntegrityError:
        print('PASS rejected', name)
    else:
        raise AssertionError(name+' unexpectedly accepted')

reject('missing order', "insert into shipment values ('BAD','OB9','E5')")
reject('duplicate event', "insert into shipment values ('BAD','OB1','E2')")
reject('header/detail order mismatch', "insert into shipment_line values ('SH1',2,'OB1','OL2','C3','S2',1)")
reject('detail order key mismatch with header', "insert into shipment_line values ('SH1',2,'OB2','OL2','C3','S2',1)")
reject('other order commitment', "insert into shipment_line values ('SH1',2,'OB1','OL1','C3','S2',1)")
reject('wrong commitment slice', "insert into shipment_line values ('SH1',2,'OB1','OL1','C2','S1',1)")
reject('unallocated commitment', "insert into shipment_line values ('SH1',2,'OB1','OL1','C0','S2',1)")
reject('other commitment check', "insert into check_use values ('SH1',1,'Q3','C2',1)")
reject('zero ship qty', "insert into shipment_line values ('SH1',2,'OB1','OL1','C2','S2',0)")
reject('null scope component', "insert into shipment_line values ('SH1',2,NULL,'OL1','C2','S2',1)")

# Intentional cross-row violation: FK and CHECK alone cannot catch excess use.
c.execute("savepoint excess")
c.execute("update check_use set qty=21 where sh='SH2' and chk='Q1'")
assert c.execute("select sum(qty) from check_use where chk='Q1'").fetchone()[0]==51
assert c.execute("select sum(qty) from check_use where sh='SH2'").fetchone()[0]==51
c.execute('rollback to excess')
c.execute('release excess')
print('PASS detected 51 > 50 check overuse by sum, rolled back (not DB enforcement)')

# Reconstruct the nine stages with explicit ledger and commitment deltas.
stock={'S1':100,'S2':0}; com={'C0':0,'C1':0,'C2':0}
ledger=[]; issued=0; passes=0; used=0

def state(expected):
    b1,b2=stock['S1'],stock['S2']; u,a,p=(com[i] for i in ('C0','C1','C2'))
    raw=b1-a-u
    assert (b1,b2,u,a,p,issued,raw)==expected
    assert min(b1,b2,u,a,p)>=0 and a<=b1 and p<=b2
    assert u+a+p+issued<=80 and b1+b2+issued==100
    assert passes-used<=p and passes>=used
    for s,base in [('S1',100),('S2',0)]:
        assert stock[s]==base+sum(q for k,q in ledger if k==s)

def pick(q):
    assert com['C1']>=q
    stock['S1']-=q; stock['S2']+=q; com['C1']-=q; com['C2']+=q
    ledger.extend([('S1',-q),('S2',q)])

def ship(q):
    global issued,used
    assert com['C2']>=q and passes-used>=q
    stock['S2']-=q; com['C2']-=q; issued+=q; used+=q; ledger.append(('S2',-q))

state((100,0,0,0,0,0,100))
com['C0']+=80;state((100,0,80,0,0,0,20))
com['C0']-=80;com['C1']+=80;state((100,0,0,80,0,0,20))
pick(50);state((50,50,0,30,50,0,20))
passes+=50;state((50,50,0,30,50,0,20))
ship(30);state((50,20,0,30,20,30,20))
pick(30);state((20,50,0,0,50,30,20))
passes+=30;state((20,50,0,0,50,30,20))
ship(50);state((20,0,0,0,0,80,20))
assert len(ledger)==6 and sum(q for _,q in ledger)==-80
print('PASS 9 quantity states, 4 events / 6 ledger legs, final stock=20, issued=80, available=20')
