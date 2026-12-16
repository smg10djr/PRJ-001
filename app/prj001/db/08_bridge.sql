-- EX-007 one line only, after document scenarios and confirmation.
INSERT INTO custody_movement (custody_move_id,arrival_line_id,from_location_id,move_type,qty)
 SELECT 2,arrival_line_id,1,'RETURN',10 FROM receipt_line WHERE confirmed_qty=90;
INSERT INTO warehouse_task VALUES (1,'PUTAWAY','READY',1,1,'TP1',1);
INSERT INTO warehouse_task_line SELECT 1,1,1,slice_id,2,receipt_line_id,NULL,90,0,0,'READY' FROM receipt_line WHERE confirmed_qty=90;
