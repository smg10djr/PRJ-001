require_relative "../ont03/demo"

# ONT-07 이식 시험용 ERPNext DB. 실제 ERPNext를 설치한 것이 아니다.
# - 테이블: 조사해 둔 ERPNext v15 필드 목록(docs/25-model/REF-002/fields.csv)으로 만든다. 그래서 지도에 없는 필드를 적으면 시험이 실패한다.
# - 자료: ONT-03 연습용 DB의 같은 사실을 ERPNext 모양으로 옮긴다. 뜻이 같은 질문은 두 시스템의 답이 같아야 한다.
# 옮긴 규칙: 화주 → 회사(Company), 위치 → 말단 창고(회사마다 따로), 파손 재고 → 불합격 창고, 재고 구획 → 상품·창고별 Bin 한 줄.
# 옮기지 못한 것: 보류(Bin에 없다), 위치를 정하지 않은 예약(예약에 창고가 필요하다).
module ErpDemo
  FIELDS = File.join(__dir__, "../../../docs/25-model/REF-002/fields.csv")
  DOCTYPES = ["Item", "Warehouse", "Bin", "Stock Reservation Entry", "Delivery Note", "Delivery Note Item", "Purchase Receipt", "Purchase Receipt Item"].freeze
  LAYOUT = ["Section Break", "Column Break", "Tab Break", "HTML", "Button", "Table", "Table MultiSelect", "Heading"].freeze
  COMMON = "name TEXT PRIMARY KEY, creation TEXT, docstatus INTEGER NOT NULL DEFAULT 0, parent TEXT, idx INTEGER".freeze # Frappe가 모든 테이블에 두는 컬럼
  COMPANY = { 10 => "농심", 20 => "오뚜기" }.freeze
  ABBR = { 10 => "NS", 20 => "OT" }.freeze

  module_function

  def open
    @db = SQLite3::Database.new(":memory:")
    create_tables
    convert(Ont03Demo.open)
    @db.execute("PRAGMA query_only=ON")
    @db
  end

  # 사용자가 볼 수 있는 [말단 창고, 회사]. 권한 관리는 이 시험의 범위가 아니다.
  def scope(place, owner) = @db.execute("SELECT name, company FROM tabWarehouse WHERE is_group=0 AND parent_warehouse=? ORDER BY name", ["#{place} - #{ABBR[owner]}"])

  def create_tables
    head, *rows = File.readlines(FIELDS, chomp: true, encoding: "UTF-8").map { |line| line.split(",", -1) } # 따옴표가 없는 단순한 CSV
    fields = rows.map { |row| head.zip(row).to_h }.group_by { |row| row["doctype"] }
    DOCTYPES.each do |doctype|
      columns = fields.fetch(doctype).reject { |row| LAYOUT.include?(row["type"]) }.map do |row|
        type = { "Float" => "decimal(21,9)", "Currency" => "decimal(21,9)", "Percent" => "decimal(21,9)", "Int" => "INTEGER", "Check" => "INTEGER" }.fetch(row["type"], "TEXT")
        "`#{row['fieldname']}` #{type}"
      end
      @db.execute("CREATE TABLE `tab#{doctype}` (#{[COMMON, *columns].join(', ')})")
    end
  end

  def add(doctype, row)
    @db.execute("INSERT INTO `tab#{doctype}` (#{row.keys.map { |key| "`#{key}`" }.join(',')}) VALUES (#{(['?'] * row.size).join(',')})", row.values)
  end

  def leaf(location, owner, status = "AVAILABLE") = "위치#{location}#{' 파손' unless status == 'AVAILABLE'} - #{ABBR[owner]}"

  def convert(wms)
    wms.execute("SELECT product_code, name, base_uom FROM product").each { |code, name, unit| add("Item", { name: code, item_code: code, item_name: name, stock_uom: unit, is_stock_item: 1 }) }
    slices = wms.execute("SELECT w.warehouse_code, s.owner_id, s.location_id, s.stock_status, p.product_code, p.base_uom, SUM(s.on_hand_qty) FROM stock_slice s " \
                         "JOIN warehouse w USING(warehouse_id) JOIN product p USING(product_id) GROUP BY 1,2,3,4,5,6")
    slices.map { |place, owner, *| [place, owner] }.uniq.each { |place, owner| add("Warehouse", { name: "#{place} - #{ABBR[owner]}", warehouse_name: place, company: COMPANY[owner], is_group: 1 }) }
    slices.map { |row| row.first(4) }.uniq.each do |place, owner, location, status|
      add("Warehouse", { name: leaf(location, owner, status), warehouse_name: leaf(location, owner, status).split(" - ").first, company: COMPANY[owner], is_group: 0,
                         parent_warehouse: "#{place} - #{ABBR[owner]}", is_rejected_warehouse: status == "AVAILABLE" ? 0 : 1 })
    end
    slices.each_with_index { |(_, owner, location, status, item, unit, qty), i| add("Bin", { name: "bin#{i}", item_code: item, warehouse: leaf(location, owner, status), actual_qty: qty, reserved_stock: 0, stock_uom: unit }) }
    reservations(wms)
    deliveries(wms)
    receipts(wms)
  end

  def reservations(wms)
    rows = wms.execute("SELECT c.commitment_id, c.owner_id, s.location_id, p.product_code, p.base_uom, c.open_qty, o.ext_order_no FROM stock_commitment c JOIN stock_slice s USING(slice_id) " \
                       "JOIN product p ON p.product_id=c.product_id JOIN outbound_line l USING(outbound_line_id) JOIN outbound_order o USING(outbound_id) WHERE c.commitment_stage='ALLOCATED' AND c.open_qty>0")
    rows.each do |id, owner, location, item, unit, qty, order|
      add("Stock Reservation Entry", { name: "SRE-#{id}", docstatus: 1, item_code: item, warehouse: leaf(location, owner), company: COMPANY[owner], stock_uom: unit, reserved_qty: qty, delivered_qty: 0, status: "Reserved",
                                       voucher_type: "Sales Order", voucher_no: order })
      @db.execute("UPDATE tabBin SET reserved_stock=reserved_stock+? WHERE item_code=? AND warehouse=?", [qty, item, leaf(location, owner)])
    end
  end

  def deliveries(wms)
    rows = wms.execute("SELECT h.shipment_no, o.owner_id, y.name, e.effective_date, p.product_code, p.base_uom, l.ship_qty, s.location_id FROM shipment h JOIN shipment_line l USING(shipment_id) " \
                       "JOIN outbound_order o ON o.outbound_id=h.outbound_id JOIN party y ON y.party_id=o.ship_to_party_id JOIN work_event e USING(event_id) JOIN stock_slice s USING(slice_id) JOIN product p ON p.product_id=s.product_id ORDER BY h.shipment_no, l.seq_no")
    rows.group_by(&:first).each do |number, lines|
      add("Delivery Note", { name: number, docstatus: 1, customer_name: lines[0][2], company: COMPANY[lines[0][1]], posting_date: lines[0][3], is_return: 0 })
      lines.each_with_index { |line, i| delivery_line(number, i, line) }
    end
    # 저장만 한 초안(0)과 취소한 문서(2). 확정된 출고가 아니므로 답에 나오면 안 된다.
    { "SH-DRAFT" => 0, "SH-CANCEL" => 2 }.each do |number, docstatus|
      add("Delivery Note", { name: number, docstatus: docstatus, customer_name: "한빛마트", company: "농심", posting_date: "2026-12-27", is_return: 0 })
      delivery_line(number, 0, [number, 10, nil, nil, "P007", "BOX", 999, 7], docstatus)
    end
  end

  def delivery_line(number, index, line, docstatus = 1)
    _, owner, _, _, item, unit, qty, location = line
    add("Delivery Note Item", { name: "#{number}-#{index}", parent: number, idx: index + 1, docstatus: docstatus, item_code: item, qty: qty, stock_qty: qty, uom: unit, stock_uom: unit, conversion_factor: 1, warehouse: leaf(location, owner) })
  end

  def receipts(wms)
    rows = wms.execute("SELECT r.receipt_id, r.owner_id, date(r.confirmed_at,'+9 hours'), p.product_code, p.base_uom, l.confirmed_qty, s.location_id FROM receipt r JOIN receipt_line l USING(receipt_id) " \
                       "JOIN stock_slice s USING(slice_id) JOIN product p ON p.product_id=s.product_id ORDER BY l.receipt_line_id")
    rows.group_by(&:first).each do |id, lines|
      add("Purchase Receipt", { name: "PR-#{id}", docstatus: 1, supplier_name: "안성공장", company: COMPANY[lines[0][1]], posting_date: lines[0][2], is_return: 0 })
      lines.each_with_index do |(_, owner, _, item, unit, qty, location), i|
        add("Purchase Receipt Item", { name: "PR-#{id}-#{i}", parent: "PR-#{id}", idx: i + 1, docstatus: 1, item_code: item, qty: qty, stock_qty: qty, uom: unit, stock_uom: unit, conversion_factor: 1, warehouse: leaf(location, owner) })
      end
    end
  end
end
