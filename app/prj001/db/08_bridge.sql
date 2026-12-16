-- EX-007 one line only, after document scenarios and confirmation.
insert into custody_movement (custody_move_id,arrival_line_id,from_location_id,move_type,qty)
 select 2,arrival_line_id,1,'RETURN',10 from receipt_line where confirmed_qty=90;
insert into warehouse_task values (1,'PUTAWAY','READY',1,1,'TP1',1);
insert into warehouse_task_line select 1,1,1,slice_id,2,receipt_line_id,null,90,0,0,'READY' from receipt_line where confirmed_qty=90;
