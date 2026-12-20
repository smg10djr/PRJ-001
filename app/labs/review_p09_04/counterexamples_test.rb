# P09-04 independent review (Claude): counterexamples against the dev login, the read API and the read screens.
# Memory-free isolation: every test builds its own SQLite file through WmsTestDatabase (app/wms test support), the
# business source, design documents and existing tests are not touched. NOT part of bin/check.rb: tests named cx_* assert
# the behaviour OBSERVED today (they fail once the problem is fixed, then turn them into regular tests), ok_* assert an
# attack the code correctly stops, fixed_* none yet.
#
# Run (from app/wms):  ruby -Itest ../labs/review_p09_04/counterexamples_test.rb
require_relative "../../wms/test/test_helper"
require_relative "../../wms/test/support/read_api_support"

class ReviewP0904Test < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include ReadApi

  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze
  OLD_CHROME = { "User-Agent" => "Mozilla/5.0 (Windows NT 6.1) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/50.0.2661.102 Safari/537.36" }.freeze
  PAIR = { warehouse_id: 1, owner_id: 1 }.freeze

  setup do
    setup_read_world!
    @secret = SecureRandom.hex(16)
    configure_wms(dev_login: true, dev_login_secret: @secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
    @vera = Wms::UserAdmin.create_user!(@admin, issuer: Wms::DevLogin::ISSUER, subject: "vera")
    Wms::UserAdmin.grant!(@admin, user_id: @vera, warehouse_id: 1, owner_id: 1, role: "VIEWER")
    @nogrant = Wms::UserAdmin.create_user!(@admin, issuer: Wms::DevLogin::ISSUER, subject: "nobody")
    @audit0 = audit_rows.size
  end

  teardown { teardown_evidence_world! }

  def login(name = "vera", secret = @secret, headers: MODERN) = post("/ui/login", params: { subject: name, dev_secret: secret }, headers: headers)

  # CX-01 · The login rate limit is keyed by request.remote_ip, which honours X-Forwarded-For from a loopback client
  # (loopback is a trusted proxy by default). One local client can rotate the header and never reach the limit of ten
  # tries a minute, so the shared dev secret can be guessed without being slowed (design memo 3.4, L3-A).
  # Expected: the eleventh wrong try from the same socket answers 429. Observed: 40 tries, none 429.
  # Source: app/controllers/ui/sessions_controller.rb (rate_limit, default `by: request.remote_ip`).
  test "cx_01 the dev login rate limit is bypassed by rotating X-Forwarded-For" do
    codes = (1..40).map do |i|
      login("vera", "x" * 16, headers: MODERN.merge("X-Forwarded-For" => "10.9.#{i / 250}.#{i % 250 + 1}"))
      response.status
    end
    assert_equal [422], codes.uniq, "no try was throttled"
    login("vera", "x" * 16) # without the header the same client is throttled after ten tries
    codes = (1..12).map { login("vera", "x" * 16); response.status }
    assert_includes codes, 429
  end

  # CX-02 · Logout does not end a session that was copied before it. The session is a stateless cookie: reset_session only
  # replaces the browser's copy. A cookie captured before logout (shared PC, proxy log) is accepted until the idle or the
  # absolute limit. Expected: 302 to the login after logout. Observed: 200.
  # Source: app/controllers/ui/sessions_controller.rb#destroy, lib/wms/dev_login.rb (no server-side session record).
  test "cx_02 a session cookie copied before logout still works after logout" do
    login
    assert_redirected_to "/ui"
    copied = cookies["_wms_session"]
    refute_nil copied
    post "/ui/logout", headers: MODERN
    assert_redirected_to "/ui/login"
    get "/ui", headers: MODERN
    assert_redirected_to "/ui/login", "the browser's own session is gone"
    cookies["_wms_session"] = copied
    get "/ui/stock?warehouse_id=1&owner_id=1", headers: MODERN
    assert_response :ok, "the copied cookie is still a valid login"
  end

  # CX-03 · With the dev login OFF every /ui path should look absent (404, U03). allow_browser (ApplicationController) runs
  # first, so a browser the framework calls too old gets 406 instead: the path is shown to exist and the setting to be off.
  # Expected: 404. Observed: 406 (an unknown path gives 404 to the same browser).
  # Source: app/controllers/application_controller.rb (allow_browser) before Ui::BaseController#require_dev_login!.
  test "cx_03 an old browser sees 406, not 404, on a /ui path while the dev login is off" do
    configure_wms(dev_login: false)
    get "/ui/login", headers: MODERN
    assert_response :not_found
    get "/ui/login", headers: OLD_CHROME
    assert_response 406
    get "/definitely-not-a-route", headers: OLD_CHROME
    assert_response :not_found, "an unknown path is a plain 404 for the same browser, so 406 tells that /ui/login exists"
  end

  # CX-04 · Authenticated screens carry no `no-store`. After logout the browser's back button may show the previous page
  # (stock, evidence and audit rows) from its cache, and Turbo keeps its own snapshot. Expected: Cache-Control no-store (or
  # turbo-cache-control no-cache) on the three data screens. Observed: neither.
  # Source: app/controllers/ui/base_controller.rb (no cache header), app/views/layouts/application.html.erb.
  test "cx_04 data screens are cacheable after logout (no no-store, no turbo no-cache)" do
    login
    get "/ui/stock?warehouse_id=1&owner_id=1", headers: MODERN
    assert_response :ok
    refute_includes response.headers["Cache-Control"].to_s, "no-store"
    assert_select "meta[name=turbo-cache-control]", 0
  end

  # CX-05 · A user with a session but no grant writes one DENIED row per request, with no limit: the audit table grows with
  # the request rate (only the login is rate limited). The P09-03 audit read has the same rule (design Q8-A), so this is a
  # policy question, not a regression. Expected by the rule: one row per refused request. Observed: 300 rows from 300 requests.
  # Source: lib/wms/read_refusal.rb, lib/wms/audit_read_refusal.rb.
  test "cx_05 a user without a grant can add an audit row per request without limit" do
    login("nobody")
    300.times { get "/ui/stock?warehouse_id=1&owner_id=1", headers: MODERN }
    assert_response :forbidden
    assert_equal 300, audit_rows.drop(@audit0).count { |r| r[:kind] == "DENIED" && r[:action_code] == "STOCK_READ" }
  end

  # CX-06 · The screen treats a blank field as "not given" while the JSON API treats the same value as an ID error, so the
  # two do not accept the same conditions (U06 compares only filled conditions). Not harmful; the contract does not say.
  # Expected by Q7 ("same conditions, same rows"): the same answer. Observed: screen 200, API 400 ID.
  # Source: app/controllers/ui/read_screen.rb#screen_query versus lib/wms/read_params.rb#id!.
  test "cx_06 a blank product_id is accepted by the screen and refused by the API" do
    login
    get "/ui/stock?warehouse_id=1&owner_id=1&product_id=", headers: MODERN
    assert_response :ok
    token = token_for_api_viewer
    get "#{SLICES}?warehouse_id=1&owner_id=1&product_id=", headers: { "Authorization" => "Bearer #{token}" }
    assert_response :bad_request
    assert_equal "ID", response.parsed_body.dig("error", "code")
  end

  def token_for_api_viewer
    make_user("apiv", "VIEWER")
    token_for("apiv")
  end

  # CX-07 · Wms::Sql.insert returns last_insert_rowid() through a cached SELECT. exec_update does not clear Active Record's
  # query cache, so inside a cache scope (rails runner, a request that enables the cache) the second INSERT returns the id of
  # the first. Nothing in the web path uses the returned id today (so no business effect), but Wms::Bootstrap fails under
  # `rails runner` (granted_by<>user_id). Expected: 91 then 92. Observed: 91 then 91.
  # Source: lib/wms/sql.rb#insert.
  test "cx_07 Wms::Sql.insert returns a stale id inside an Active Record query cache" do
    ids = ActiveRecord::Base.cache do
      [Wms::Sql.insert("party", party_id: 91), Wms::Sql.insert("party", party_id: 92)]
    end
    assert_equal [91, 91], ids
    assert_equal [94, 95], [Wms::Sql.insert("party", party_id: 94), Wms::Sql.insert("party", party_id: 95)] # no cache scope: correct
  end

  # OK-01 · A user of another pair cannot read through the screen: 403 and exactly one DENIED row (channel UI).
  test "ok_01 the screen refuses a pair without a grant and records one refusal" do
    login("vera")
    get "/ui/stock?warehouse_id=1&owner_id=2", headers: MODERN
    assert_response :forbidden
    rows = audit_rows.drop(@audit0)
    assert_equal [["DENIED", "STOCK_READ", "UI"]], rows.map { |r| r.values_at(:kind, :action_code, :channel) }
  end

  # OK-02 · Script and attribute injection through every echoed value is escaped (query values, subject, error codes).
  test "ok_02 hostile query values are not echoed as markup" do
    login("vera")
    evil = %("><script>alert(1)</script>)
    [["/ui/stock", { warehouse_id: evil, owner_id: 1 }], ["/ui/count-evidences", PAIR.merge(status: evil)],
     ["/ui/audit-events", PAIR.merge(kind: evil, from: evil)]].each do |path, q|
      get "#{path}?#{q.to_query}", headers: MODERN
      refute_includes response.body, "<script>alert", path
      refute_includes response.body, evil, path
    end
    get "/ui/stock?#{PAIR.merge(product_id: 1, location_id: evil).to_query}", headers: MODERN
    refute_includes response.body, "<script>alert"
  end

  # OK-03 · Forged forwarding headers do not make a remote request local (REMOTE_ADDR is used) and do not open the login.
  test "ok_03 a remote address with local-looking headers stays 404" do
    env = { "REMOTE_ADDR" => "203.0.113.9" }
    get "/ui/login", headers: MODERN.merge("X-Forwarded-For" => "127.0.0.1", "X-Real-IP" => "127.0.0.1", "Forwarded" => "for=127.0.0.1"), env: env
    assert_response :not_found
    post "/ui/login", params: { subject: "vera", dev_secret: @secret }, headers: MODERN.merge("X-Forwarded-For" => "127.0.0.1"), env: env
    assert_response :not_found
  end

  # OK-04 · The logout form is protected by the CSRF token and a GET cannot log out.
  test "ok_04 logout needs the CSRF token and is not a GET" do
    login
    ActionController::Base.allow_forgery_protection = true
    post "/ui/logout", headers: MODERN
    assert_response :unprocessable_entity
    get "/ui/logout", headers: MODERN
    assert_response :not_found
    get "/ui", headers: MODERN
    assert_response :ok, "still logged in"
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  # OK-05 · Reads (screen and API) leave every stock table and the evidence table byte-identical, whatever is asked.
  test "ok_05 hostile and refused reads change no table" do
    hold!
    before = read_state
    login("vera")
    ["/ui/stock?warehouse_id=1&owner_id=1&product_id=1", "/ui/stock?warehouse_id=9&owner_id=9", "/ui/stock?warehouse_id=1&owner_id=1&limit=999",
     "/ui/count-evidences?warehouse_id=1&owner_id=1", "/ui/audit-events?warehouse_id=1&owner_id=1"].each { |p| get p, headers: MODERN }
    assert_equal before, read_state
  end

  # OK-06 · SQL injection through ids and filters: ids are digits only, text filters are fixed lists, every value is bound.
  test "ok_06 injection strings are refused before any SQL and never reach it" do
    login("vera")
    seen = []
    hook = ->(*, payload) { seen << payload[:sql].to_s }
    ActiveSupport::Notifications.subscribed(hook, "sql.active_record") do
      ["1 OR 1=1", "1; DROP TABLE stock_slice", "1' --", "1/**/UNION SELECT 1"].each do |bad|
        get "/ui/stock?#{{ warehouse_id: bad, owner_id: 1 }.to_query}", headers: MODERN
        assert_response :bad_request
        get "/ui/count-evidences?#{PAIR.merge(status: bad).to_query}", headers: MODERN
        assert_response :bad_request
      end
    end
    assert seen.none? { |s| s.include?("DROP TABLE") || s.include?("UNION SELECT") }, "no injected text reached the database"
  end
end
