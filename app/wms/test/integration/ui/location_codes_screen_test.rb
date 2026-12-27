require "test_helper"
require_relative "exceptions_screen_test"

# MST-01 (ADR-DEV-034): 위치코드를 등록하면 모든 업무 화면이 번호 대신 코드를 보여 주고 그 코드로 찾는다. 코드가 없는 위치는 번호로 남는다.
class Ui::LocationCodesScreenTest < Ui::ExceptionsScreenTest
  def self.runnable_methods = public_instance_methods(false).map(&:to_s).grep(/\Atest_/)

  def body_of(path)
    get path, headers: MODERN
    assert_response :ok, path
    response.body
  end

  def rows = css_select(".board table tbody tr").size

  test "MT-12 the code of a location is shown on the stock, outbound, hold, exception and home screens and works as a filter" do
    login_as "demo-operator"
    stock_ready!
    do!("order")
    do!("reserve", "80")
    storage = Wms::Sql.value("SELECT s.location_id FROM stock_slice s JOIN location l USING(location_id) WHERE l.location_type='STORAGE' AND s.on_hand_qty>0").to_i
    line = order_line
    assert_includes body_of("/ui/outbound?line=#{line}"), "위치 #{storage} · 구획"
    assert_includes body_of("/ui/stock?mode=slice"), "위치 #{storage}"

    Wms::Sql.run("UPDATE location SET location_code='A-01-01' WHERE location_id=?", storage)
    assert_includes body_of("/ui/outbound?line=#{line}"), "위치 A-01-01 · 구획"
    stock = body_of("/ui/stock?mode=slice")
    assert_includes stock, "A-01-01"
    refute_includes stock, "위치 #{storage}<"

    do!("allocate", "80")
    do!("pick_task", "80")
    do!("pick_execute", "70")
    xdo!("shortage", { task_line_id: pick_line }, source_id: "PS1")
    ["/ui/exceptions", "/ui/holds"].each do |path|
      assert_includes body_of(path), "A-01-01", path
      assert_operator rows, :>, 0, path
      all = rows
      body_of("#{path}?location=a-01-01") # 소문자로 넣어도 찾는다
      assert_includes 1..all, rows, path
      body_of("#{path}?location=#{storage}")
      assert_equal 0, css_select(".board table tbody tr[id], .board table tbody a").size, "#{path}: the number of a location with a code finds nothing"
    end
    assert_includes body_of("/ui"), "A-01-01"
  end
end
