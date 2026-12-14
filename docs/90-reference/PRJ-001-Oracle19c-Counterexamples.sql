-- PRJ-001 / Oracle 19c review / SQL Developer F5
-- Read only. No application tables, DDL, PL/SQL, locks or commits.
-- These fixtures illustrate arithmetic, not Oracle concurrency or performance.
-- Q1: Reservations are still unallocated. The second request is for L1 only.
-- Expected: total_free_before=70, l1_free_before=10, requested=20, shortage=10.
WITH supply(lot_code,qty) AS (
  SELECT 'L1',40 FROM dual UNION ALL SELECT 'L2',60 FROM dual
), demand(lot_code,qty) AS (
  SELECT 'L1',30 FROM dual
), r AS (
  SELECT SUM(qty) total_qty, SUM(CASE WHEN lot_code='L1' THEN qty ELSE 0 END) l1_qty
  FROM demand
), f AS (
  SELECT SUM(s.qty)-r.total_qty total_free_before,
         SUM(CASE WHEN s.lot_code='L1' THEN s.qty ELSE 0 END)-r.l1_qty l1_free_before
  FROM supply s CROSS JOIN r GROUP BY r.total_qty,r.l1_qty
)
SELECT f.*,20 requested,CASE WHEN 20>l1_free_before THEN 20-l1_free_before ELSE 0 END shortage FROM f;

-- Q2: Physical units 1..100, blocked [1,30] and [11,40].
-- Expected: summed=60, distinct_held=40, free_qty=60.
WITH units(n) AS (
  SELECT LEVEL FROM dual CONNECT BY LEVEL<=100
), holds(lo,hi) AS (
  SELECT 1,30 FROM dual UNION ALL SELECT 11,40 FROM dual
)
SELECT COUNT(*) summed,COUNT(DISTINCT u.n) distinct_held,100-COUNT(DISTINCT u.n) free_qty
FROM units u JOIN holds h ON u.n BETWEEN h.lo AND h.hi;

-- Q3: One center. Receipt +55, putaway -40/+40.
-- Expected: inc_qty=95, dec_qty=40, external_in=55, net_qty=55.
WITH legs(kind,qty) AS (
  SELECT 'RECEIPT',55 FROM dual UNION ALL
  SELECT 'MOVE',-40 FROM dual UNION ALL SELECT 'MOVE',40 FROM dual
)
SELECT SUM(CASE WHEN qty>0 THEN qty ELSE 0 END) inc_qty,
       SUM(CASE WHEN qty<0 THEN -qty ELSE 0 END) dec_qty,
       SUM(CASE WHEN kind='RECEIPT' THEN qty ELSE 0 END) external_in,
       SUM(qty) net_qty FROM legs;

-- Q4: The old query starts from balance. Slice 2 has a ledger but no balance.
-- Slice 3 has no checkpoint (not a confirmed zero). Slice 4 is an ordinary mismatch.
-- Expected: 2 NO_BALANCE, 3 NO_CHECKPOINT, 4 QTY_MISMATCH.
-- Inputs refer to the same cutoff. Here all four slices require a checkpoint.
WITH b(sid,qty) AS (
  SELECT 1,15 FROM dual UNION ALL SELECT 3,8 FROM dual UNION ALL SELECT 4,6 FROM dual
), m(sid,qty) AS (
  SELECT 1,10 FROM dual UNION ALL SELECT 2,0 FROM dual UNION ALL SELECT 4,5 FROM dual
), l(sid,delta) AS (
  SELECT 1,5 FROM dual UNION ALL SELECT 2,7 FROM dual UNION ALL SELECT 3,8 FROM dual
), keys_all AS (
  SELECT sid FROM b UNION SELECT sid FROM m UNION SELECT sid FROM l
), checked AS (
  SELECT k.sid, b.qty onhand, m.qty+COALESCE(l.delta,0) rebuilt,
    CASE WHEN b.sid IS NULL THEN 'NO_BALANCE'
         WHEN m.sid IS NULL THEN 'NO_CHECKPOINT'
         WHEN b.qty<>m.qty+COALESCE(l.delta,0) THEN 'QTY_MISMATCH'
         ELSE 'OK' END result_code
  FROM keys_all k LEFT JOIN b ON b.sid=k.sid LEFT JOIN m ON m.sid=k.sid LEFT JOIN l ON l.sid=k.sid
)
SELECT * FROM checked WHERE result_code<>'OK' ORDER BY sid;

-- Q5: Two chunks read before and after an atomic internal transfer of 10 units.
-- Expected: consistent_v1=100, consistent_v2=100, mixed=110.
WITH snapshots(sid,v1,v2) AS (
  SELECT 1,60,50 FROM dual UNION ALL SELECT 2,40,50 FROM dual
)
SELECT SUM(v1) consistent_v1,SUM(v2) consistent_v2,
       SUM(CASE WHEN sid=1 THEN v1 ELSE v2 END) mixed FROM snapshots;

-- Q6: Missing daily row means zero activity only for a complete run.
-- Expected: 1=130, 2=130, 3=0, 4=0, 5=40, 6=40, 7=NULL (not published).
WITH cal(d) AS (
  SELECT LEVEL FROM dual CONNECT BY LEVEL<=7
), moves(d,qty) AS (
  SELECT 1,50 FROM dual UNION ALL SELECT 1,-20 FROM dual UNION ALL SELECT 3,-130 FROM dual
  UNION ALL SELECT 5,40 FROM dual UNION ALL SELECT 6,25 FROM dual UNION ALL SELECT 6,-25 FROM dual
), agg AS (
  SELECT d,SUM(qty) delta,COUNT(*) legs FROM moves GROUP BY d
), x AS (
  SELECT c.d,COALESCE(a.legs,0) legs,
         100+SUM(COALESCE(a.delta,0)) OVER(ORDER BY c.d ROWS UNBOUNDED PRECEDING) closing
  FROM cal c LEFT JOIN agg a ON a.d=c.d
)
SELECT d,CASE WHEN d<=6 THEN legs END leg_count,CASE WHEN d<=6 THEN closing END closing_qty,
       CASE WHEN d>6 THEN 'PENDING' WHEN legs=0 THEN 'NO_MOVEMENT' ELSE 'POSTED' END result_code
FROM x ORDER BY d;
