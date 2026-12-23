# LLM-01 helpers (ADR-DEV-025). The demo users (issuer urn:wms:dev) made by the demo seed, one demo token per user, and
# the proposal feature switched on as the initializer would. Tokens are made at test time and never stored.
# Business rows are created only through engine Actions; llm_proposal rows only through the services under test.
module ProposalSupport
  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze
  PATH = "/api/v1/mcp/proposals/arrivals".freeze

  def setup_proposals!
    @users = Wms::Demo.seed_users!
    @admin = Wms::Sql.value("SELECT user_id FROM wms_user WHERE issuer='urn:wms:dev' AND subject='demo-admin'")
    @secret = SecureRandom.hex(16)
    @tokens = @users.keys.to_h { |name| [name, SecureRandom.urlsafe_base64(32)] }
    map = @tokens.to_h { |name, token| [Digest::SHA256.hexdigest(token), name] }
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: @secret, llm_propose: true,
                  account_admins: [[Wms::DevLogin::ISSUER, "demo-admin"]],
                  llm_instance_id: SecureRandom.uuid, verifier: Wms::DemoTokenVerifier.new(map))
    Ui::SessionsController::ATTEMPT_STORE.clear
    @plan_line = engine_issue("INBOUND_REGISTER", "PLAN", [{ product_id: 1, plan_base_qty: 100 }], doc_no: "ASN-DEMO-01").first
  end

  # What a server restart does: a new instance id, same database.
  def restart_server! = configure_wms(llm_instance_id: SecureRandom.uuid)

  def principal(name, credential: "MCP", channel: credential == "SESSION" ? "UI" : "API")
    Wms::Principal.new(user_id: @users.fetch(name), issuer: Wms::DevLogin::ISSUER, subject: name, channel: channel,
                       request_id: "t", credential: credential)
  end

  def mcp(name = "demo-operator") = principal(name)
  def ui(name = "demo-operator") = principal(name, credential: "SESSION")

  def arrival_input(doc_no: "ARR-DEMO-001", qty: "30.000", lines: nil, **over)
    { "warehouse_id" => 1, "owner_id" => 1, "doc_no" => doc_no, "dock_location_id" => 1,
      "lines" => lines || [{ "inbound_line_id" => @plan_line, "actual_product_id" => 1, "lot_id" => 1, "arrived_base_qty" => qty }] }
      .merge(over.transform_keys(&:to_s))
  end

  # Publishes through the service and returns the stored row.
  def propose(tag = "001", name: "demo-operator", **input)
    Wms::Proposals.publish(mcp(name), action: "ARRIVAL_REGISTER", submission_id: "sub-#{tag}", input: arrival_input(doc_no: "ARR-#{tag}", **input)).first
  end

  # LLM-04: the other three commands. basis: { arrival_line_id:, inspection_id: } of prepare_receipt_bases.
  def inbound_input(**over)
    { "warehouse_id" => 1, "owner_id" => 1, "doc_no" => "ASN-NEW", "lines" => [{ "product_id" => 1, "plan_base_qty" => "5" }] }.merge(over.transform_keys(&:to_s))
  end

  def inspection_input(arrival_line, pass: "6", fail: "1", portion: 1, **over)
    { "warehouse_id" => 1, "owner_id" => 1, "lines" => [{ "arrival_line_id" => arrival_line, "portion_no" => portion, "pass_qty" => pass, "fail_qty" => fail }] }
      .merge(over.transform_keys(&:to_s))
  end

  def receipt_input(basis, qty: "4", **over)
    { "source_id" => "SLIP-1", "effective_date" => WmsTestDatabase::BUSINESS_DAY, "lines" => [basis.stringify_keys.merge("confirmed_qty" => qty)] }.merge(over.transform_keys(&:to_s))
  end

  # An arrival line of product 1 with nothing inspected.
  def arrived_line(tag, qty) = engine_issue("ARRIVAL_REGISTER", "AL-#{tag}", [{ inbound_line_id: @plan_line, actual_product_id: 1, lot_id: 1, arrived_base_qty: qty }], doc_no: "AL-#{tag}", dock_location_id: 1).first

  def publish(action, input, tag: SecureRandom.hex(4), name: "demo-operator")
    Wms::Proposals.publish(mcp(name), action: action, submission_id: "sub-#{tag}", input: input).first
  end

  # rechecked: true ticks the box of the page as it is now. Only a proposal with a reason to look twice needs it.
  def confirm(row, name: "demo-operator", rechecked: false) = Wms::Proposals.confirm(ui(name), row[:proposal_id], rechecked: (box_of(row) if rechecked))
  def box_of(row)
    stored = proposal(row)
    Wms::Proposals.recheck_code(Wms::ProposalKind.fetch(stored[:action_code]).preview.rechecks(*stored.values_at(:input_json, :preview_json).map { |json| JSON.parse(json) }))
  end
  def cancel(row, name: "demo-operator") = Wms::Proposals.cancel(ui(name), row[:proposal_id])
  def proposal(row) = Wms::Sql.one("SELECT * FROM llm_proposal WHERE proposal_id=?", row[:proposal_id])
  def state(row) = proposal(row).values_at(:status, :reason_code)

  # The arrival path without a proposal: another screen or client registering the same plan line.
  def arrive_directly(tag, qty)
    engine_issue("ARRIVAL_REGISTER", "DIRECT-#{tag}", [{ inbound_line_id: @plan_line, actual_product_id: 1, lot_id: 1, arrived_base_qty: qty }],
                 doc_no: "DIR-#{tag}", dock_location_id: 1)
  end

  def arrived = Wms::Sql.value("SELECT ROUND(COALESCE(SUM(arrived_base_qty),0),3) FROM arrival_line").to_d
  def table_count(table) = Wms::Sql.value("SELECT count(*) FROM #{table}").to_i
  def audits(kind) = Wms::Sql.all("SELECT * FROM auth_audit WHERE kind=? ORDER BY audit_id", kind)

  # Everything the business can see. The engine number sequence may move on a rolled back attempt.
  def snapshot(*except) = table_snapshot.except("lab_seq", "sqlite_sequence", *except)

  def assert_code(code, message = nil, &block)
    error = assert_raises(BusinessEngine::Error, message, &block)
    assert_equal code, error.message, message
    error
  end

  def at_ms(ms, &block) = Wms::Clock.stub(:now_ms, ms, &block)

  def revoke!(name, role)
    grant = Wms::Sql.value("SELECT grant_id FROM scope_grant WHERE user_id=? AND role_code=? AND revoked_at IS NULL", @users.fetch(name), role)
    Wms::UserAdmin.revoke!(@admin, grant_id: grant)
  end

  # --- HTTP ---------------------------------------------------------------------------------------------------
  def bearer(name) = { "Authorization" => "Bearer #{@tokens.fetch(name)}" }

  def post_proposal(tag = "001", name: "demo-operator", input: nil, raw: nil, headers: nil, **over)
    body = raw || JSON.generate({ submission_id: "sub-#{tag}", input: input || arrival_input(doc_no: "ARR-#{tag}") }.merge(over))
    post PATH, params: body, headers: (headers || bearer(name)).merge("Content-Type" => "application/json")
    response.parsed_body
  end

  def error_code = response.parsed_body.dig("error", "code")

  def login_as(name)
    reset!
    post "/ui/login", params: { subject: name, dev_secret: @secret }, headers: MODERN
    assert_redirected_to "/ui"
  end

  def press(action, id, params: {}, headers: {}) = post("/ui/proposals/#{id}/#{action}", params: params, headers: MODERN.merge(headers))

  # --- two real connections (same method as Wms::ConcurrencyTest) ---------------------------------------------
  # Runs the block on its own connection. SQLite's busy handler reports the moment the connection starts to wait.
  def on_connection(role, waiting: nil)
    Thread.new do
      Thread.current[:proposal_role] = role
      Thread.current.report_on_exception = false
      ActiveRecord::Base.connection_pool.with_connection do |conn|
        if waiting
          conn.raw_connection.busy_handler do |n|
            waiting << role if n.zero?
            sleep(0.005)
            n < 2000
          end
        end
        [:ok, yield]
      rescue StandardError => e
        [:error, e]
      ensure
        conn.raw_connection.busy_handler_timeout = 5000 if waiting
      end
    end
  end

  def result_of(thread)
    flunk "thread did not finish" unless thread.join(30)
    thread.value
  end

  # Runs `first` until `hold` calls the pause inside its transaction, starts `second`, waits until SQLite reports that
  # the second connection is blocked, then lets the first one finish. No sleep decides the order.
  def interleave(first:, second:, hold:)
    inside = Queue.new
    release = Queue.new
    waiting = Queue.new
    pause = lambda do
      next unless Thread.current[:proposal_role] == :first && !Thread.current[:proposal_paused]

      Thread.current[:proposal_paused] = true
      inside << :in
      release.pop(timeout: 20)
    end
    hold.call(pause) do
      a = on_connection(:first, &first)
      inside.pop(timeout: 20) || flunk("the first connection never reached the pause: #{a.alive? ? 'running' : a.value.inspect}")
      b = on_connection(:second, waiting: waiting, &second)
      waiting.pop(timeout: 20) || flunk("the second connection never waited")
      release << :go
      return [result_of(a), result_of(b)]
    end
  end

  # hold: pause inside a method of the proposal policy, after the real method has run.
  def hold_policy(hook)
    lambda do |pause, &body|
      real = Wms::ProposalExecutionPolicy.method(:new)
      build = lambda do |**kw|
        real.call(**kw).tap do |policy|
          original = policy.method(hook)
          policy.define_singleton_method(hook) { |*args| original.call(*args).tap { pause.call } }
        end
      end
      Wms::ProposalExecutionPolicy.stub(:new, build, &body)
    end
  end
end
