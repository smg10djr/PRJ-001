# P09-05 helpers. Business rows are made by engine calls only (never direct INSERTs); master data comes from
# InboundApi#add_masters!. chain! runs one owner's flow up to an allocation and returns the ids.
require_relative "inbound_support"

module OutboundChain
  include InboundApi

  def engine(code, input)
    BusinessEngine::Executor.call(code, input, authorize: ->(_c, _s) { true }, business_day: WmsTestDatabase::BUSINESS_DAY)
  end

  def chain!(tag, owner: 1, qty: 90)
    day = WmsTestDatabase::BUSINESS_DAY
    doc = ->(code, key, lines, **extra) { engine(code, { warehouse_id: 1, owner_id: owner, request_key: key, lines: lines }.merge(extra)) }
    flat = ->(code, key, **fields) { engine(code, { request_key: key, source_id: key, effective_date: day }.merge(fields)) }
    plan = doc.("INBOUND_REGISTER", "P#{tag}", [{ product_id: 1, plan_base_qty: qty }], doc_no: "P#{tag}")
    arrival = doc.("ARRIVAL_REGISTER", "A#{tag}", [{ inbound_line_id: plan["line_ids"][0], actual_product_id: 1, lot_id: 1, arrived_base_qty: qty }],
                   doc_no: "A#{tag}", dock_location_id: 1)
    inspection = doc.("INSPECTION_REGISTER", "Q#{tag}", [{ arrival_line_id: arrival["line_ids"][0], portion_no: 1, pass_qty: qty, fail_qty: 0 }])
    receipt = flat.("RECEIPT_CONFIRM", "R#{tag}", arrival_line_id: arrival["line_ids"][0], inspection_id: inspection["line_ids"][0], confirmed_qty: qty)
    receipt_line = receipt["receipt_line_id"]
    dock_slice = BusinessEngine::ReceiptLine.find(receipt_line).slice_id
    task = doc.("PUTAWAY_TASK_CREATE", "T#{tag}", [{ receipt_line_id: receipt_line, from_slice_id: dock_slice, to_location_id: 2, request_qty: qty }],
                task_no: "T#{tag}", assigned_user_id: 1)
    flat.("PUTAWAY_EXECUTE", "U#{tag}", task_line_id: task["line_ids"][0], move_qty: qty)
    slice = Wms::Sql.value("SELECT s.slice_id FROM stock_slice s JOIN location l ON l.location_id=s.location_id WHERE l.location_type='STORAGE' AND s.owner_id=?", owner)
    order = doc.("OUTBOUND_REGISTER", "O#{tag}", [{ product_id: 1, request_qty: qty - 10 }], ship_to_party_id: 2, ext_order_no: "O#{tag}", split_no: 1)
    line = order["line_ids"][0]
    flat.("STOCK_RESERVE", "V#{tag}", outbound_line_id: line, reserve_qty: qty - 10)
    commitment = flat.("STOCK_ALLOCATE", "L#{tag}", outbound_line_id: line, slice_id: slice, allocate_qty: qty - 10)["commitment_id"]
    { receipt_line: receipt_line, dock_slice: dock_slice, slice: slice, outbound_line: line, commitment: commitment }
  end
end
