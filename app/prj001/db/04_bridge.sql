-- STEP 05/06 fixture. Run once AFTER EX007-04.
INSERT INTO custody_movement VALUES (2,1,1,NULL,'RETURN',10,NULL);
INSERT INTO warehouse_task VALUES (1,'PUTAWAY','READY',1,1,'TP1',1);
INSERT INTO warehouse_task_line SELECT 1,1,1,slice_id,2,receipt_line_id,NULL,90,0,0,'READY' FROM receipt_line WHERE confirmed_qty=90 AND arrival_line_id=1;
