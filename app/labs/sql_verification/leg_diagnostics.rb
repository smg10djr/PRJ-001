# SV-03 review item: diagnostic SQL candidates for "offsetting legs inside one event" (same event, same key, +q and -q).
# Lab only: plain SELECTs, no view, no DDL. Both checks the P03-04 reconcile and the changed-set check pass such an event
# because the per-key sum is unchanged.
module Sv03Diag
  # (1) same event and same slice (or commitment) with legs of opposite sign
  OPPOSITE_LEGS = <<~SQL
    SELECT l1.event_id, 'SLICE' AS key_type, l1.slice_id AS key_id FROM stock_ledger l1
      JOIN stock_ledger l2 ON l2.event_id = l1.event_id AND l2.slice_id = l1.slice_id AND l2.leg_no > l1.leg_no
     WHERE (l1.on_hand_delta > 0 AND l2.on_hand_delta < 0) OR (l1.on_hand_delta < 0 AND l2.on_hand_delta > 0)
    UNION ALL
    SELECT l1.event_id, 'COMMIT', l1.commitment_id FROM stock_ledger l1
      JOIN stock_ledger l2 ON l2.event_id = l1.event_id AND l2.commitment_id = l1.commitment_id AND l2.leg_no > l1.leg_no
     WHERE (l1.commitment_delta > 0 AND l2.commitment_delta < 0) OR (l1.commitment_delta < 0 AND l2.commitment_delta > 0)
    ORDER BY 1, 2, 3
  SQL

  # (2) leg count and direction against the scenario contract. Only the two kinds whose contract is fixed by the engine
  # code (business_engine.rb lines 345 and 351: receipt posts one leg, putaway/transfer posts a -q/+q pair) are written
  # here. Other event kinds need their contract written out first: not done.
  LEG_CONTRACT = <<~SQL
    SELECT e.event_id, e.event_type, COUNT(*) AS legs, SUM(l.on_hand_delta) AS net
      FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id
     WHERE l.on_hand_delta <> 0 AND e.event_type IN ('RECEIPT', 'PUTAWAY')
     GROUP BY e.event_id, e.event_type
    HAVING (e.event_type = 'RECEIPT' AND (COUNT(*) <> 1 OR SUM(l.on_hand_delta) <= 0))
        OR (e.event_type = 'PUTAWAY' AND (COUNT(*) <> 2 OR ROUND(SUM(l.on_hand_delta), 3) <> 0))
     ORDER BY e.event_id
  SQL
  # (3) event leg quantity against the business document quantity: not run (needs a per-event-type document mapping).
end
