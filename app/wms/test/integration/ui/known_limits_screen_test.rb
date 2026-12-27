require "test_helper"
require_relative "holds_screen_test"
require_relative "inbound_screen_test"

# MVP-LIM-01: tests for known limits (L-01~L-05). Every state is made through the screens and engine Actions
# (no SQL UPDATE or INSERT). Expected values are written by hand. The subclasses reuse the helpers of the screen
# tests; runnable_methods keeps the inherited tests from running a second time.
module KnownLimitsOwnTests
  def runnable_methods = super.select { |name| public_instance_methods(false).map(&:to_s).include?(name) }
end

# L-01 ~ L-03: refusals of the hold screen that the hold screen tests do not reach.
class Ui::KnownLimitsHoldsTest < Ui::HoldsScreenTest
  extend KnownLimitsOwnTests

  def staging_slice_id = Wms::Sql.value("SELECT s.slice_id FROM stock_slice s JOIN location l ON l.location_id=s.location_id WHERE l.location_type='STAGING' AND s.on_hand_qty > 0").to_s

  # Posts a form that the engine must refuse and checks status, code, kept input, kept key and no change in any business table.
  def assert_refused(step, status, code, submitted, *args, **post)
    hold_page
    before = table_snapshot.except("auth_audit")
    quantities = slice_quantities
    key = key_of_holds(step)
    post_hold(step, *args, key: key, **post)
    assert_response status, "#{code} #{alert_text}"
    assert_equal code, herror(step)
    assert_select "#holds_#{step}_error", /#{Regexp.escape(Ui::HoldsController::MESSAGES.fetch(code))}/
    submitted.each { |field, value| assert_equal value, hvalue(step, field.to_s), "#{code}: submitted #{field} is kept in the failed form" }
    assert_equal key, key_of_holds(step)
    assert_equal before, table_snapshot.except("auth_audit"), "#{code} changes no row"
    assert_equal quantities, slice_quantities
  end

  test "L-01 holding stock that waits in the staging location is refused HOLD_LOCATION, nothing changes, input and key kept" do
    login_as "demo-operator"
    stock_to_step_15!
    assert_equal 20, location_qty("STAGING")
    staging = staging_slice_id
    refute_equal slice_id, staging
    # A valid reason that is not the form default (RECALL_REVIEW) and a distinct slip number: the failed form must show both.
    assert_refused("hold", 422, "HOLD_LOCATION", { source_id: "L01-HOLD", slice_id: staging, hold_qty: "5", hold_reason: "LOT_REVIEW", effective_date: WmsTestDatabase::BUSINESS_DAY },
                   "5", "LOT_REVIEW", slice: staging, source_id: "L01-HOLD")
    assert_equal 0, count("stock_hold")
    assert_invariants_clean
  end

  test "L-02 releasing a PICK_SHORTAGE hold on the screen is refused COUNT_REQUIRED, the hold stays open, nothing changes" do
    login_as "demo-operator"
    stock_ready!
    %w[order reserve allocate pick_task].each { |step| do!(step, *({ "order" => [], "reserve" => ["80"], "allocate" => ["80"], "pick_task" => ["80"] }.fetch(step))) }
    do!("pick_execute", "70")
    line = Wms::Sql.value("SELECT outbound_line_id FROM outbound_line").to_i
    task = Wms::Sql.value("SELECT max(task_line_id) FROM warehouse_task_line").to_i
    # The shortage is made by the engine Action (the screen has no form for it): 10 of the 80 allocated are not there.
    hold = BusinessEngine::Executor.call("PICK_SHORTAGE", { request_key: "L02-S", source_id: "L02-S", effective_date: WmsTestDatabase::BUSINESS_DAY,
                                                            outbound_line_id: line, task_line_id: task, short_qty: 10 }, authorize: ->(_c, _s) { true })["hold_id"]
    assert_equal "PICK_SHORTAGE", Wms::Sql.value("SELECT hold_reason FROM stock_hold WHERE hold_id=?", hold)
    assert_nil Wms::Sql.value("SELECT released_at FROM stock_hold WHERE hold_id=?", hold)
    hold_page
    before = table_snapshot.except("auth_audit")
    key = key_of_holds("release")
    post_hold("release", key: key, hold: hold.to_s, source_id: "L02-REL")
    assert_response :unprocessable_entity, alert_text
    assert_equal "COUNT_REQUIRED", herror("release")
    assert_select "#holds_release_error", /#{Regexp.escape(Ui::HoldsController::MESSAGES.fetch("COUNT_REQUIRED"))}/
    assert_equal "L02-REL", hvalue("release", "source_id")
    assert_equal WmsTestDatabase::BUSINESS_DAY, hvalue("release", "effective_date")
    assert_equal hold.to_s, hvalue("release", "hold_id")
    assert_equal key, key_of_holds("release")
    assert_nil Wms::Sql.value("SELECT released_at FROM stock_hold WHERE hold_id=?", hold)
    assert_equal before, table_snapshot.except("auth_audit")
    assert_invariants_clean
  end

  # The engine takes the business day from the server (E1) and accepts only that day, so an earlier application date is
  # refused PERIOD_MISMATCH before RELEASE_DATE. RELEASE_DATE is reached only when the server's business day itself is
  # earlier than the hold date. The test makes that state the way app/prj001/test/restrictions_test.rb does: one
  # period row for the earlier day (BePeriod.create!, not stock data) and the server's business day provider set to it.
  test "L-03 releasing on a business day before the hold date is refused RELEASE_DATE, the hold stays open, nothing changes" do
    login_as "demo-operator"
    stock_to_step_15!
    hdo!("hold", "3")
    hdo!("hold", "2", "RECALL_REVIEW", "E12")
    assert_equal ["2026-12-15"], Wms::Sql.all("SELECT DISTINCT effective_date FROM work_event WHERE event_type='HOLD'").map { |r| r[:effective_date].to_s }
    older, newer = Wms::Sql.all("SELECT hold_id FROM stock_hold ORDER BY hold_id").map { |r| r[:hold_id].to_s }
    hold = older
    hold_page("release")
    assert_equal newer, hvalue("release", "hold_id"), "the form default is the hold made last"
    refute_equal newer, hold
    BusinessEngine::BePeriod.create!(business_day: Date.new(2026, 12, 14), status: "OPEN")
    configure_wms(business_day_provider: -> { "2026-12-14" })
    # The engine accepts only the server's business day as the application date, so the submitted date cannot differ from the
    # server default (also 2026-12-14 here); the slip number and the hold number
    # (the older of two open holds, not the form default, which is the newer one) are distinct from the defaults.
    assert_refused("release", 422, "RELEASE_DATE", { source_id: "L03-REL", effective_date: "2026-12-14", hold_id: hold }, source_id: "L03-REL", hold: hold)
    assert_equal hold, hvalue("release", "hold_id")
    assert_equal 2, count("stock_hold WHERE released_at IS NULL")
    assert_equal [40, 30, 5, 5], slice_quantities.first(4)
    assert_invariants_clean
  end
