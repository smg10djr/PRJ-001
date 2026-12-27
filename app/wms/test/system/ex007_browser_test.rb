require_relative "application_system_test_case"

# MVP-S5 (docs/40-tasks/PRJ-001-MVP-S5.md): EX-007 STEP 01~20 typed into the screens of S1~S4 in a real browser.
# Every business command is a form submit. Only the accounts (demo seed) are prepared by test support. The judge is
# the engine reconciler of app/prj001/test/reconcile.rb, called as it is (compare_step after every step, compare_tables
# at the end); neither the comparer nor the expected data is copied or changed here.
#
# The hidden request key of a form is replaced by the EX007-nn key the reference data uses (decision 4). The product
# keeps issuing its own keys. The comparer reads the JSON result column back from the same database, so that column
# proves little by itself; the quantities and the 28 tables are the real check.
class Ex007BrowserTest < ApplicationSystemTestCase
  include WmsTestDatabase

  setup do
    @saved_admins = Rails.configuration.x.wms.account_admins
    @secret = SecureRandom.hex(16)
    Wms::Demo.seed_users!
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: @secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
    @lab = FullLab.new
    @lab.extend(SpreadReceiptResult)
  end

  teardown { Rails.configuration.x.wms.account_admins = @saved_admins }

  test "UI-DESIGN-01 shell, theme and outbound borders on desktop and mobile" do
    login_as "demo-operator"
    within("#wms-menu") { click_link "출고" }
    assert_selector "#wms-menu [aria-current=page]", text: "출고"
    find('button[aria-label="메뉴 열기 및 접기"]').click
    assert_operator menu_width, :<, 80 # UI-DESIGN-10: folded to icons on every screen
    find('button[aria-label="어두운 테마"]').click
    visit "/ui/outbound?new=1"
    assert_selector "html[data-theme=wms-dark]"
    [1400, 390].each do |width|
      page.current_window.resize_to(width, 900)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      assert_equal "1px solid", border_top("#outbound_order")
      assert_sheet width
    end
    visit "/ui/outbound" # the register dialog covers the menu button
    assert_selector "html[data-theme=wms-dark]"
    assert_no_selector "#wms-menu"
    find('button[aria-label="메뉴 열기 및 접기"]').click
    assert_selector "#wms-menu"
    find('button[aria-label="메뉴 닫기"]').click
    assert_no_selector "#wms-menu"
  ensure
    page.execute_script("localStorage.removeItem('wms-menu')")
    page.current_window.resize_to(1400, 1400)
  end

  test "UI-DESIGN-01 home follows the mockup: chart tabs, search window and no sideways scroll" do
    login_as "demo-operator"
    assert_selector "[data-stage=out-ship]"
    assert_no_selector "[data-stage=in-arrival]"
    click_button "입고"
    assert_selector "[data-stage=in-arrival]"
    assert_no_selector "[data-stage=out-ship]"
    find("body").send_keys([:control, "k"])
    find("input[aria-label=검색어]").set("보류")
    assert_selector "[data-shell-target=results] a", count: 1
    find("input[aria-label=검색어]").send_keys(:enter)
    assert_current_path "/ui/holds"
    visit "/ui"
    [1400, 390].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "home at #{width}px"
      assert page.evaluate_script("[...document.querySelectorAll('.wms-main .shadow')].every(e => getComputedStyle(e).borderTopWidth === '1px')")
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "UI-DESIGN-07 stock: the list opens the panel, a hold from the panel stays there, one border and no sideways scroll" do
    @lab.run(15) # storage 40 with 30 allocated, staging 20
    login_as "demo-operator"
    within("#wms-menu") { click_link "재고·가용량" }
    assert_selector ".stock-grid .ag-row", text: "출고 준비"
    assert_selector "#stock_tree a", text: "위치 2"
    find(".stock-grid .ag-row", text: "보관").click
    assert_selector "#stock_panel h3", text: "가용량 계산"
    fill_in "stock_hold_source_id", with: "HD-1"
    fill_in "stock_hold_hold_qty", with: "4"
    within("#stock_hold") { click_button "보류" }
    assert_selector "#stock_notice", text: "재고 보류 완료"
    assert_selector "#stock_panel dt + dd", text: "-4"
    assert_equal BigDecimal(6), Wms::Sql.value("SELECT raw_available FROM v_availability WHERE product_id=1").to_d
    [nil, "line=1&mode=product"].each do |query|
      visit "/ui/stock?#{query}"
      [1400, 390].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "stock #{query} at #{width}px"
        assert_sheet width
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "UI-DESIGN-09 stock: named menu that folds to icons, conditions behind the filter button" do
    @lab.run(15)
    login_as "demo-operator"
    within("#wms-menu") { click_link "재고·가용량" }
    assert_selector ".stock-grid .ag-row", count: 2
    assert_operator menu_width, :>, 200 # the names are in sight until the user folds the menu
    assert_selector "#wms-menu a", text: "예외 처리"
    assert page.evaluate_script("(([tabs, search]) => Math.abs(tabs.top + tabs.bottom - search.top - search.bottom) < 4 && tabs.right <= search.left)(['.wms-tabs', '[aria-label=\"전체 검색\"]'].map(s => document.querySelector(s).getBoundingClientRect()))"), "the tabs share the row of the search"
    assert_selector ".stock-grid .badge-staging", text: "출고 준비"
    assert_selector ".stock-grid .product-tile", count: 2
    find('button[aria-label="메뉴 열기 및 접기"]').click
    assert_operator menu_width, :<, 80
    assert_no_selector "#f_zone"
    click_button "필터"
    select "보관", from: "f_zone"
    within("#stock_filter") { click_button "조회" }
    assert_selector ".stock-grid .ag-row", count: 1, text: "보관"
    assert_no_selector "#f_zone"
    find('a[aria-label="구역 보관 조건 빼기"]').click
    assert_selector ".stock-grid .ag-row", count: 2
    choose_master "f_product_id", "NB01"
    assert_selector 'a[aria-label="상품 노트북 (NB01) 조건 빼기"]'
    assert_selector ".stock-grid .ag-row", count: 2
    visit "/ui/stock?warehouse_id=abc&owner_id=1"
    assert_selector "#f_warehouse_id[aria-invalid=true]" # a refused condition is not hidden
    assert_operator menu_width, :<, 80, "the folded menu stays folded"
    find("#wms-menu a[title=출고]").click # the rail
    assert_selector ".outbound-grid, #outbound_status_title", visible: :all
    assert_operator menu_width, :<, 80, "and on the other screens"
  ensure
    page.execute_script("localStorage.removeItem('wms-menu')")
  end

  test "UI-DESIGN-08 exceptions: the shortage goes from the order line to its count, one border and no sideways scroll" do
    @lab.run(13) # 50 of 80 picked
    login_as "demo-operator"
    visit "/ui/outbound"
    find(".outbound-grid .ag-row", text: "SO1").click
    click_link "되돌리기·취소"
    assert_selector ".exceptions-grid .ag-row", text: "SO1"
    within("#exceptions_panel") { click_link "부족 신고" }
    fill_in "exceptions_shortage_source_id", with: "PS-1"
    within("#exceptions_shortage") { click_button "부족 신고" }
    assert_selector "#exceptions_notice", text: "부족 신고를 마쳤습니다"
    assert_selector "#exceptions_panel h2", text: "위치 2 부족 실사"
    assert_selector ".exceptions-grid .ag-row", count: 1, text: "등록 대기"
    fill_in "exceptions_count_register_source_ref", with: "CNT-1"
    fill_in "exceptions_count_register_counted_qty", with: "12"
    within("#exceptions_count_register") { click_button "실사 등록" }
    assert_selector ".exceptions-grid .ag-row", text: "승인 대기"
    line = page.current_url[/line=\w+/]
    ["", line, "tab=undo&line=o#{Wms::Sql.value("SELECT max(outbound_line_id) FROM outbound_line")}"].each do |query|
      visit "/ui/exceptions?#{query}"
      assert_selector "#exceptions_panel" unless query.empty?
      [1400, 390].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "exceptions #{query} at #{width}px"
        assert_sheet width
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "UI-DESIGN-11 phone: the finished steps are folded, the form is in sight and its button is large; the search is one box" do
    @lab.run(13) # 50 of 80 picked
    login_as "demo-operator"
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 390, height: 844, deviceScaleFactor: 1, mobile: true)
    visit "/ui/outbound?line=#{Wms::Sql.value("SELECT max(outbound_line_id) FROM outbound_line")}&act=pick_execute"
    assert_selector "#outbound_pick_execute"
    assert_no_selector "li[data-step=order]"
    height, width, bottom = page.evaluate_script("(r => [r.height, r.width, r.bottom])(document.querySelector('#outbound_pick_execute [type=submit]').getBoundingClientRect())")
    assert_operator height, :>=, 48
    assert_operator width, :>, 250
    assert_operator bottom, :<=, 844, "the button is reached without scrolling"
    assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    find("label", text: "끝난 단계 4개").click
    assert_selector "li[data-step=order]", text: "지시"
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    page.refresh
    assert_selector "li[data-step=order]" # a wide screen shows every step
    assert_no_selector "label", text: "끝난 단계"

    visit "/ui/outbound"
    assert_no_selector "#outbound_search_party"
    fill_in "outbound_search_q", with: "없는 주문"
    find("#outbound_search_q").send_keys(:enter)
    assert_selector "#outbound_status_title ~ *", text: "조건에 맞는 자료가 없습니다."
    visit "/ui/outbound"
    click_button "필터"
    fill_in "outbound_search_doc", with: "so1"
    within("#outbound_filter") { click_button "조회" }
    assert_selector ".outbound-grid .ag-row", text: "SO1"
    find('a[aria-label="주문번호 so1 조건 빼기"]').click
    assert_current_path "/ui/outbound"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  # UI-DESIGN-09, 10: a screen is one bordered sheet (on a phone the whole window). On a wide screen the sheet scrolls, not the
  # page, and on a list-and-panel screen only the list and the panel scroll.
  def assert_sheet(width)
    assert_equal (width == 1400 ? "1px solid" : "0px solid"), border_top(".wms-main")
    return unless width == 1400

    assert page.evaluate_script("document.documentElement.scrollHeight <= innerHeight"), "no page scroll at 1400px"
    assert page.evaluate_script("(e => e.scrollHeight <= e.clientHeight)(document.querySelector('.wms-main'))"), "no sheet scroll at 1400px"
  end

  def border_top(selector) = page.evaluate_script("(s => s.borderTopWidth + ' ' + s.borderTopStyle)(getComputedStyle(document.querySelector(arguments[0])))", selector)

  def menu_width = page.evaluate_script("document.getElementById('wms-menu').offsetWidth")

  def login_as(name)
    visit "/ui/login"
    if page.current_path == "/ui"
      find('summary[aria-label="사용자 메뉴"]').click
      click_button "로그아웃"
      assert_current_path "/ui/login"
    end
    fill_in "subject", with: name
    fill_in "dev_secret", with: @secret
    click_button "로그인"
    assert_current_path "/ui"
  end

  # Opens the screen, types the given fields (others keep the value the form prefilled), swaps in the reference key,
  # submits and waits for the result. A refusal shows the alert; the test then stops with its text.
  def submit(path, form, key, fields, notice:)
    visit path
    fields.each { |name, value| put_in(find("##{form}_#{name}"), value) }
    page.execute_script("document.getElementById(arguments[0]).value = arguments[1]", "#{form}_request_key", key)
    page.execute_script("document.getElementById(arguments[0]).setAttribute('data-s5-old', '1')", form)
    within("##{form}") { find("button[type=submit]").click }
    wait_for_result(form, key)
    assert_selector "##{notice[:id]}", text: notice[:text]
    assert_no_selector "[role=alert]"
  end

  # A master is chosen from a select (U-02), other values are typed. The reference data gives the work to user 1, the disabled
  # system account, which the screen rightly does not offer; that option is added here, as the request key is swapped above.
  def put_in(field, value)
    return set_number(field, value) unless field.tag_name == "select"

    page.execute_script("arguments[0].add(new Option('1', '1'))", field) if field[:name] == "assigned_user_id"
    field.find("option[value='#{value}']").select_option
  end

  # Turbo swaps the page for the response, success (new form, new key) or refusal (same form with an alert). The old
  # form is marked before the click, so "the marked form is gone" means the response has arrived.
  def wait_for_result(form, key)
    assert_no_selector "[data-s5-old]", visible: :all, wait: Capybara.default_max_wait_time * 3
    flunk "#{form} #{key} refused: #{find("##{form} [role=alert]").text}" if page.has_css?("##{form} [role=alert]", wait: 0)
  end

  # Document commands keep it in be_doc_request, the others in command_receipt.
  def result_of(request_key)
    json = %w[be_doc_request command_receipt].filter_map do |table|
      Wms::Sql.value("SELECT result_data FROM #{table} WHERE request_key=?", request_key)
    end.first
    flunk "no stored result for #{request_key}" unless json
    JSON.parse(json)
  end

  # The receipt screen sends the "lines" form, as the API does, so the stored STEP 04 result is
  # {receipt_id, lines: [{receipt_line_id, event_id, line_no}]}. The reconciler reads event_id and receipt_line_id at the
  # top level (the single-line form the reference data uses), both from @results and from the stored result_data column.
  # Only a receipt result with exactly one line is spread up, and its shape is checked first. The reconciler and the
  # reference data stay as they are; every other result and the 28-table comparison are untouched.
  def self.spread_single_line(stored)
    raise "the receipt result has not exactly one line" unless stored["lines"].is_a?(Array) && stored["lines"].size == 1
    raise "the stored receipt result is not in the lines form" if stored.key?("event_id") || stored.key?("receipt_line_id")

    stored.except("lines").merge(stored["lines"].first)
  end

  module SpreadReceiptResult
    def convert(field, v, row)
      v = JSON.generate(Ex007BrowserTest.spread_single_line(JSON.parse(v))) if field == "result_data" && row["request_key"] == "EX007-04"
      super
    end
  end

  def done(step, request_key)
    stored = result_of(request_key)
    stored = self.class.spread_single_line(stored) if step == 4
    @lab.results[step] = stored
    @lab.compare_step(step)
  end

  test "S5-01 STEP 01~20 through the screens match the reference quantities at every step; S5-02 the 28 tables match after STEP 20" do
    login_as "demo-operator"
    @lab.compare_step(0)

    inbound = ->(form, key, fields, title, step = form.delete_prefix("inbound_")) do
      submit(inbound_form_path(step), form, key, fields, notice: { id: "inbound_notice", text: "#{title} 완료" })
    end
    inbound.("inbound_plan", "EX007-01", { doc_no: "IB1", source_party_id: "3", product_id: "1", plan_base_qty: "100" }, "1. 반입예정 등록")
    done(1, "EX007-01")
    inbound.("inbound_arrival", "EX007-02", { doc_no: "AR1", actual_product_id: "1", lot_id: "1", arrived_base_qty: "100" }, "2. 상품도착 등록")
    done(2, "EX007-02")
    inbound.("inbound_inspection", "EX007-03", { pass_qty: "90", fail_qty: "10" }, "3. 반입검수 등록")
    done(3, "EX007-03")
    inbound.("inbound_receipt", "EX007-04", { source_id: "E01", confirmed_qty: "90" }, "4. 반입확정")
    done(4, "EX007-04")
    inbound.("inbound_custody_return", "EX007-05", { return_qty: "10" }, "5. 미인수 반송")
    done(5, "EX007-05")

    putaway = ->(form, key, fields, title) { submit(putaway_form_path(form.delete_prefix("putaway_")), form, key, fields, notice: { id: "putaway_notice", text: "#{title} 완료" }) }
    putaway.("putaway_task", "TP1", { task_no: "TP1", assigned_user_id: "1", to_location_id: "2", request_qty: "90" }, "1. 적치지시 만들기")
    assert_selector ".putaway-grid .ag-row", text: "IB1"
    done(6, "TP1")
    putaway.("putaway_execute", "EX007-07", { source_id: "E02", move_qty: "60" }, "2. 적치 실행")
    done(7, "EX007-07")
    putaway.("putaway_execute", "EX007-08", { source_id: "E03", move_qty: "30" }, "2. 적치 실행")
    done(8, "EX007-08")

    outbound = ->(form, key, fields, title) { submit(outbound_form_path(form.delete_prefix("outbound_")), form, key, fields, notice: { id: "outbound_notice", text: "#{title} 완료" }) }
    outbound.("outbound_order", "EX007-09", { ship_to_party_id: "2", ext_order_no: "SO1", split_no: "1", product_id: "1", request_qty: "80" }, "1. 출고 지시")
    assert_selector ".outbound-grid .ag-row", text: "SO1"
    done(9, "EX007-09")
    outbound.("outbound_reserve", "EX007-10", { source_id: "E08", reserve_qty: "80" }, "2. 재고 예약")
    done(10, "EX007-10")
    outbound.("outbound_allocate", "EX007-11", { source_id: "E09", allocate_qty: "80" }, "3. 구획 할당")
    done(11, "EX007-11")
    outbound.("outbound_pick_task", "TK1", { task_no: "TK1", assigned_user_id: "1", to_location_id: "3", request_qty: "80" }, "4. 피킹지시 만들기")
    done(12, "TK1")
    outbound.("outbound_pick_execute", "EX007-13", { source_id: "E04", pick_qty: "50" }, "5. 피킹 실행")
    done(13, "EX007-13")
    outbound.("outbound_check", "EX007-14", { pass_qty: "50" }, "6. 출고 검수")
    done(14, "EX007-14")
    outbound.("outbound_ship", "EX007-15", { source_id: "E05", ship_qty: "30" }, "7. 출고 확정")
    done(15, "EX007-15")

    submit(holds_form_path("hold"), "holds_hold", "EX007-16", { source_id: "E10", hold_qty: "5", hold_reason: "RECALL_REVIEW" }, notice: { id: "holds_notice", text: "1. 재고 보류 완료" })
    done(16, "EX007-16")

    outbound.("outbound_pick_execute", "EX007-17", { source_id: "E06", pick_qty: "30" }, "5. 피킹 실행")
    done(17, "EX007-17")
    outbound.("outbound_check", "EX007-18", { pass_qty: "30" }, "6. 출고 검수")
    done(18, "EX007-18")
    outbound.("outbound_ship", "EX007-19", { source_id: "E07", ship_qty: "50" }, "7. 출고 확정")
    done(19, "EX007-19")

    submit(holds_form_path("release"), "holds_release", "EX007-20", { source_id: "E11" }, notice: { id: "holds_notice", text: "2. 보류 해제 완료" })
    done(20, "EX007-20")

    # S5-02
    sizes = @lab.compare_tables
    assert_equal 28, sizes.size
    assert_equal 78, sizes.values.sum
    assert_equal 11, sizes.fetch("WORK_EVENT")
    assert_equal 14, sizes.fetch("STOCK_LEDGER")
    assert_equal (0..20).to_a, @lab.trace.map(&:first)
  end
end
