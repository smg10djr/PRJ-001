require "test_helper"
require_relative "../../support/proposal_support"

# LLM-02 screens: LLM-T08 (what is shown for comparison) and T16 (POST only, CSRF, markup, caching, framing).
# Expected quantities are written by hand.
class Ui::ProposalScreenTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include ProposalSupport

  setup { setup_proposals! }

  def open_page(row = nil) = get(row ? "/ui/proposals/#{row[:proposal_id]}" : "/ui/proposals", headers: MODERN)
  def code = css_select("#proposal_error .badge").first&.text
  def table(caption) = css_select("table").find { |t| t.at_css("caption").text.start_with?(caption) }
  def cells(caption) = table(caption).css("tbody tr").map { |tr| tr.css("th,td").map { |c| c.text.strip } }
  def buttons = css_select("#proposal_actions button").map(&:text)
  def exec(sql) = ActiveRecord::Base.connection.execute(sql)

  # Three lines: two of the same plan line, one of another product in another unit.
  def mixed_proposal
    exec("INSERT INTO product(product_id,product_code,base_uom,name) VALUES (2,'BX2','BOX','<script>alert(1)</script>상자')")
    second = engine_issue("INBOUND_REGISTER", "PLAN2", [{ product_id: 2, plan_base_qty: 5 }], doc_no: "ASN-2", source_party_id: 3).first
    arrive_directly("20", 20)
    line = ->(plan, product, lot, qty) { { "inbound_line_id" => plan, "actual_product_id" => product, "lot_id" => lot, "arrived_base_qty" => qty } }
    [propose("MIX", lines: [line.(@plan_line, 1, 1, "10"), line.(@plan_line, 1, nil, "0.5"), line.(second, 2, nil, 5)]), second]
  end

  test "T08 lines, sums per plan line and totals per unit, with the values the server looked up" do
    row, second = mixed_proposal
    lot = Wms::Sql.value("SELECT lot_no FROM lot WHERE lot_id=1") || "1"
    login_as "demo-operator"
    open_page(row)
    assert_response :ok
    assert_equal [["1", "ASN-DEMO-01 1행", "NB01", "노트북", lot.to_s, "10.000", "EA"], ["2", "ASN-DEMO-01 1행", "NB01", "노트북", "없음", "0.500", "EA"],
                  ["3", "ASN-2 1행", "BX2", "<script>alert(1)</script>상자", "없음", "5.000", "BOX"]], cells("도착 행")
    assert_equal [["ASN-DEMO-01 1행", @plan_line.to_s, "2", "100.000", "20.000", "10.500", "69.500", "EA"],
                  ["ASN-2 1행", second.to_s, "1", "5.000", "0.000", "5.000", "0.000", "BOX"]], cells("예정 대비 수량")
    assert_select "[data-role=line-count]", "3행"
    assert_select "[data-role=totals]", "10.500 EA · 5.000 BOX"
    assert_select "[data-role=ai-origin]", "AI가 제안함"
    facts = css_select("#proposal_facts div").to_h { |d| [d.at_css("dt").text, d.at_css("dd").text] }
    assert_equal ["demo-operator", "AI (MCP)", BUSINESS_DAY, "ARR-MIX", "1 W1", "1 A사(화주)", "3 공급업체", "입고장 1"],
                 facts.values_at("제안자", "경로", "업무일", "도착 문서 번호", "창고", "화주", "거래처", "도크")
    assert_equal ["도착 등록 확정", "제안 취소"], buttons
  end

  test "T16 markup in master data is text, the internal key is nowhere, and the page cannot be cached or framed" do
    row, = mixed_proposal
    login_as "demo-operator"
    [row, nil].each do |target|
      open_page(target)
      refute_includes response.body, "<script>alert"
      refute_includes response.body, row[:request_key]
      assert_equal ["no-store", "DENY", "frame-ancestors 'none'"], response.headers.values_at("Cache-Control", "X-Frame-Options", "Content-Security-Policy")
    end
    get "/ui/stock", headers: MODERN
    assert_nil response.headers["Content-Security-Policy"], "other screens keep their headers"
  end

  test "T16 reading changes nothing, in any state" do
    rows = %w[A B C].map { |tag| propose(tag, qty: "1") }
    confirm(rows[0])
    cancel(rows[1])
    login_as "demo-operator"
    before = snapshot
    [nil, *rows].each { |row| open_page(row) }
    restart_server!
    [nil, *rows].each { |row| open_page(row) }
    assert_select "[data-proposal-status=CANCELLED]", "서버 재기동으로 종료"
    assert_equal before, snapshot
  end

  test "T16 with CSRF on: only a same-origin POST with the form token of the page works" do
    row = propose
    other = propose("002")
    login_as "demo-operator"
    ActionController::Base.allow_forgery_protection = true
    open_page(row)
    form = css_select("form[action='/ui/proposals/#{row[:proposal_id]}/confirm']").first
    token = form.at_css("input[name=authenticity_token]")["value"]
    press("confirm", row[:proposal_id])
    assert_response 422
    press("confirm", row[:proposal_id], params: { authenticity_token: token }, headers: { "Origin" => "http://evil.example" })
    assert_response 422
    assert_equal [0, "PENDING"], [arrived.to_i, state(row).first]
    press("confirm", row[:proposal_id], params: { authenticity_token: token }, headers: { "Origin" => "http://www.example.com" })
    assert_response :see_other
    assert_equal [30, "PENDING"], [arrived.to_i, state(other).first]
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  test "a confirm leads to the result page; opening it again shows the same and offers no button" do
    row = propose
    login_as "demo-operator"
    press("confirm", row[:proposal_id])
    follow_redirect!(headers: MODERN.dup)
    assert_select "#proposal_notice", /도착 등록이 완료됐습니다/
    arrival = Wms::Sql.value("SELECT arrival_id FROM arrival")
    2.times do
      assert_select "[data-proposal-status=CONFIRMED]", "등록 완료"
      assert_select "#proposal_result", /도착 번호 #{arrival} /
      assert_empty buttons
      open_page(row)
    end
    assert_select "#proposal_notice", 0
    assert_equal 30, arrived
  end

  test "a changed basis shows before and after, and no confirm button, before and after pressing" do
    row = propose
    login_as "demo-operator"
    open_page(row)
    assert_equal ["도착 등록 확정", "제안 취소"], buttons
    arrive_directly("other", 40)
    open_page(row)
    assert_equal [["기존 도착", "예정 줄 #{@plan_line}", "0.000", "40.000"]], cells("바뀐 값")
    assert_equal ["제안 취소"], buttons
    assert_equal ["PENDING", nil], state(row), "opening the page does not end it"
    press("confirm", row[:proposal_id]) # the button of a page opened earlier
    assert_equal [409, "PROPOSAL_CHANGED"], [response.status, code]
    assert_equal "no-store", response.headers["Cache-Control"], "also on a failure page"
    assert_select "[data-proposal-status=CANCELLED]", "기준 변경으로 종료"
    assert_equal [["기존 도착", "예정 줄 #{@plan_line}", "0.000", "40.000"]], cells("바뀐 값")
    assert_empty buttons
    assert_equal 40, arrived
  end

  test "every compared value has a before and an after; anything else is one more row, never dropped" do
    login_as "demo-operator"
    plan = "예정 줄 #{@plan_line}"
    lot = Wms::Sql.value("SELECT lot_no FROM lot WHERE lot_id=1")
    { "UPDATE product SET name='새 이름' WHERE product_id=1" => ["상품명", "1행", "노트북", "새 이름"],
      "UPDATE product SET product_code='NEW' WHERE product_id=1" => ["상품코드", "1행", "NB01", "NEW"],
      "UPDATE product SET base_uom='BOX' WHERE product_id=1" => %w[단위 1행 EA BOX],
      "UPDATE lot SET lot_no='L-NEW' WHERE lot_id=1" => ["LOT", "1행", lot, "L-NEW"],
      "UPDATE location SET location_type='STAGING' WHERE location_id=1" => ["도크 유형", "", "입고장", "출고 준비"],
      "UPDATE inbound_line SET plan_base_qty=90 WHERE inbound_line_id=#{@plan_line}" => ["예정 수량", plan, "100.000", "90.000"],
      "UPDATE inbound_line SET revision_no=revision_no+1 WHERE inbound_line_id=#{@plan_line}" => ["예정 개정", plan, "1", "2"],
      "UPDATE inbound_order SET doc_no='ASN-NEW'" => ["예정 문서", plan, "ASN-DEMO-01", "ASN-NEW"] }.each do |sql, expected|
      assert_equal [expected], changes_after(sql), sql
    end
    supplier = "UPDATE inbound_order SET source_party_id=3"
    assert_equal [["거래처", plan, "", "공급업체"], ["그 밖의 기준 값", "", "", ""]], changes_after(supplier)
    mixed = ["UPDATE inbound_line SET product_id=2 WHERE inbound_line_id=#{@plan_line}", "UPDATE product SET name='새 이름' WHERE product_id=1"]
    exec("INSERT INTO product(product_id,product_code,base_uom,name) VALUES (2,'BX2','BOX','상자')")
    assert_equal [["상품명", "1행", "노트북", "새 이름"], ["그 밖의 기준 값", "", "", ""]], changes_after(*mixed)
    configure_wms(business_day_provider: -> { "2026-12-16" })
    assert_equal [["업무일", "", BUSINESS_DAY, "2026-12-16"]], changes_after
  end

  # The table a person would see after the statements, which are then undone.
  def changes_after(*sql)
    row = @compared ||= propose("compared")
    ActiveRecord::Base.transaction do
      sql.each { |text| exec(text) }
      open_page(row)
      @rows = cells("바뀐 값")
      raise ActiveRecord::Rollback
    end
    @rows
  end

  test "a value that came back does not reopen the proposal; one stored before LLM-02 shows no invented change" do
    row = propose
    login_as "demo-operator"
    exec("UPDATE product SET name='새 이름' WHERE product_id=1")
    press("confirm", row[:proposal_id])
    old = JSON.parse(row[:preview_json])
    old["plans"].each { |plan| %w[doc_no doc_line_no source_party_id source_party_name].each { |key| plan.delete(key) } }
    exec("UPDATE llm_proposal SET preview_json=#{ActiveRecord::Base.connection.quote(JSON.generate(old))}")
    open_page(row)
    assert_equal [["상품명", "1행", "노트북", "새 이름"]], cells("바뀐 값 (현재 값과 비교")
    assert_equal "기록 없음", cells("도착 행").first[1]
    assert_select "#proposal_facts dd", "기록 없음"
    exec("UPDATE product SET name='노트북' WHERE product_id=1")
    open_page(row)
    assert_select "[data-proposal-status=CANCELLED]", "기준 변경으로 종료"
    assert_empty buttons
  end

  test "a used document number or a closed day is told before pressing, without a confirm button" do
    row = propose
    login_as "demo-operator"
    exec("UPDATE be_period SET status='CLOSED'")
    open_page(row)
    assert_select "#proposal_blocked .badge", "CLOSED"
    assert_equal ["제안 취소"], buttons
    exec("UPDATE be_period SET status='OPEN'")
    second = engine_issue("INBOUND_REGISTER", "PLAN2", [{ product_id: 1, plan_base_qty: 5 }], doc_no: "ASN-2").first
    engine_issue("ARRIVAL_REGISTER", "USED", [{ inbound_line_id: second, actual_product_id: 1, lot_id: 1, arrived_base_qty: 1 }],
                 doc_no: "ARR-001", dock_location_id: 1)
    open_page(row)
    assert_select "#proposal_blocked", /다른 번호로 다시 제안/
    assert_equal ["제안 취소"], buttons
    press("confirm", row[:proposal_id])
    assert_equal [409, "DOCUMENT_CONFLICT"], [response.status, code]
    assert_select "#proposal_blocked", 0
    assert_equal ["제안 취소"], buttons
  end

  test "a failure shows the state after the race, not the row read at the start of the request" do
    row = propose
    login_as "demo-operator"
    real = Wms::Proposals.method(:cancel)
    # the request has read the row once when another connection confirms it
    raced = lambda do |who, id|
      Wms::Proposals.find(who, id)
      assert_equal :ok, result_of(on_connection(:other) { confirm(row) }).first
      real.call(who, id)
    end
    Wms::Proposals.stub(:cancel, raced) { press("cancel", row[:proposal_id]) }
    assert_equal [409, "PROPOSAL_CONFIRMED"], [response.status, code]
    assert_select "[data-proposal-status=CONFIRMED]", 1
    assert_empty buttons
    assert_nil table("바뀐 값")

    row = propose("002", qty: "1")
    lost = lambda do |*, **|
      result_of(on_connection(:other) { cancel(row) })
      raise ActiveRecord::StatementTimeout, "x"
    end
    Wms::EngineGateway.stub(:arrival_register, lost) { press("confirm", row[:proposal_id], params: { rechecked: box_of(row) }) } # 30 arrived above
    assert_equal [503, "BUSY"], [response.status, code]
    assert_select "[data-proposal-status=CANCELLED]", "직접 취소함"
    assert_empty buttons
  end

  test "the advice fits the button and the fault" do
    row = propose
    login_as "demo-operator"
    fail_with = ->(error) { ->(*, **) { raise error } }
    Wms::Proposals.stub(:cancel, fail_with.(ActiveRecord::StatementTimeout.new("x"))) { press("cancel", row[:proposal_id]) }
    assert_select "#proposal_error", /취소를 다시 누르세요/
    Wms::Proposals.stub(:confirm, fail_with.(Wms::ProposalError.new("PROPOSAL_BROKEN"))) { press("confirm", row[:proposal_id]) }
    assert_equal 500, response.status
    assert_select "#proposal_error", /관리자에게/
  end

  test "times are those of the proposal, in the list and on the page; an id of another form is 404" do
    login_as "demo-operator"
    made = Time.zone.local(2026, 12, 15, 9, 7, 5)
    ms = (made.to_f * 1000).to_i
    travel_to(made) do
      at_ms(ms) do
        row = propose
        login_as "demo-operator"
        open_page
        assert_equal ["2026-12-15 09:07", "2026-12-15 09:37"], cells("내 제안").first.last(2)
        open_page(row)
        facts = css_select("#proposal_facts div").to_h { |d| [d.at_css("dt").text, d.at_css("dd").text] }
        assert_equal ["2026-12-15 09:07:05", "2026-12-15 09:37:05"], facts.values_at("제안 시각", "만료 시각")
        ["%00", "1", "#{row[:proposal_id]}x"].each do |id|
          get "/ui/proposals/#{id}", headers: MODERN
          assert_equal [404, "NOT_FOUND"], [response.status, code], id
        end
      end
    end
  end

  test "expired and cancelled proposals say so and offer nothing" do
    late = propose("late")
    gone = propose("gone")
    cancel(gone)
    at_ms(late[:expires_at]) do
      login_as "demo-operator"
      open_page(late)
      assert_select "[data-proposal-status=EXPIRED]", "시간 만료"
      assert_empty buttons
      open_page(gone)
      assert_select "[data-proposal-status=CANCELLED]", "직접 취소함"
      assert_empty buttons
      press("confirm", late[:proposal_id])
      assert_equal [410, "PROPOSAL_EXPIRED"], [response.status, code]
    end
  end

  test "the list holds the user's own proposals, live ones first, and the menu counts the live ones" do
    done = propose("done")
    confirm(done)
    live = propose("live", qty: "1")
    propose("other", name: "demo-manager", qty: "1")
    login_as "demo-operator"
    open_page
    assert_equal [["확정 대기", "ARR-live", "1"], ["등록 완료", "ARR-done", "1"]], cells("내 제안").map { |c| c.values_at(1, 3, 6) }
    assert_equal ["/ui/proposals/#{live[:proposal_id]}", "/ui/proposals/#{done[:proposal_id]}"], css_select("table a").map { |a| a["href"] }
    assert_select "nav a[href='/ui/proposals']", "AI 제안 (1)"
    get "/ui", headers: MODERN
    assert_select "nav a[href='/ui/proposals']", "AI 제안 (1)"
    login_as "demo-viewer"
    open_page
    assert_select "nav a[href='/ui/proposals']", "AI 제안 (0)"
    assert_select "table", 0
  end

  test "another user, and the proposer without the permission, see no business value" do
    row = propose("SECRET")
    login_as "demo-manager"
    open_page(row)
    assert_equal [404, "NOT_FOUND"], [response.status, code]
    login_as "demo-operator"
    revoke!("demo-operator", "INBOUND")
    open_page(row)
    assert_equal [403, "DENIED"], [response.status, code]
    ["ARR-SECRET", "NB01", "30.000", "ASN-DEMO-01"].each { |value| refute_includes response.body, value }
    assert_equal 1, audits("DENIED").size
    press("confirm", row[:proposal_id])
    assert_equal [403, "DENIED"], [response.status, code]
    refute_includes response.body, "NB01"
    assert_equal 2, audits("DENIED").size, "one row for one refusal"
    open_page
    assert_equal ["권한 없음", "", "", ""], cells("내 제안").first[3..6]
    assert_select "table a", 0
    refute_includes response.body, "ARR-SECRET"
  end

  test "BUSY and a fault say that the result is unknown and show the state the proposal really has" do
    row = propose
    login_as "demo-operator"
    { ActiveRecord::StatementTimeout => [503, "BUSY"], ActiveRecord::StatementInvalid => [500, "DB_ERROR"] }.each do |error, expected|
      Wms::EngineGateway.stub(:sleep, nil) { BusinessEngine::Executor.stub(:call, ->(*, **) { raise error, "SELECT secret" }) { press("confirm", row[:proposal_id]) } }
      assert_equal expected, [response.status, code]
      assert_select "#proposal_error", /한 번만 등록됩니다/
      assert_select "[data-proposal-status=PENDING]", 1
      refute_includes response.body, "secret"
    end
    # committed, then the answer was lost: the same button brings the stored result
    engine = Wms::Proposals.method(:confirm)
    Wms::Proposals.stub(:confirm, ->(*a, **k) { engine.call(*a, **k); raise ActiveRecord::StatementInvalid, "lost" }) { press("confirm", row[:proposal_id]) }
    assert_equal 500, response.status
    assert_select "[data-proposal-status=CONFIRMED]", 1
    press("confirm", row[:proposal_id])
    assert_response :see_other
    assert_equal 30, arrived
  end

  test "a database fault while reading is the fixed fault page, menu included" do
    login_as "demo-operator"
    Wms::Sql.stub(:all, ->(*) { raise ActiveRecord::StatementInvalid, "SELECT secret" }) do
      Wms::Proposals.stub(:live_count, ->(*) { raise ActiveRecord::StatementInvalid, "x" }) { open_page }
    end
    assert_response 500
    assert_select "nav a[href='/ui/proposals']", "AI 제안"
    refute_includes response.body, "secret"
  end

  test "switched off: no menu and no page" do
    row = propose
    login_as "demo-operator"
    configure_wms(llm_propose: false)
    [nil, row].each do |target|
      open_page(target)
      assert_response :not_found
    end
    get "/ui", headers: MODERN
    assert_select "nav a[href='/ui/proposals']", 0
  end
end