end

# L-04 and L-05: the receipt screen sends the single-line form of the engine; the API sends the "lines" form.
class Ui::KnownLimitsInboundTest < Ui::InboundScreenTest
  extend KnownLimitsOwnTests

  def ledger_rows = count("stock_ledger")

  test "L-04 the same receipt form sent again with the same key and content answers success, audited REPLAY_ALLOWED, one ledger row, on hand 90" do
    login_as "demo-operator"
    through_inspection!
    key = key_of("inbound_receipt")
    fields = receipt_fields("90")
    submit("receipt", "receipt", fields, key: key)
    assert_response :see_other
    assert_redirected_to %r{/ui/inbound\?line=\d+\z}
    follow_redirect!(headers: MODERN.dup)
    first_notice = css_select("#inbound_notice").text.squish
    assert_match(/4\. 반입확정 완료 · .*반입 번호 \d+/, first_notice)
    assert_equal [90, 1], [on_hand, ledger_rows]
    before = table_snapshot.except("auth_audit")
    assert_equal 0, count("auth_audit WHERE kind='REPLAY_ALLOWED'")
    submit("receipt", "receipt", fields, key: key)
    assert_response :see_other
    assert_redirected_to %r{/ui/inbound\?line=\d+\z}
    follow_redirect!(headers: MODERN.dup)
    assert_response :ok
    assert_equal first_notice, css_select("#inbound_notice").text.squish, "the replay shows the same receipt number as the first confirmation"
    assert_equal 1, count("auth_audit WHERE kind='REPLAY_ALLOWED' AND channel='UI'")
    assert_equal [90, 1], [on_hand, ledger_rows]
    assert_equal 1, count("stock_ledger WHERE on_hand_delta=90")
    assert_equal 1, count("receipt")
    assert_equal before, table_snapshot.except("auth_audit")
    assert_invariants_clean
  end

  def api_receipt(verifier, body)
    token = verifier.issue(sub: "demo-operator", exp: Time.now.to_i + 600)
    post "/api/v1/receipts", params: JSON.generate(body), headers: { "Content-Type" => "application/json", "Authorization" => "Bearer #{token}" }
  end

  def api_body(key, fields)
    { request_key: key, source_id: fields[:source_id], effective_date: fields[:effective_date],
      lines: [{ arrival_line_id: fields[:arrival_line_id].to_i, inspection_id: fields[:inspection_id].to_i, confirmed_qty: "90" }] }
  end

  # MVP-UNIFY-01: both paths send the lines form, so one request key can be used from the API and the screen.
  test "L-05 a receipt stored through the API lines form, sent again from the screen with the same key and content, answers the first result (REPLAY_ALLOWED), no second posting" do
    verifier = Wms::Auth::TestVerifier.new(secret: SecureRandom.hex(32), issuer: Wms::DevLogin::ISSUER, audience: "wms-test")
    configure_wms(verifier: verifier)
    login_as "demo-operator"
    through_inspection!
    key = key_of("inbound_receipt")
    fields = receipt_fields("90")
    api_receipt(verifier, api_body(key, fields))
    assert_response :ok, response.body
    api_result = response.parsed_body
    assert_equal [90, 1], [on_hand, ledger_rows]
    before = table_snapshot.except("auth_audit")
    assert_equal 0, count("auth_audit WHERE kind='REPLAY_ALLOWED' AND channel='UI'")

    page
    submit("receipt", "receipt", fields, key: key)
    assert_response :see_other
    assert_redirected_to %r{/ui/inbound\?line=\d+\z}
    follow_redirect!(headers: MODERN.dup)
    assert_response :ok
    line = api_result["lines"].first
    expected = "4. 반입확정 완료 · #{fields[:source_id]} · 확정 수량 90 · 반입 번호 #{api_result['receipt_id']} · 반입 줄 #{line['receipt_line_id']}" # U-05: no event number
    assert_equal expected, css_select("#inbound_notice").text.squish, "the screen shows the numbers of the first API result"
    assert_equal 1, count("auth_audit WHERE kind='REPLAY_ALLOWED' AND channel='UI'")
    assert_equal [90, 1], [on_hand, ledger_rows]
    assert_equal 1, count("receipt")
    assert_equal before, table_snapshot.except("auth_audit")
    assert_invariants_clean
  end

  test "L-05 a receipt confirmed on the screen, sent again through the API with the same key and content, answers 200 with the first JSON, no second posting" do
    verifier = Wms::Auth::TestVerifier.new(secret: SecureRandom.hex(32), issuer: Wms::DevLogin::ISSUER, audience: "wms-test")
    configure_wms(verifier: verifier)
    login_as "demo-operator"
    through_inspection!
    key = key_of("inbound_receipt")
    fields = receipt_fields("90")
    submit("receipt", "receipt", fields, key: key)
    assert_response :see_other
    stored = stored_result(key)
    assert_equal [90, 1], [on_hand, ledger_rows]
    before = table_snapshot.except("auth_audit")

    api_receipt(verifier, api_body(key, fields))
    assert_response :ok, response.body
    assert_equal stored, response.parsed_body
    assert_equal [90, 1], [on_hand, ledger_rows]
    assert_equal 1, count("receipt")
    assert_equal before, table_snapshot.except("auth_audit")
    assert_invariants_clean
  end
end
