require_relative "../ont02/demo"

# ONT-03 연습용 데이터. ONT-02의 재고·보류에 출고, 부족, 입고 기록을 더한다. 업무 엔진을 거친 자료가 아니다.
# 질문의 "오늘"은 2026-12-28로 고정한다. 사용자는 창고 1(이천), 화주 10(농심)만 볼 수 있다.
module Ont03Demo
  TODAY = "2026-12-28".freeze
  SCOPE = Ont02Demo::SCOPE

  def self.open
    db = Ont02Demo.open
    db.execute("PRAGMA query_only=OFF")
    db.execute_batch(DATA_SQL)
    db.execute("PRAGMA query_only=ON")
    db
  end

  DATA_SQL = <<~SQL
    insert into party (party_id,party_code,name) values (30,'HB','한빛마트'),(31,'SB','새봄마트'),(40,'NSF','안성공장');
    insert into location (location_id,warehouse_id,location_type) values (7,1,'STAGING');
    -- 이미 옮겨지거나 출고되어 수량이 0으로 남은 구획
    insert into stock_slice (slice_id,warehouse_id,owner_id,product_id,location_id,stock_status,on_hand_qty,allocated_qty) values
      (20,1,10,7,7,'AVAILABLE',0,0),(21,1,10,10,7,'AVAILABLE',0,0),(22,1,10,7,5,'AVAILABLE',0,0);

    -- 출고 주문. 1005는 전량 취소, 1006은 일부 취소 뒤 완료. 2001은 다른 화주, 3001은 다른 창고
    insert into outbound_order (outbound_id,warehouse_id,owner_id,ship_to_party_id,ext_order_no,source_system,split_no,status) values
      (101,1,10,30,'SO-1001','DEMO',1,'REQUESTED'),(102,1,10,30,'SO-1002','DEMO',1,'REQUESTED'),
      (103,1,10,31,'SO-1003','DEMO',1,'REQUESTED'),(104,1,10,31,'SO-1004','DEMO',1,'REQUESTED'),
      (105,1,10,30,'SO-1005','DEMO',1,'REQUESTED'),(106,1,10,31,'SO-1006','DEMO',1,'REQUESTED'),
      (201,1,20,30,'SO-2001','DEMO',1,'REQUESTED'),(301,2,10,30,'SO-3001','DEMO',1,'REQUESTED');
    insert into outbound_line (outbound_line_id,outbound_id,line_no,warehouse_id,owner_id,product_id,request_qty,issued_qty,cancelled_qty) values
      (1001,101,1,1,10,7,40,40,0),(1002,102,1,1,10,7,30,5,0),(1003,102,2,1,10,10,100,100,0),
      (1004,103,1,1,10,8,100,0,0),(1005,104,1,1,10,9,50,0,0),(1006,105,1,1,10,10,60,0,60),
      (1007,106,1,1,10,7,12,10,2),(2001,201,1,1,20,11,30,0,0),(3001,301,1,2,10,7,15,0,0);
    insert into stock_commitment (commitment_id,outbound_line_id,warehouse_id,owner_id,product_id,slice_id,commitment_stage,open_qty) values
      (801,1001,1,10,7,20,'PICKED',0),(802,1002,1,10,7,20,'PICKED',0),(803,1003,1,10,10,21,'PICKED',0),
      (804,1007,1,10,7,20,'PICKED',0),(805,1002,1,10,7,1,'ALLOCATED',20),
      (806,1002,1,10,7,null,'UNALLOCATED',5),(807,1004,1,10,8,3,'ALLOCATED',80);

    insert into command_receipt (command_id,source_system,request_key,payload_hash) values (1,'DEMO','ont03','-');
    insert into stock_hold (hold_id,slice_id,hold_qty,hold_reason,released_at) values (6,1,3,'PICK_SHORTAGE','2026-12-11 02:00:00');
    -- 부족 사건 501~505, 담당자 지정 513, 확보 514, 보류 해제 524, 출고 701~703, 입고 확정 601~602
    insert into work_event (event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at,hold_id,hold_qty_delta) values
      (501,1,'e501','-','PICK_SHORTAGE','2026-12-26','2026-12-26 03:00:00',null,null),
      (502,1,'e502','-','RESERVE_SHORT','2026-12-27','2026-12-27 01:00:00',null,null),
      (503,1,'e503','-','RESERVE_SHORT','2026-12-27','2026-12-27 01:10:00',null,null),
      (504,1,'e504','-','PICK_SHORTAGE','2026-12-10','2026-12-10 03:00:00',null,null),
      (505,1,'e505','-','RESERVE_SHORT','2026-12-27','2026-12-27 01:20:00',null,null),
      (513,1,'e513','-','SHORT_ASSIGN','2026-12-27','2026-12-27 02:00:00',null,null),
      (514,1,'e514','-','SHORT_SECURE','2026-12-11','2026-12-11 03:00:00',null,null),
      (524,1,'e524','-','RELEASE_HOLD','2026-12-11','2026-12-11 02:00:00',6,-3),
      (601,1,'e601','-','RECEIPT','2026-12-27','2026-12-27 05:00:00',null,null),
      (602,1,'e602','-','RECEIPT','2026-12-27','2026-12-27 05:10:00',null,null),
      (701,1,'e701','-','SHIP','2026-12-26','2026-12-26 06:00:00',null,null),
      (702,1,'e702','-','SHIP','2026-12-27','2026-12-27 06:00:00',null,null),
      (703,1,'e703','-','SHIP','2026-12-27','2026-12-27 07:00:00',null,null);
    insert into shortage_entry (case_id,event_id,outbound_line_id,hold_id,slice_id,action,qty,reallocated_qty,assignee_id) values
      (501,501,1002,2,2,'PICK_SHORTAGE',2,2,null),
      (502,502,1004,null,null,'RESERVE_SHORT',20,0,null),
      (503,503,1005,null,null,'RESERVE_SHORT',50,0,null),
      (504,504,1001,6,1,'PICK_SHORTAGE',3,0,null),
      (505,505,2001,null,null,'RESERVE_SHORT',30,0,null),
      (503,513,1005,null,null,'ASSIGN',0,0,3),
      (504,514,1001,null,null,'SECURE',3,0,null);
    insert into shipment (shipment_id,outbound_id,event_id,shipment_no,status,confirmed_at) values
      (701,101,701,'SH-701','CONFIRMED','2026-12-26 06:00:00'),(702,102,702,'SH-702','CONFIRMED','2026-12-27 06:00:00'),
      (703,106,703,'SH-703','CONFIRMED','2026-12-27 07:00:00');
    insert into shipment_line (shipment_id,seq_no,outbound_id,outbound_line_id,commitment_id,slice_id,ship_qty) values
      (701,1,101,1001,801,20,40),(702,1,102,1002,802,20,5),(702,2,102,1003,803,21,100),(703,1,106,1007,804,20,10);

    -- 입고. 2001은 도착 전, 2002는 일부 도착·확정, 2003은 오늘 도착해 검수 전. 9001은 다른 화주
    insert into inbound_order (inbound_id,warehouse_id,owner_id,doc_no,source_party_id,inbound_type) values
      (201,1,10,'PO-2001',40,'NORMAL'),(202,1,10,'PO-2002',40,'NORMAL'),(203,1,10,'PO-2003',40,'NORMAL'),(901,1,20,'PO-9001',null,'NORMAL');
    insert into inbound_line (inbound_line_id,inbound_id,line_no,product_id,plan_base_qty) values
      (211,201,1,9,200),(212,202,1,7,100),(213,202,2,10,40),(214,203,1,8,120),(911,901,1,11,500);
    insert into arrival (arrival_id,warehouse_id,dock_location_id,arrived_at,doc_no) values
      (301,1,5,'2026-12-27 01:00:00','AR-3001'),(302,1,5,'2026-12-28 01:00:00','AR-3002');
    insert into arrival_line (arrival_line_id,arrival_id,owner_id,actual_product_id,inbound_line_id,line_no,arrived_base_qty) values
      (311,301,10,7,212,1,60),(312,301,10,10,213,2,40),(313,302,10,8,214,1,120);
    insert into inspection (inspection_id,arrival_line_id,pass_qty,fail_qty,status,portion_no) values (401,311,55,5,'ACTIVE',1),(402,312,40,0,'ACTIVE',1);
    insert into receipt (receipt_id,owner_id,warehouse_id,status,confirmed_at) values (601,10,1,'CONFIRMED','2026-12-27 05:00:00');
    insert into receipt_line (receipt_line_id,receipt_id,line_no,arrival_line_id,inspection_id,slice_id,event_id,confirmed_qty) values
      (611,601,1,311,401,22,601,55),(612,601,2,312,402,5,602,40);
  SQL
end
