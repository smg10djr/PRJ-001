require "securerandom"
require "fileutils"

# One fresh SQLite file per test, built from the engine DDL (app/prj001/db). E2: the engine refuses
# to run inside an outer transaction (OUTER_TRANSACTION), so Rails transactional tests are off
# and each test starts from its own database instead.
module WmsTestDatabase
  # UI-DESIGN-02: where the inbound screen shows the form of a step (the register dialog, or the panel of the newest line).
  def inbound_form_path(step, line = nil)
    return "/ui/inbound?new=1" if %w[plan transfer_plan].include?(step)

    "/ui/inbound?line=#{line || Wms::Sql.value("SELECT max(inbound_line_id) FROM inbound_line")}&act=#{step}"
  end

  # UI-DESIGN-04: the same for the putaway screen (the panel of the newest line).
  def putaway_form_path(step, line = nil)
    line ||= Wms::Sql.value("SELECT max(inbound_line_id) FROM inbound_line")
    line ? "/ui/putaway?line=#{line}&act=#{step}" : "/ui/putaway"
  end

  # UI-DESIGN-03: the same for the outbound screen (the register dialog, or the panel of the newest line).
  def outbound_form_path(step, line = nil)
    return "/ui/outbound?new=1" if step == "order"

    line ||= Wms::Sql.value("SELECT max(outbound_line_id) FROM outbound_line")
    line ? "/ui/outbound?line=#{line}&act=#{step}" : "/ui/outbound"
  end

  # UI-DESIGN-06: the hold form is the register dialog; the release form is in the panel of the newest hold.
  def holds_form_path(step, hold = nil)
    return "/ui/holds?new=1" if step == "hold"

    hold ||= Wms::Sql.value("SELECT max(hold_id) FROM stock_hold")
    hold ? "/ui/holds?line=#{hold}&act=release" : "/ui/holds"
  end

  # UI-DESIGN-08: the exception screen has shortage cases (c), failed checks (f) and open order lines (o). pick names what the
  # command is about, by any of its numbers, and gives the line that shows its form.
  def exceptions_form_path(step, pick)
    name, id = pick.first
    return "/ui/exceptions" unless name

    line = case name.to_sym
           when :hold_id then "c#{Wms::ExceptionBoardQuery.case_of_hold(id)}"
           when :evidence_id
             hold, check = Wms::Sql.one("SELECT hold_id, check_id FROM count_evidence WHERE evidence_id=?", id).values
             check ? "f#{check}" : "c#{Wms::ExceptionBoardQuery.case_of_hold(hold)}"
           when :check_id then "f#{id}"
           when :case_id then "c#{id}"
           when :outbound_line_id then "o#{id}"
           when :commitment_id then "o#{Wms::Sql.value("SELECT outbound_line_id FROM stock_commitment WHERE commitment_id=?", id)}"
           when :task_line_id then "o#{Wms::Sql.value("SELECT c.outbound_line_id FROM warehouse_task_line t JOIN stock_commitment c ON c.commitment_id=t.commitment_id WHERE t.task_line_id=?", id)}"
           end
    "/ui/exceptions?line=#{line}&act=#{step}&pick=#{id}"
  end

  # The value of a field on the current page, or nil when the form is not there. A select gives its chosen option.
  def form_value(form, field)
    element = css_select("##{form}_#{field}").first
    element && (element.name == "select" ? element.at("option[selected]")&.[]("value") : element["value"])
  end

  # What a command of a step would name when the screen does not offer its form (the step is already done, or the user may not run it).
  def outbound_default(step, field)
    claim = ->(column) { Wms::Sql.value("SELECT #{column} FROM stock_commitment WHERE commitment_stage=? ORDER BY commitment_id DESC", step == "pick_task" ? "ALLOCATED" : "PICKED") }
    case field
    when "effective_date" then BUSINESS_DAY
    when "outbound_line_id" then Wms::Sql.value("SELECT max(outbound_line_id) FROM outbound_line")
    when "slice_id" then Wms::Sql.value("SELECT s.slice_id FROM stock_slice s JOIN location l ON l.location_id=s.location_id WHERE l.location_type='STORAGE' AND s.on_hand_qty>0")
    when "assigned_user_id" then Wms::Sql.value("SELECT user_id FROM wms_user WHERE subject='demo-operator'")
    when "commitment_id" then claim.("commitment_id")
    when "from_slice_id" then claim.("slice_id")
    when "task_line_id" then Wms::Sql.value("SELECT max(task_line_id) FROM warehouse_task_line WHERE commitment_id IS NOT NULL")
    when "fail_qty" then "0"
    end&.to_s
  end

  extend ActiveSupport::Concern

  TOKEN = "test-token-0123456789".freeze # long enough for Api::BaseController::MIN_TOKEN_LENGTH
  BUSINESS_DAY = "2026-12-15".freeze # the day 03_masters.sql opens
  ENGINE_ALLOW = ->(_code, scope) { scope[:warehouse_id] == 1 && scope[:owner_id] == 1 }
  INVARIANT_VIEWS = %w[v_invariant_errors v_restriction_errors v_inbound_errors v_ship_errors].freeze

  included do
    self.use_transactional_tests = false
    setup :build_wms_database
    teardown :drop_wms_database
  end

  attr_reader :wms_db_path

  def build_wms_database(timeout: nil)
    @wms_db_path = Rails.root.join("tmp", "test_dbs", "#{Process.pid}-#{SecureRandom.hex(4)}.sqlite3")
    FileUtils.mkdir_p(@wms_db_path.dirname)
    base = ActiveRecord::Base.configurations.configs_for(env_name: "test", name: "primary").configuration_hash
    ActiveRecord::Base.establish_connection(base.merge(database: @wms_db_path.to_s, **({ timeout: timeout }.compact)))
    Wms::EngineSchema.load!
    @saved_wms_config = Rails.configuration.x.wms.to_h
    configure_wms(api_token: TOKEN, allowed_scopes: "1:1", business_day_provider: -> { BUSINESS_DAY })
  end

  def drop_wms_database
    saved = @saved_wms_config || {}
    saved.each { |key, value| Rails.configuration.x.wms.public_send("#{key}=", value) }
    ActiveRecord::Base.connection_pool.disconnect!
    FileUtils.rm_f(Dir["#{@wms_db_path}*"]) if @wms_db_path
    # Point the pool away from the deleted file, or a later connect would recreate it empty.
    ActiveRecord::Base.establish_connection(:test)
  end

  def configure_wms(**settings)
    settings.each { |key, value| Rails.configuration.x.wms.public_send("#{key}=", value) }
  end

  # Reopen the same file with another busy timeout (used to make BUSY fast and deterministic).
  def reconnect_with_timeout(milliseconds)
    ActiveRecord::Base.connection_pool.disconnect! # a still open file cannot be deleted on Windows
    base =ActiveRecord::Base.configurations.configs_for(env_name: "test", name: "primary").configuration_hash
    ActiveRecord::Base.establish_connection(base.merge(database: @wms_db_path.to_s, timeout: milliseconds))
    Wms::EngineSchema.reset_models!
  end

  # --- engine data helpers: only engine Actions, never direct inserts -------------------------

  def engine_issue(code, key, items, **extra)
    input = { warehouse_id: 1, owner_id: 1, request_key: key, lines: items }.merge(extra)
    BusinessEngine::Executor.call(code, input, authorize: ENGINE_ALLOW).fetch("line_ids")
  end

  # Registers plan -> arrival -> inspection and returns the ids a receipt confirmation needs.
  def prepare_receipt_basis(tag, arrived_qty:, pass_qty: arrived_qty)
    prepare_receipt_bases(tag, [arrived_qty], pass_qty: pass_qty).first
  end

  # One inbound order with one plan line per quantity (product 1), arrived and fully inspected.
  # Returns one {arrival_line_id:, inspection_id:} per line, in order.
  def prepare_receipt_bases(tag, arrived_quantities, pass_qty: nil)
    plan = engine_issue("INBOUND_REGISTER", "P#{tag}",
                        arrived_quantities.map { |q| { product_id: 1, plan_base_qty: q } }, doc_no: "P#{tag}")
    arrival = engine_issue("ARRIVAL_REGISTER", "A#{tag}",
                           arrived_quantities.each_with_index.map do |q, i|
                             { inbound_line_id: plan[i], actual_product_id: 1, lot_id: nil, arrived_base_qty: q }
                           end, doc_no: "A#{tag}", dock_location_id: 1)
    inspection = engine_issue("INSPECTION_REGISTER", "I#{tag}",
                              arrived_quantities.each_with_index.map do |q, i|
                                passed = pass_qty || q
                                { arrival_line_id: arrival[i], portion_no: 1, pass_qty: passed, fail_qty: q - passed }
                              end)
    arrival.zip(inspection).map { |a, i| { arrival_line_id: a, inspection_id: i } }
  end

  def receipt_body(key, lines, source_id: key, effective_date: BUSINESS_DAY)
    { request_key: key, source_id: source_id, effective_date: effective_date, lines: lines }
  end

  def table_snapshot
    db = ActiveRecord::Base.connection
    db.tables.sort.to_h { |t| [t, db.select_rows("SELECT * FROM #{db.quote_table_name(t)} ORDER BY rowid")] }
  end

  # [command_receipt, receipt, receipt_line, work_event, stock_ledger] row counts.
  def business_counts
    [BusinessEngine::CommandReceipt, BusinessEngine::Receipt, BusinessEngine::ReceiptLine,
     BusinessEngine::WorkEvent, BusinessEngine::StockLedger].map(&:count)
  end

  def assert_invariants_clean
    INVARIANT_VIEWS.each do |view|
      assert_equal 0, ActiveRecord::Base.connection.select_value("SELECT count(*) FROM #{view}"), "#{view} must be empty"
    end
  end
end
