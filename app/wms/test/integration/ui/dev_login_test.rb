require "test_helper"

# P09-04 stage 2 IN04-L01~L11 and U02, U03, U08: the dev and demo login. Expected values are written by hand from the
# design memo (docs/20-spec/PRJ-001-P09-04-DevLogin-Design.md), users are made through the real UserAdmin service.
class Ui::DevLoginTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport

  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze
  MINUTE = 60 * 1000

  setup do
    setup_auth!
    @dev_secret = SecureRandom.hex(16)
    configure_wms(dev_login: true, dev_login_secret: @dev_secret)
    @vera = Wms::UserAdmin.create_user!(@admin, issuer: Wms::DevLogin::ISSUER, subject: "vera")
    Ui::SessionsController::ATTEMPT_STORE.clear
  end

  def login(subject: "vera", secret: @dev_secret, **opts) = post("/ui/login", params: { subject: subject, dev_secret: secret }, headers: MODERN, **opts)
  def page(path) = get(path, headers: MODERN)
  def logged_in? = (page("/ui"); response.status == 200)
  def with_clock(value, &block) = Wms::Clock.stub(:now_ms, -> { value.call }, &block)

  def with_forgery
    ActionController::Base.allow_forgery_protection = true
    yield
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  OLD_CHROME = { "User-Agent" => "Mozilla/5.0 (Windows NT 6.1) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/50.0.2661.102 Safari/537.36" }.freeze

  # Review P09-04 R-01: the limit is keyed by the socket address, so a rotating X-Forwarded-For cannot reset it.
  test "L12 rotating X-Forwarded-For does not reset the login try limit" do
    codes = (1..40).map do |i|
      post "/ui/login", params: { subject: "vera", dev_secret: "x" * 16 }, headers: MODERN.merge("X-Forwarded-For" => "10.9.0.#{i}")
      response.status
    end
    assert_equal 10, codes.count(422)
    assert_equal 30, codes.count(429)
  end

  # Review P09-04 R-03: a closed dev login is a plain 404 for every browser, an old one included (no 406 from allow_browser).
  test "L13 a closed dev login answers 404 to an old browser too" do
    configure_wms(dev_login: false)
    get "/ui/login", headers: OLD_CHROME
    assert_response :not_found
    get "/ui", headers: OLD_CHROME
    assert_response :not_found
  end

  # Review P09-04 R-04: the screens are not cacheable by the browser or by Turbo's snapshot cache.
  test "L14 login and home screens carry no-store and the turbo no-cache meta" do
    page("/ui/login")
    assert_includes response.headers["Cache-Control"].to_s, "no-store"
    assert_select "meta[name=turbo-cache-control][content=no-cache]", 1
    login
    page("/ui")
    assert_includes response.headers["Cache-Control"].to_s, "no-store"
  end

  test "L01 correct secret and a dev user log in, the cookie holds no secret or identity text" do
    login
    assert_redirected_to "/ui"
    cookie = response.headers["set-cookie"].to_s
    assert_match(/_wms_session=/, cookie)
    refute_includes cookie, @dev_secret
    refute_includes cookie, "vera"
    follow_redirect!
    assert_response :success
    assert_select "[data-role=current-user]", "vera"
    refute_includes response.body, @dev_secret
  end

  test "L02 wrong secret, unknown user and a disabled user all answer alike and start no session" do
    gone = Wms::UserAdmin.create_user!(@admin, issuer: Wms::DevLogin::ISSUER, subject: "gone")
    Wms::UserAdmin.disable!(@admin, user_id: gone)
    answers = [{ subject: "vera", secret: "x" * 16 }, { subject: "nobody" }, { subject: "gone" }, { subject: "vera", secret: "" }].map do |args|
      login(**args)
      assert_response :unprocessable_entity
      [response.status, response.body]
    end
    assert_equal 1, answers.uniq.size, "the answers must not tell which check failed"
    assert_includes answers.first.last, "로그인할 수 없습니다."
    refute logged_in?
    assert_redirected_to "/ui/login"
  end

  test "L03 a user of another issuer cannot log in even with the right secret" do
    make_user("ivan") # issuer urn:test:idp
    login(subject: "ivan")
    assert_response :unprocessable_entity
    refute logged_in?
  end

  test "L04 a user disabled after login is stopped on the next request" do
    login
    assert logged_in?
    Wms::UserAdmin.disable!(@admin, user_id: @vera)
    page "/ui"
    assert_redirected_to "/ui/login"
  end

  test "L05 idle 30 minutes and absolute 8 hours both end the session" do
    now = 1_000_000_000_000
    with_clock(-> { now }) do
      login
      now += 29 * MINUTE
      assert logged_in?, "within the idle window"
      now += 31 * MINUTE
      refute logged_in?, "idle for 31 minutes"
    end

    now = 2_000_000_000_000
    with_clock(-> { now }) do
      login
      19.times { now += 25 * MINUTE; assert logged_in?, "active every 25 minutes, under 8 hours" } # 7h55m
      now += 25 * MINUTE # 8h20m since login
      refute logged_in?, "absolute limit of 8 hours"
    end
  end

  test "L06 every login makes a new session id" do
    with_forgery do
      page "/ui/login"
      before = request.session.id.to_s
      token = css_select("input[name=authenticity_token]").first["value"]
      post "/ui/login", params: { subject: "vera", dev_secret: @dev_secret, authenticity_token: token }, headers: MODERN
      assert_redirected_to "/ui"
      refute_equal before, request.session.id.to_s
    end
  end

  test "L07 a request from a non-loopback address answers 404, loopback addresses work" do
    env = { "REMOTE_ADDR" => "10.0.0.5" }
    get "/ui/login", headers: MODERN, env: env
    assert_response :not_found
    post "/ui/login", params: { subject: "vera", dev_secret: @dev_secret }, headers: MODERN, env: env
    assert_response :not_found
    get "/ui", headers: MODERN, env: env
    assert_response :not_found
    # A forwarded header must not make a remote request look local.
    get "/ui/login", headers: MODERN.merge("X-Forwarded-For" => "127.0.0.1"), env: env
    assert_response :not_found
    get "/ui/login", headers: MODERN, env: { "REMOTE_ADDR" => "::1" }
    assert_response :success
  end

  test "L08 the eleventh login try within a minute answers 429, even with the right secret" do
    10.times { login(secret: "x" * 16); assert_response :unprocessable_entity }
    login
    assert_response :too_many_requests
    refute logged_in?
  end

  test "L10 login and logout change no table" do
    before = table_snapshot
    login
    page "/ui"
    post "/ui/logout", headers: MODERN
    assert_redirected_to "/ui/login"
    login(secret: "x" * 16)
    assert_equal before, table_snapshot
  end

  test "L11 the Principal of a browser session has channel UI and the dev issuer" do
    session_hash = {}
    Wms::DevLogin.start_session!(session_hash, @vera)
    principal = Wms::DevLogin.principal_for(session_hash, request_id: "r1")
    assert_equal "UI", principal.channel
    assert_equal [@vera, "urn:wms:dev", "vera"], [principal.user_id, principal.issuer, principal.subject]
  end

  test "L11 a session of another issuer's user id is refused" do
    other = make_user("ivan")
    session_hash = {}
    Wms::DevLogin.start_session!(session_hash, other)
    assert_nil Wms::DevLogin.principal_for(session_hash, request_id: "r1")
  end

  test "logout ends the session" do
    login
    assert logged_in?
    post "/ui/logout", headers: MODERN
    assert_redirected_to "/ui/login"
    refute logged_in?
  end

  test "U02 without login /ui goes to the login page and shows no data" do
    page "/ui"
    assert_redirected_to "/ui/login"
    refute_equal "application/json", response.media_type
    refute_includes response.body, "vera"
  end

  test "U03 with the dev login off every /ui path answers 404" do
    configure_wms(dev_login: false)
    get "/ui/login", headers: MODERN
    assert_response :not_found
    login
    assert_response :not_found
    page "/ui"
    assert_response :not_found
    post "/ui/logout", headers: MODERN
    assert_response :not_found
  end

  test "U08 the login form carries a CSRF token, a post without it is refused, cookie is HttpOnly and SameSite Lax" do
    with_forgery do
      page "/ui/login"
      assert_select "form[action='/ui/login'] input[name=authenticity_token]"
      cookie = response.headers["set-cookie"].to_s
      assert_match(/httponly/i, cookie)
      assert_match(/samesite=lax/i, cookie)

      login
      assert_response :unprocessable_entity
      refute logged_in?
    end
  end
end
