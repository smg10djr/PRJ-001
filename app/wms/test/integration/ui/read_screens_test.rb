require "test_helper"
require_relative "../../support/read_api_support"

# P09-04 stage 2 IN04-U01, U02, U05~U07, U09, U10 and the refusal half of L11: the three read screens
# (/ui/stock, /ui/count-evidences, /ui/audit-events). Expected values are written by hand. Users of the screens are dev
# users (issuer urn:wms:dev, made through UserAdmin); the JSON side uses the usual test users with the same roles.
class Ui::ReadScreensTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include ReadApi

  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze
  PAIR = { warehouse_id: 1, owner_id: 1 }.freeze

  setup do
    setup_read_world!
    @dev_secret = SecureRandom.hex(16)
    configure_wms(dev_login: true, dev_login_secret: @dev_secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
    @dev = {}
    { "dvera" => %w[VIEWER], "dalice" => %w[COUNTER], "ddina" => %w[AUDITOR], "deve" => [] }.each do |name, roles|
      id = Wms::UserAdmin.create_user!(@admin, issuer: Wms::DevLogin::ISSUER, subject: name)
      @dev[name] = id
      roles.each { |role| Wms::UserAdmin.grant!(@admin, user_id: id, warehouse_id: 1, owner_id: 1, role: role) }
    end
    hold!                                   # slices 1..3, one open PICK_SHORTAGE hold on slice 2
    @e1 = new_evidence("S-1")               # PENDING
    @e2 = approved_evidence("S-2")          # APPROVED
    cancel_req(new_evidence("S-3"), as: "carl")
    @audit_start = audit_rows.size
    @state_before = read_state
  end

  teardown do
    assert_response_shapes!
    teardown_evidence_world!
  end

  def login_as(name)
    reset!
    post "/ui/login", params: { subject: name, dev_secret: @dev_secret }, headers: MODERN
    assert_redirected_to "/ui", "login of #{name}"
  end

  def screen(path, query = {}) = get("#{path}#{query.empty? ? '' : "?#{query.to_query}"}", headers: MODERN)
  def new_audit = audit_rows.drop(@audit_start)
  def state = css_select("#screen-state").first&.[]("data-screen-state")
  def table_rows = css_select("tbody tr").map { |tr| tr.css("th,td").map { |c| c.text.strip } }
  # Stock screen (UI-DESIGN-07): [slice id, location, zone, product code, lot, on hand, allocated, held, free, state] of every row.
  def stock_rows = css_select("[data-controller=board-grid] tbody tr").map { |tr| [tr.at_css("a[data-line]")["data-line"], *tr.css("th,td").map { |c| c.text.strip }.values_at(0, 1, 2, 4, 5, 6, 7, 8, 10)] }

  # --- S1 stock ----------------------------------------------------------------------------------------------------

  test "U01 S1 initial: a user of the pair sees its list at once, another user the form and a prompt without an audit row" do
    login_as "dvera"
    screen("/ui/stock")
    assert_response :ok
    assert_nil state
    assert_equal %w[3 2], stock_rows.map(&:first)
    assert_equal %w[1 1], css_select("#f_warehouse_id, #f_owner_id").map { |i| i["value"] }
    login_as "deve"
    screen("/ui/stock")
    assert_response :ok
    assert_equal "initial", state
    assert_select "table", 0
    assert_select "input[name=warehouse_id][required]"
    assert_equal [], new_audit
  end

  test "U01 S1 list: the slices of the pair with the availability of the product" do
    login_as "dvera"
    screen("/ui/stock", PAIR.merge(product_id: 1, show_empty: 1))
    assert_response :ok
    assert_nil state, "a list needs no state message"
    assert_equal [["3", "3", "출고 준비", "NB01", "LOT001", "70", "70", "-", "-", "-"], ["2", "2", "보관", "NB01", "LOT001", "20", "-", "10", "-", "실사 중"],
                  ["1", "1", "입고장", "NB01", "LOT001", "-", "-", "-", "-", "-"]], stock_rows
    assert_select "[data-role=available-qty]", "0.000"
    assert_select "[data-role=page-count]", "3건"
    assert_select "a[rel=next]", 0
    assert_select "[data-controller=board-grid]"
  end

  test "U01 S1 the grid carries the same rows as the table" do
    login_as "dvera"
    screen("/ui/stock", PAIR)
    grid = css_select("[data-board-grid-target=grid]").first
    rows = JSON.parse(grid["data-rows"])
    columns = JSON.parse(grid["data-columns"])
    assert_equal %w[location zone code name lot on allocated held free mix status], columns.map { |c| c["field"] }
    assert_equal [%w[3 70 70 0 0], %w[2 20 0 10 0]], rows.map { |row| row.values_at("id", "on", "allocated", "held", "free").map(&:to_s) }
    assert_equal stock_rows.map { |row| row.first(5) }, rows.map { |row| row.values_at("id", "location", "zone", "code", "lot").map(&:to_s) }
    assert_equal [%w[0.0 70.0 0.0 0.0], %w[0.0 0.0 10.0 10.0]], rows.map { |row| row["mix"] }
  end

  test "UI-DESIGN-11 damaged stock is never shown as free: not in the list, the panel, the product view or the home page" do
    login_as "dvera"
    ActiveRecord::Base.connection.execute("INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status,on_hand_qty,allocated_qty,updated_at) " \
                                          "SELECT 90,warehouse_id,owner_id,product_id,location_id,lot_id,'DAMAGED',30,0,updated_at FROM stock_slice WHERE slice_id=2")
    screen("/ui/stock", PAIR.merge(line: 90))
    assert_equal ["90", "2", "보관", "NB01", "LOT001", "30", "-", "-", "-", "파손"], stock_rows.first
    row = JSON.parse(css_select("[data-board-grid-target=grid]").first["data-rows"]).first
    assert_equal ["bad", %w[0.0 0.0 0.0 30.0]], row.values_at("tone", "mix")
    assert_select "#stock_panel tbody tr", /파손.*가용 제외 30/m
    assert_select "#stock_hold", 0
    screen("/ui/stock", PAIR.merge(mode: "product"))
    row = JSON.parse(css_select("[data-board-grid-target=grid]").first["data-rows"]).first
    assert_equal BigDecimal(row["on"].to_s), row["mix"].sum { |part| BigDecimal(part) }
    assert_equal BigDecimal(row["wait"].to_s), BigDecimal(row["mix"].last)
    assert_operator BigDecimal(row["wait"].to_s), :>=, 30
    get "/ui", headers: MODERN
    assert_equal ["보관", "50", "0", "10", "0", "40"], css_select("[data-role=zones] tbody tr")[1].css("th,td").map { |c| c.text.strip }.values_at(0, 2, 3, 4, 5, 6)
  end

  test "U01 S1 next page: the link keeps the conditions and moves the cursor" do
    login_as "dvera"
    screen("/ui/stock", PAIR.merge(limit: 2, product_id: 1, show_empty: 1))
    assert_equal 2, table_rows.size
    link = css_select("a[rel=next]").first
    assert_equal "/ui/stock?before_id=2&limit=2&owner_id=1&product_id=1&show_empty=1&warehouse_id=1", link["href"].split("?").then { |p, q| "#{p}?#{q.split('&').sort.join('&')}" }
    get link["href"], headers: MODERN
    assert_equal [["1", "1", "입고장", "NB01", "LOT001", "-", "-", "-", "-", "-"]], stock_rows
    assert_select "a[rel=next]", 0
    assert_select "[data-role=last-page]"
  end

  test "U01 S1 a slice with nothing on hand, allocated or held is listed only on request" do
    login_as "dvera"
    screen("/ui/stock", PAIR)
    assert_equal %w[3 2], stock_rows.map(&:first)
    assert_select "#f_show_empty[type=checkbox]:not([checked])"
    screen("/ui/stock", PAIR.merge(show_empty: 1))
    assert_equal %w[3 2 1], stock_rows.map(&:first)
    assert_select "#f_show_empty[checked]"
  end

  test "U01 S1 empty and a product without a control row" do
    login_as "dvera"
    screen("/ui/stock", PAIR.merge(product_id: 999))
    assert_response :ok
    assert_equal "empty", state
    assert_select "[data-role=availability]", 0
    assert_select ".badge", text: "NOT_FOUND"
  end

  test "U01 S1 invalid input: 400, a fixed message, the fields point at it, nothing is echoed" do
    login_as "dvera"
    screen("/ui/stock", { warehouse_id: "abc<script>", owner_id: 1 })
    assert_response :bad_request
    assert_equal "invalid", state
    assert_select ".badge", text: "ID"
    assert_select "#f_warehouse_id[aria-describedby~=screen-state][aria-invalid=true]"
    refute_includes response.body, "<script>"
    screen("/ui/stock", { owner_id: 1 })
    assert_response :bad_request
    assert_select ".badge", text: "FIELDS"
    screen("/ui/stock", PAIR.merge(limit: 201))
    assert_select ".badge", text: "LIMIT"
    screen("/ui/stock", PAIR.merge(bogus: 1))
    assert_select ".badge", text: "UNKNOWN_PARAM"
    refute_includes response.body, "bogus"
    assert_equal [], new_audit
  end

  test "U01 S1 blank optional fields are not given" do
    login_as "dvera"
    get "/ui/stock?warehouse_id=1&owner_id=1&product_id=&location_id=&limit=&show_empty=1", headers: MODERN
    assert_response :ok
    assert_equal 3, table_rows.size
  end

  test "U01 S1 denied: 403, one DENIED row of channel UI for the dev user" do
    login_as "deve"
    screen("/ui/stock", PAIR)
    assert_response :forbidden
    assert_equal "denied", state
    assert_select "table", 0
    row = new_audit.last
    assert_equal ["DENIED", "STOCK_READ", "DENY", "NO_GRANT", "UI", @dev["deve"], 1, 1],
                 row.values_at(:kind, :action_code, :decision, :reason_code, :channel, :actor_id, :warehouse_id, :owner_id)
    assert_equal 1, new_audit.size
  end

  test "U01 S1 server fault: 500 with a fixed message and no exception text" do
    login_as "dvera"
    Wms::StockQuery.stub(:slices, ->(**) { raise ActiveRecord::StatementInvalid, "SELECT leaked-sql FROM stock_slice" }) do
      screen("/ui/stock", PAIR)
    end
    assert_response :internal_server_error
    assert_equal "fault", state
    assert_includes response.body, "처리 중 오류가 발생했습니다."
    refute_includes response.body, "leaked-sql"
    refute_includes response.body, "StatementInvalid"
  end

  # --- S2 evidences -----------------------------------------------------------------------------------------------

  test "U01 S2 list: every state newest first, shown only" do
    login_as "dalice"
    screen("/ui/count-evidences", PAIR)
    assert_response :ok
    assert_equal 3, table_rows.size
    assert_equal %w[취소됨 승인됨] + ["승인 대기"], table_rows.map { |r| r[2] } # U-04: names, not the codes of the API
    assert_equal ["노트북 (NB01)"], table_rows.map { |r| r[3] }.uniq
    assert_match(/\A\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\z/, table_rows.first[11])
    expected = Wms::Sql.all("SELECT evidence_id FROM count_evidence WHERE warehouse_id=1 AND owner_id=1 ORDER BY evidence_id DESC").map { |r| r[:evidence_id] }
    assert_equal expected, table_rows.map { |r| r[0].to_i }
    screen("/ui/count-evidences", PAIR.merge(status: "PENDING"))
    assert_equal [[@e1.to_s, "부족 실사", "승인 대기"]], table_rows.map { |r| r.first(3) }
  end

  test "U01 S2 states: initial, empty, invalid, denied for a VIEWER-only user, next page" do
    login_as "dalice"
    screen("/ui/count-evidences")
    assert_equal "initial", state
    assert_equal %w[1 1], %w[warehouse_id owner_id].map { |name| css_select("#f_#{name}").first["value"] }
    assert_equal ["전체", "승인 대기", "승인됨", "취소됨", "확정됨"], css_select("#f_status option").map(&:text)
    screen("/ui/count-evidences", PAIR.merge(purpose_code: "MISSING"))
    assert_equal "empty", state
    screen("/ui/count-evidences", PAIR.merge(status: "pending"))
    assert_response :bad_request
    assert_select ".badge", text: "STATUS"
    screen("/ui/count-evidences", PAIR.merge(limit: 1))
    assert_select "a[rel=next]"
    login_as "dvera"
    screen("/ui/count-evidences", PAIR)
    assert_response :forbidden
    assert_equal "EVIDENCE_LIST", new_audit.last[:action_code]
    assert_equal "UI", new_audit.last[:channel]
  end

  # --- S3 audit ---------------------------------------------------------------------------------------------------

  test "U01 S3 list, filters, invalid and denied" do
    login_as "ddina"
    screen("/ui/audit-events", PAIR)
    assert_response :ok
    expected = audit_rows.select { |r| r[:warehouse_id] == 1 && r[:owner_id] == 1 }.map { |r| r[:audit_id] }.sort.reverse.first(50)
    assert_equal expected, table_rows.map { |r| r[0].to_i }
    screen("/ui/audit-events", PAIR.merge(kind: "APPROVAL_COMMITTED"))
    assert_equal [@e2], audit_rows("APPROVAL_COMMITTED").map { |r| r[:evidence_id] }
    assert_equal ["실사 승인"], table_rows.map { |r| r[2] }.uniq
    screen("/ui/audit-events", PAIR.merge(kind: "NOPE"))
    assert_response :bad_request
    assert_select ".badge", text: "KIND"
    screen("/ui/audit-events", PAIR.merge(from: "2026-13-18"))
    assert_select ".badge", text: "DATE"
    screen("/ui/audit-events", PAIR.merge(limit: 1))
    assert_select "a[rel=next]"
    login_as "dalice"
    screen("/ui/audit-events", PAIR)
    assert_response :forbidden
    assert_equal ["AUDIT_READ", "UI"], new_audit.last.values_at(:action_code, :channel)
  end

  test "U-04 a day on the audit screen is a Korean day, both ends included; the JSON API keeps UTC instants" do
    login_as "ddina"
    db = ActiveRecord::Base.connection
    id = audit_rows.select { |r| r[:warehouse_id] == 1 && r[:owner_id] == 1 }.last[:audit_id]
    { "2026-12-17T15:00:00Z" => true, "2026-12-18T14:59:59Z" => true, "2026-12-17T14:59:59Z" => false, "2026-12-18T15:00:00Z" => false }.each do |instant, shown|
      db.execute("UPDATE auth_audit SET occurred_at=#{Time.iso8601(instant).to_i * 1000} WHERE audit_id=#{id}")
      screen("/ui/audit-events", PAIR.merge(from: "2026-12-18", to: "2026-12-18"))
      assert_response :ok
      assert_equal shown, table_rows.any? { |r| r[0].to_i == id }, instant
    end
    screen("/ui/audit-events", PAIR.merge(from: "2026-12-01", to: "2026-12-31"))
    assert_response :ok, "31 days"
    screen("/ui/audit-events", PAIR.merge(from: "2026-12-01", to: "2027-01-01"))
    assert_select ".badge", text: "RANGE"
  end

  # --- all screens ------------------------------------------------------------------------------------------------

  test "U02 and U05 without a session, or with only the shared API token, a screen goes to the login page" do
    %w[/ui/stock /ui/count-evidences /ui/audit-events].each do |path|
      reset!
      screen(path, PAIR)
      assert_redirected_to "/ui/login"
      assert_equal "", response.body.gsub(/<[^>]+>/, "").strip.sub(/\AYou are being redirected\.?\z/, "")
      get "#{path}?#{PAIR.to_query}", headers: MODERN.merge("Authorization" => "Bearer #{WmsTestDatabase::TOKEN}")
      assert_redirected_to "/ui/login"
      get "#{path}?#{PAIR.to_query}", headers: MODERN.merge("Authorization" => "Bearer #{token_for('vera')}")
      assert_redirected_to "/ui/login"
    end
  end

  test "U06 the screen and the JSON API show the same rows for the same conditions" do
    login_as "dvera"
    screen("/ui/stock", PAIR.merge(limit: 2))
    html = JSON.parse(css_select("[data-board-grid-target=grid]").first["data-rows"]).map { |row| [row["id"], row["location"].to_i, *row.values_at("on", "allocated", "held").map(&:to_d)] }
    read_get(SLICES, PAIR.merge(limit: 2), as: "vera")
    json = response.parsed_body["slices"].map { |s| [s["slice_id"], s["location_id"], *s.values_at("on_hand_qty", "allocated_qty", "hold_qty").map(&:to_d)] }
    assert_equal json, html

    login_as "dalice"
    screen("/ui/count-evidences", PAIR.merge(status: "APPROVED"))
    html = table_rows.map { |r| r.first(3) }
    read_get(EVIDENCES, PAIR.merge(status: "APPROVED"), as: "alice")
    names = { "SHORTAGE_COUNT" => "부족 실사", "APPROVED" => "승인됨" }
    json = response.parsed_body["evidences"].map { |e| [e["evidence_id"].to_s, names.fetch(e["purpose_code"]), names.fetch(e["status"])] }
    assert_equal json, html

    login_as "ddina"
    screen("/ui/audit-events", PAIR.merge(limit: 5))
    html = table_rows.map { |r| r.first(3) }
    read_get(AUDIT, PAIR.merge(limit: 5), as: "dina")
    names = { "REGISTERED" => "실사 등록", "APPROVAL_COMMITTED" => "실사 승인", "CANCELLED" => "실사 취소", "GRANTED" => "역할 부여", "DENIED" => "거절", "REVOKED" => "역할 회수" }
    json = response.parsed_body["events"].map { |e| [e["audit_id"].to_s, (Time.iso8601(e["occurred_at"]) + 9 * 3600).strftime("%Y-%m-%d %H:%M:%S"), names.fetch(e["kind"])] }
    assert_equal json, html
  end

  test "U07 no write form on any screen, only the query form and the logout" do
    { "dvera" => "/ui/stock", "dalice" => "/ui/count-evidences", "ddina" => "/ui/audit-events" }.each do |user, path|
      login_as user
      [{}, PAIR].each do |query|
        screen(path, query)
        forms = css_select("form")
        assert_equal %w[get post], forms.map { |f| f["method"].to_s.downcase }.sort
        assert_equal [path, "/ui/logout"].sort, forms.map { |f| f["action"] }.sort
        assert_select "form[method=post]", 1
        assert_select "form[action='/ui/logout']"
        assert_select ".wms-shell button[type=button][aria-label]", 4 # menu close, menu toggle, search, theme
        assert_select "button:not([type=button]), input[type=submit]" do |buttons|
          assert_equal ["로그아웃", "조회"], buttons.map { |b| (b.text.presence || b["value"]).to_s.strip }.sort
        end
        %w[승인 취소 등록 삭제 저장].each { |word| refute_includes css_select("button, input[type=submit], a.btn").map(&:text).join, word }
      end
    end
  end

  # Review P09-04 R-04: the data screens are not cacheable by the browser or by Turbo's snapshot cache.
  test "U11 the three data screens carry no-store and the turbo no-cache meta" do
    login_as("dvera")
    %w[/ui/stock /ui/count-evidences /ui/audit-events].each do |path|
      get "#{path}?warehouse_id=1&owner_id=1", headers: MODERN
      assert_includes response.headers["Cache-Control"].to_s, "no-store", path
      assert_select "meta[name=turbo-cache-control][content=no-cache]", 1, path
    end
  end

  test "U09 no token, secret, issuer or source reference in any screen response" do
    forbidden = ["issuer", "source_ref", "urn:", "Bearer", @dev_secret, WmsTestDatabase::TOKEN, "CNT", "S-1", "S-2"]
    { "dvera" => "/ui/stock", "dalice" => "/ui/count-evidences", "ddina" => "/ui/audit-events" }.each do |user, path|
      login_as user
      [{}, PAIR, PAIR.merge(limit: 1), PAIR.merge(limit: 999), { warehouse_id: 1, owner_id: 9 }].each do |query|
        screen(path, query)
        forbidden.each { |word| refute_includes response.body, word, "#{word} in #{path} #{query}" }
        refute_includes response.headers["set-cookie"].to_s, @dev_secret
      end
    end
  end

  test "U10 accessibility basics: labelled inputs, captions, scoped headers, named navigation" do
    login_as "dvera"
    screen("/ui/stock", PAIR.merge(show_empty: 1))
    css_select("form[method=get] input[type=text]:not([hidden])").each do |input|
      assert_select "label[for=#{input['id']}]", 1, "label of #{input['name']}"
    end
    assert_select "table caption", "구획별 재고"
    assert_select "thead th[scope=col]", 11
    assert_select "tbody th[scope=row]", 3
    assert_select "nav[aria-label]", 1 # screen navigation; paging is shown when there is another page
    assert_select "aside[aria-label='구역과 위치']", 1
    assert_select "html[lang=ko]"
    assert_select "h1", 1
    assert_select "[data-board-grid-target=grid][role=region][aria-label]"
  end

  test "screens and refusals change no stock table, no evidence, and a successful read writes no audit row" do
    login_as "dvera"
    screen("/ui/stock", PAIR.merge(product_id: 1))
    login_as "dalice"
    screen("/ui/count-evidences", PAIR)
    login_as "ddina"
    screen("/ui/audit-events", PAIR)
    assert_equal [], new_audit
    assert_equal @state_before, read_state
    login_as "deve"
    screen("/ui/stock", PAIR)
    screen("/ui/stock", { warehouse_id: "x" })
    assert_equal 1, new_audit.size
    assert_equal @state_before, read_state
  end

  test "the home page links the four screens and a screen is unreachable when the dev login is off" do
    login_as "dvera"
    get "/ui", headers: MODERN
    business = "#wms-menu nav a:not([href='/ui']):not([href^='/ui/system'])"
    assert_select "#wms-menu nav a[href^='/ui/system/'][href$='/mine']", 14 # UI-DESIGN-13: every account opens its own read-only system screens
    assert_select business, 9 # SCN-01 added the scenario screen; a viewer has no evidence or audit screen; EXC-01 added the exception screen, MVP S1 added the inbound screen, S2 the putaway screen, S3 the outbound screen, S4 the hold screen, MD-01 the master data screen, DAY-01 the business day screen
    assert_select "#wms-menu nav a[href='/ui/inbound']"
    assert_select "#wms-menu nav a[href='/ui/putaway']"
    assert_select "#wms-menu nav a[href='/ui/outbound']"
    assert_select "#wms-menu nav a[href='/ui/holds']"
    assert_select "a[href='/ui/audit-events'], a[href='/ui/count-evidences']", 0
    login_as "ddina" # AUDITOR
    get "/ui", headers: MODERN
    assert_select business, 11
    configure_wms(dev_login: false)
    %w[/ui/inbound /ui/stock /ui/count-evidences /ui/audit-events].each do |path|
      screen(path, PAIR)
      assert_response :not_found
    end
  end
end
