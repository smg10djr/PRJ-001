# P09-03 helpers. Users and grants come from the real services, business rows from engine calls and the API
# itself (never direct INSERTs). Expected values in the tests are written by hand from the contract.
module EvidenceApi
  JSON_HEADERS = { "Content-Type" => "application/json" }.freeze
  EVIDENCES = "/api/v1/count-evidences".freeze
  AUDIT = "/api/v1/audit-events".freeze
  # Tables that must not change when a request is refused (the DENIED audit row is checked on its own).
  BUSINESS_TABLES = %w[count_evidence stock_slice stock_ledger stock_hold work_event command_receipt].freeze

  # X = (1,1), Y = (1,2). alice COUNTER (and executor roles, so a consumed evidence needs no extra user), ann a second
  # COUNTER, bob and bob2 SUPERVISOR, carl and carl2 CANCELLER, dina AUDITOR, eve no grant, fox COUNTER+SUPERVISOR (self
  # approval), gus all four roles on Y only, hal INBOUND only on X (another role on the pair), vic SUPERVISOR+VIEWER on X.
  def setup_evidence_world!
    setup_auth!
    Wms::Sql.run("INSERT OR IGNORE INTO party (party_id) VALUES (2)") # master data only
    make_user("alice", "COUNTER", "COUNT_EXECUTOR", "LOSS_EXECUTOR")
    make_user("ann", "COUNTER")
    make_user("bob", "SUPERVISOR")
    make_user("bob2", "SUPERVISOR")
    make_user("carl", "CANCELLER")
    make_user("carl2", "CANCELLER")
    make_user("dina", "AUDITOR")
    make_user("eve")
    make_user("fox", "COUNTER", "SUPERVISOR")
    make_user("hal", "INBOUND")
    make_user("vic", "SUPERVISOR", "VIEWER")
    make_user("gus", "COUNTER", "SUPERVISOR", "CANCELLER", "AUDITOR", owner_id: 2)
    @audit_base = audit_rows.size
    @responses = []
    @events = Hash.new { |h, k| h[k] = [] }
    @subs = %w[wms.business_rejection wms.system_fault wms.alarm].map do |name|
      ActiveSupport::Notifications.subscribe(name) { |n, _s, _f, _i, payload| @events[n] << payload }
    end
  end

  def teardown_evidence_world!
    @subs&.each { |s| ActiveSupport::Notifications.unsubscribe(s) }
  end

  # Every response of a test is shape-checked here (IN03-32): an error body is {"error":{"code":..}} plus names only.
  def assert_response_shapes!
    @responses.each do |status, body|
      next if status < 400

      json = JSON.parse(body)
      assert_equal ["error"], json.keys, body
      assert_equal true, (json["error"].keys - %w[code params]).empty?, body
      assert_kind_of String, json["error"]["code"]
      %w[line_no SELECT backtrace urn:test issuer subject].each { |word| refute_includes body, word, "#{word} in #{body}" }
    end
  end

  def hold! = (@hold ||= shortage_fixture!)

  # A shortage hold is released only by a count that covers it: register, approve and consume a zero-difference
  # evidence through the services and the engine's own Action (never by SQL).
  def release!(hold)
    id = register_count("alice", hold, ref: "REL-#{hold}", qty: 20)
    Wms::EvidenceService.approve(principal_for("bob"), id)
    run_as("alice", "SHORTAGE_COUNT", count_input(hold, id, qty: 20))
    id
  end

  def send_json(verb, path, body = nil, as: nil, raw: nil, token: nil)
    headers = JSON_HEADERS.dup
    headers["Authorization"] = "Bearer #{token || token_for(as)}" if as || token
    send(verb, path, params: raw || (body.nil? ? nil : JSON.generate(body)), headers: headers)
    @responses << [response.status, response.body]
    response
  end

  def register_req(body, as: "alice", **kw) = send_json(:post, EVIDENCES, body, as: as, **kw)
  def approve_req(id, as: "bob", body: nil, **kw) = send_json(:post, "#{EVIDENCES}/#{id}/approve", body, as: as, **kw)

  def cancel_req(id, as: "carl", reason: "COUNT_ERROR", body: :default, **kw)
    send_json(:post, "#{EVIDENCES}/#{id}/cancel", body == :default ? { reason: reason } : body, as: as, **kw)
  end

  def audit_get(query, as: "dina", token: nil)
    headers = {}
    headers["Authorization"] = "Bearer #{token || token_for(as)}" if as || token
    get "#{AUDIT}?#{query.is_a?(String) ? query : query.to_query}", headers: headers
    @responses << [response.status, response.body]
    response
  end

  def sc_body(hold, ref, qty = 15, **extra)
    { purpose: "SHORTAGE_COUNT", issuer: "CNT", source_ref: ref, counted_qty: qty, hold_id: hold }.merge(extra)
  end

  def ms_body(check, ref, qty = 0, **extra)
    { purpose: "MISSING", issuer: "CNT", source_ref: ref, counted_qty: qty, check_id: check }.merge(extra)
  end

  def assert_error(status, code, params: nil)
    assert_response status, response.body
    expected = { "code" => code }
    expected["params"] = params if params
    assert_equal({ "error" => expected }, response.parsed_body)
  end

  def new_evidence(ref, as: "alice", qty: 15)
    register_req(sc_body(hold!, ref, qty), as: as)
    assert_response :ok, response.body
    response.parsed_body.fetch("evidence_id")
  end

  def approved_evidence(ref, approver: "bob")
    id = new_evidence(ref)
    approve_req(id, as: approver)
    assert_response :ok, response.body
    id
  end

  def evidence(id) = Wms::Sql.one("SELECT * FROM count_evidence WHERE evidence_id=?", id)&.stringify_keys
  def business_state = table_snapshot.slice(*BUSINESS_TABLES)
  def audit_snapshot = table_snapshot.slice("auth_audit")
  def denied_rows = audit_rows("DENIED")
  # audit rows written after the setup (the accounts and grants of the setup are not counted)
  def new_audit_rows = audit_rows.drop(@audit_base)
  def rejection_codes = @events["wms.business_rejection"].map { |e| e[:code] }
end
