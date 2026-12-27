require "test_helper"
require_relative "../../support/proposal_support"

class Ui::SystemAdminTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include ProposalSupport

  setup do
    setup_proposals!
    login_as "demo-admin"
    @uid = @users.fetch("demo-viewer")
  end

  def save(page, operation, **attrs)
    post "/ui/system/#{page}", params: attrs.merge(operation: operation), headers: MODERN
    assert_response :see_other
    assert_nil flash[:alert]
  end

  def team(name)
    save("groups", "team", label: name)
    Wms::Sql.value("SELECT id FROM sys_team WHERE name=?", name)
  end

  def member(id, operation = "join")
    save("members", operation, team_id: id, user_id: @uid, pair: "1:1")
  end

  test "SYS-01 only active global administrators may read or change settings" do
    login_as "demo-manager"
    get "/ui/system", headers: MODERN
    assert_response :forbidden
    post "/ui/system/groups", params: { operation: "team", label: "X" }, headers: MODERN
    assert_response :forbidden
    assert_empty Wms::Sql.all("SELECT * FROM sys_team")
    get "/ui", headers: MODERN
    assert_select "#wms-menu a[href^='/ui/system']", count: 0
    get "/ui/search", params: { q: "사용자관리" }, headers: MODERN
    assert_select "a[href^='/ui/system']", count: 0
  end

  test "SYS-02 all ten screens with populated data and scoped grant lifecycle" do
    get "/ui", headers: MODERN
    assert_select "#wms-menu details:not([open]) summary", text: "시스템관리"
    assert_select "#wms-menu details a[href^='/ui/system/']", count: 10
    get "/ui/search", params: { q: "그룹관리" }, headers: MODERN
    assert_select "a[href='/ui/system/groups']", text: /그룹관리/
    get "/ui/system", headers: MODERN
    assert_select "#wms-menu details[open] a[aria-current=page]", text: "사용자관리"
    save("users", "create", subject: "new-account")
    save("users", "rename", user_id: @uid, label: "조회자")
    id = team("조회")
    member(id)
    save("permissions", "permissions", team_id: id, roles: %w[VIEWER PICKER], paths: %w[/ui/stock])
    save("codes", "code", category: "UNIT", code: "", label: "단위", position: 1, enabled: 1)
    save("codes", "code", category: "UNIT", code: "EA", label: "개", position: 2, enabled: 1)
    Wms::SystemAdmin::PAGES.each do |page, title|
      get "/ui/system/#{page}", params: { team_id: id, user_id: @uid }, headers: MODERN
      assert_response :success
      assert_select "h1", text: title
      assert_select "#wms-menu details[open] a[aria-current=page]", text: title
      assert_select "nav[aria-label='시스템관리']", count: 0
    end
    assert Wms::Grants.any_open?(@uid, "PICK_EXECUTE")
    refute Wms::Grants.open_for(@uid, 1, 2, "PICK_EXECUTE").any?
    login_as "demo-viewer"
    get "/ui/stock", headers: MODERN
    assert_response :success
    assert_select "a[href='/ui/outbound']", count: 0
    get "/ui/outbound", headers: MODERN
    assert_response :forbidden
    post "/ui/outbound/pick", headers: MODERN
    assert_response :forbidden
    login_as "demo-admin"
    save("users", "disable", user_id: @uid)
    save("users", "enable", user_id: @uid)
    assert_empty Wms::Sql.all("SELECT * FROM sys_member")
    refute Wms::Grants.any_open?(@uid, "PICK_EXECUTE")
    assert_empty Wms::Sql.all("SELECT * FROM v_auth_errors")
  end

  test "SYS-03 overlap preserves direct grants and revokes only the last group grant" do
    a, b = team("A"), team("B")
    [a,b].each do |id|
      save("permissions", "permissions", team_id: id, roles: %w[VIEWER PICKER])
      member(id)
    end
    member(a, "leave")
    assert Wms::Grants.any_open?(@uid, "PICK_EXECUTE")
    save("permissions", "permissions", team_id: b, roles: ["VIEWER"])
    refute Wms::Grants.any_open?(@uid, "PICK_EXECUTE")
    member(b, "leave")
    assert Wms::Grants.any_open?(@uid, "STOCK_READ")
    assert_empty Wms::Sql.all("SELECT * FROM v_auth_errors")
  end

  test "SYS-04 invalid roles self management and invalid pairs fail without changes" do
    id = team("test")
    member(id)
    [["permissions", { operation: "permissions", team_id: id, roles: %w[PICKER ACCOUNT_ADMIN] }],
     ["scopes", { operation: "grant", user_id: @uid, pair: "1:99999", role: "PICKER" }],
     ["members", { operation: "join", user_id: @admin, pair: "1:1", team_id: id }],
     ["programs", { operation: "program", path: "/ui/system", enabled: 0, description: "" }]].each do |page, args|
      post "/ui/system/#{page}", params: args, headers: MODERN
      assert_response :see_other
      assert flash[:alert]
    end
    refute Wms::Grants.any_open?(@uid, "PICK_EXECUTE")
    assert_empty Wms::Sql.all("SELECT * FROM sys_role")
    save("scopes", "grant", user_id: @uid, pair: "1:1", role: "PICKER")
    grant = Wms::Grants.open_for(@uid, 1, 1, "PICK_EXECUTE").first
    save("scopes", "revoke", grant_id: grant[:grant_id])
    refute Wms::Grants.any_open?(@uid, "PICK_EXECUTE")
  end

  test "SYS-05 menu customization and program gate" do
    save("menus", "menu", path: "/ui/stock", label: "센터 재고", section: "관리", icon: "shield", position: 1, enabled: 1)
    get "/ui", headers: MODERN
    assert_select "a[href='/ui/stock']", text: "센터 재고"
    save("programs", "program", path: "/ui/stock", enabled: 0, description: "중지")
    get "/ui/stock", headers: MODERN
    assert_response :forbidden
    get "/ui", headers: MODERN
    assert_select "a[href='/ui/stock']", count: 0
  end

  test "SYS-08 a failed group update rolls back every grant and its audit" do
    id = team("rollback")
    member(id)
    before = Wms::Sql.value("SELECT count(*) FROM auth_audit")
    original = Wms::UserAdmin.method(:grant!)
    failure = lambda do |actor, **args|
      raise Wms::ServiceError, "DENIED" if args[:role] == "SHIPPER"
      original.call(actor, **args)
    end
    Wms::UserAdmin.stub(:grant!, failure) do
      post "/ui/system/permissions", params: { operation: "permissions", team_id: id, roles: %w[PICKER SHIPPER] }, headers: MODERN
    end
    assert flash[:alert]
    refute Wms::Grants.any_open?(@uid, "PICK_EXECUTE")
    assert_empty Wms::Sql.all("SELECT * FROM sys_role")
    assert_equal before, Wms::Sql.value("SELECT count(*) FROM auth_audit")
  end

  test "SYS-06 installation backs up existing database and can be repeated" do
    assert_equal :already, Wms::SystemInstall.call
    %w[sys_event sys_code sys_menu sys_program sys_managed sys_access sys_role sys_member sys_team sys_profile].each do |table|
      Wms::Sql.conn.execute("DROP TABLE #{table}")
    end
    before = Wms::Sql.value("SELECT count(*) FROM scope_grant")
    backup = Wms::SystemInstall.call
    assert File.file?(backup)
    assert_equal before, Wms::Sql.value("SELECT count(*) FROM scope_grant")
    assert_equal :already, Wms::SystemInstall.call
  end
end
