require "sqlite3"

# 연습용 데이터. 실제 스키마로 만든 메모리 DB에 가짜 재고를 넣고 읽기 전용으로 잠근다. 업무 엔진을 거친 재고가 아니다.
module Ont02Demo
  SCHEMA = File.join(__dir__, "../../prj001/db")
  SCOPE = [[1, 10]].freeze # 이천, 농심

  def self.open
    db = SQLite3::Database.new(":memory:")
    db.foreign_keys = true
    %w[01_schema 02_lab 07_documents 10_shipping 12_ex007].each { |file| db.execute_batch(File.read(File.join(SCHEMA, "#{file}.sql"), encoding: "UTF-8")) }
    db.execute_batch(DATA_SQL)
    db.execute("PRAGMA query_only=ON")
    db
  end

  DATA_SQL = <<~SQL
    insert into warehouse (warehouse_id,warehouse_code) values (1,'이천'),(2,'평택');
    insert into party (party_id,party_code,name) values (10,'NS','농심'),(20,'OT','오뚜기');
    insert into product (product_id,product_code,name,base_uom) values
      (7,'P007','신라면','BOX'),(8,'P008','짜파게티','BOX'),(9,'P009','너구리','BOX'),(10,'P010','새우깡','EA'),(11,'P011','진라면','BOX');
    insert into location (location_id,warehouse_id,location_type) values
      (1,1,'STORAGE'),(2,1,'STORAGE'),(3,1,'STORAGE'),(4,1,'STORAGE'),(5,1,'RECEIVING'),(6,2,'STORAGE');
    insert into stock_avail_ctrl (warehouse_id,owner_id,product_id,unalloc_reserved_qty) values
      (1,10,7,5),(1,10,8,0),(1,10,9,0),(1,10,10,0),(2,10,7,0),(1,20,7,0),(1,20,11,0);
    insert into stock_slice (slice_id,warehouse_id,owner_id,product_id,location_id,stock_status,on_hand_qty,allocated_qty) values
      (1,1,10,7,1,'AVAILABLE',100,20),
      (2,1,10,7,2,'AVAILABLE',30,0),
      (3,1,10,8,3,'AVAILABLE',80,80),
      (4,1,10,10,4,'AVAILABLE',500,0),
      (5,1,10,10,5,'AVAILABLE',40,0),
      (6,1,10,8,4,'DAMAGED',6,0),
      (7,2,10,7,6,'AVAILABLE',50,0),
      (8,1,20,7,3,'AVAILABLE',90,0),
      (9,1,20,11,4,'AVAILABLE',60,0);
    insert into stock_hold (hold_id,slice_id,hold_qty,hold_reason,released_at) values
      (1,1,10,'QUALITY',null),
      (2,2,2,'PICK_SHORTAGE',null),
      (3,1,4,'QUALITY','2026-12-20 01:00:00'),
      (4,4,100,'QUALITY',null),
      (5,8,7,'QUALITY',null);
  SQL
end
