-- STEP 05/06 fixture. Run once AFTER EX007-04.
insert into custody_movement values (2,1,1,null,'RETURN',10,null);
insert into warehouse_task values (1,'PUTAWAY','READY',1,1,'TP1',1);
insert into warehouse_task_line select 1,1,1,slice_id,2,receipt_line_id,null,90,0,0,'READY' from receipt_line where confirmed_qty=90 and arrival_line_id=1;
