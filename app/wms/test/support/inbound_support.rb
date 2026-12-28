# P09-02 helpers. Every business row of a test is created through the HTTP API; only master data (기준정보) is
# inserted directly. Expected values are written by hand from the inbound rules, not read back from the engine.
module InboundApi
  JSON_HEADERS = { "Content-Type" => "application/json" }.freeze
  PATHS = { plan: "/api/v1/inbound-orders", arrival: "/api/v1/arrivals", inspection: "/api/v1/inbound-inspections",
            return: "/api/v1/custody-returns", receipt: "/api/v1/receipts" }.freeze
  FUTURE_DAY = "2026-12-16".freeze

  # Master data only: more parties (owner 2, suppliers 3 and 4), product 2 with lot 2, a storage-less second dock.
  def add_masters!
    db = ActiveRecord::Base.connection
    [2, 3, 4].each { |id| db.execute("INSERT INTO party (party_id) VALUES (#{id}) ON CONFLICT DO NOTHING") }
    db.execute("INSERT INTO product (product_id) VALUES (2) ON CONFLICT DO NOTHING")
    db.execute("INSERT INTO lot (lot_id, product_id) VALUES (2,2) ON CONFLICT DO NOTHING")
    db.execute("INSERT INTO stock_avail_ctrl VALUES (1,2,1,0) ON CONFLICT DO NOTHING")
    db.execute("INSERT INTO stock_avail_ctrl VALUES (1,1,2,0) ON CONFLICT DO NOTHING")
    db.execute("INSERT INTO be_period VALUES ('#{FUTURE_DAY}','OPEN') ON CONFLICT DO NOTHING")
  end

  # Sends one JSON body. as: a user name in user mode; otherwise the shared test token (legacy mode).
  def api(kind, body, as: nil, token: :default, raw: nil)
    headers = JSON_HEADERS.dup
    if as
      headers["Authorization"] = "Bearer #{token_for(as)}"
    elsif token == :default
      headers["Authorization"] = "Bearer #{WmsTestDatabase::TOKEN}"
    elsif token
      headers["Authorization"] = "Bearer #{token}"
    end
    post PATHS.fetch(kind), params: raw || JSON.generate(body), headers: headers
  end

  def json = response.parsed_body
  def error_code = response.parsed_body.dig("error", "code")

  def ok(kind, body, **kw)
    api(kind, body, **kw)
    assert_response :ok, "#{kind} #{body[:request_key]} failed: #{response.body}"
    json
  end

  def plan_body(key, doc_no, lines, **extra)
    { warehouse_id: 1, owner_id: 1, request_key: key, doc_no: doc_no,
      lines: lines.map { |q| q.is_a?(Hash) ? q : { product_id: 1, plan_base_qty: q } } }.merge(extra)
  end

  def arrival_body(key, doc_no, lines, dock: 1, **extra)
    { warehouse_id: 1, owner_id: 1, request_key: key, doc_no: doc_no, dock_location_id: dock, lines: lines }.merge(extra)
  end

  def arr_line(plan_line_id, qty, product: 1, lot: 1) =
    { inbound_line_id: plan_line_id, actual_product_id: product, lot_id: lot, arrived_base_qty: qty }

  def inspection_body(key, lines, **extra) = { warehouse_id: 1, owner_id: 1, request_key: key, lines: lines }.merge(extra)

  def insp_line(arrival_line_id, pass_qty, fail_qty, portion: 1) =
    { arrival_line_id: arrival_line_id, portion_no: portion, pass_qty: pass_qty, fail_qty: fail_qty }

  def return_body(key, lines, **extra) = { warehouse_id: 1, owner_id: 1, request_key: key, lines: lines }.merge(extra)

  def receipt_post_body(key, lines, source_id: key, effective_date: WmsTestDatabase::BUSINESS_DAY, **extra) =
    { request_key: key, source_id: source_id, effective_date: effective_date, lines: lines }.merge(extra)

  # plan -> arrival -> inspection through the API. Returns the ids in order.
  def flow(tag, plan: 100, arrive: plan, pass: arrive, fail: 0, **kw)
    p1 = ok(:plan, plan_body("P-#{tag}", "PO-#{tag}", [plan]), **kw)
    a1 = ok(:arrival, arrival_body("A-#{tag}", "AR-#{tag}", [arr_line(p1["line_ids"][0], arrive)]), **kw)
    i1 = ok(:inspection, inspection_body("Q-#{tag}", [insp_line(a1["line_ids"][0], pass, fail)]), **kw)
    { plan_id: p1["inbound_id"], plan_line: p1["line_ids"][0], arrival_id: a1["arrival_id"],
      arrival_line: a1["line_ids"][0], inspection: i1["line_ids"][0] }
  end

  def custody(type) = BusinessEngine::CustodyMovement.where(move_type: type).sum(:qty)
  def undelivered = custody("ARRIVAL") - custody("ACCEPT") - custody("RETURN")
  def on_hand = BusinessEngine::StockSlice.sum(:on_hand_qty)

  # on hand minus allocated in STORAGE locations: what can be promised. Receiving stock never counts.
  def available
    ActiveRecord::Base.connection.select_value(<<~SQL).to_d
      SELECT COALESCE(SUM(s.on_hand_qty - s.allocated_qty), 0) FROM stock_slice s
      JOIN location l ON l.location_id = s.location_id WHERE l.location_type = 'STORAGE'
    SQL
  end

  def doc_counts
    %w[inbound_order inbound_line arrival arrival_line inspection custody_movement be_doc_request].map do |t|
      ActiveRecord::Base.connection.select_value("SELECT count(*) FROM #{t}").to_i
    end
  end

  # All tables except the audit tables, which a refusal may legitimately extend (D18/D19).
  def business_snapshot = table_snapshot.except("auth_audit", "sqlite_sequence")

  def assert_rejected(kind, body, status, code, **kw)
    before = business_snapshot
    api(kind, body, **kw)
    assert_response status, "expected #{status} #{code}, got #{response.status} #{response.body}"
    assert_equal code, error_code
    assert_equal before, business_snapshot, "a rejected request must change no business row"
  end
end
