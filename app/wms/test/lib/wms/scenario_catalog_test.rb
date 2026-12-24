require "test_helper"

# SCN-01: the catalog of scenario definitions. No database. Expected values are written by hand from the YAML files.
class Wms::ScenarioCatalogTest < ActiveSupport::TestCase
  Catalog = Wms::ScenarioCatalog

  test "SCN-01 every scenario the engine can run is listed once, with a Korean name for each value" do
    engine = BusinessEngine::Plan::FLOWS.keys + BusinessEngine::Documents::MANIFEST.keys
    assert_equal engine.sort, Catalog::CODES.sort
    assert_equal 27, Catalog::CODES.size
    Catalog.all.each do |item|
      assert_nil item.error, item.code
      assert item.steps.any?, item.code
      values = item.inputs + item.results + item.steps.flat_map { |step| step.receives + step.returns }
      assert_empty values.select { |value| value[:name] == value[:code] }, item.code
    end
    assert_empty Catalog::MAIN_FLOW - Catalog::CODES
    assert_empty BusinessEngine::Plan::ACTIONS.keys - Catalog::ACTIONS.keys
  end

  test "SCN-01 a stock scenario: steps in order, where each value comes from" do
    pick = Catalog.find("PICK_EXECUTE")
    assert_equal [:stock, 2, "출고"], [pick.type, pick.version, pick.group]
    assert_equal %w[CHECK_PICK CREATE_EVENT PICK_STOCK ADVANCE_TASK], pick.steps.map(&:action)
    assert_equal %i[check record stock record], pick.steps.map(&:kind)
    assert_equal [%w[지시\ 줄 입력], ["사건 번호", "2단계 결과"], ["피킹 수량", "입력"]], pick.steps[2].receives.map { |port| port.values_at(:name, :from) }
    assert_equal %w[request_key source_id effective_date task_line_id pick_qty], pick.inputs.map { |value| value[:code] }
    assert_equal [%w[event_id 2단계\ 결과], %w[commitment_id 3단계\ 결과]], pick.results.map { |value| value.values_at(:code, :from) }
  end

  test "SCN-01 a document scenario: header, lines and the optional input" do
    arrival = Catalog.find("ARRIVAL_REGISTER")
    assert_equal [["도착 문서 만들기", false], ["도착 줄 만들기", true], ["입고장 보관 기록", true]], arrival.steps.map { |step| [step.name, step.per_line] }
    assert_equal %w[business_day arrival_id line_ids], arrival.results.map { |value| value[:code] }
    assert_equal %w[inbound_line_id actual_product_id lot_id arrived_base_qty], arrival.inputs.select { |value| value[:note] == "줄마다" }.map { |value| value[:code] }
    assert_equal %w[effective_date source_party_id], Catalog.find("INBOUND_REGISTER").inputs.select { |value| value[:note] == "선택" }.map { |value| value[:code] }
    assert_equal ["반입예정 줄 고치기"], Catalog.find("INBOUND_REVISE").steps.map(&:name)
  end

  test "SCN-01 screens, roles and scenarios that share an Action" do
    assert_equal({ name: "출고", path: "/ui/outbound" }, Catalog.screen("SHIP_CONFIRM"))
    assert_equal "/ui/inbound", Catalog.screen("ARRIVAL_REGISTER")[:path]
    assert_empty Catalog::CODES.reject { |code| Catalog.screen(code) }, "every scenario has a screen"
    assert_empty Catalog::CODES.select { |code| Catalog.roles(code).empty? }, "and a role"
    assert_equal "/ui/exceptions", Catalog.screen("CHECK_DISPOSE")[:path]
    assert_equal %w[PICKER], Catalog.roles("PICK_EXECUTE")
    assert_equal %w[EXCEPTION_MANAGER LOSS_EXECUTOR], Catalog.roles("CHECK_DISPOSE")
    assert_equal %w[OUTBOUND], Catalog.roles("STOCK_UNRESERVE")
    assert_equal %w[PICK_EXECUTE], Catalog.sharing("ADVANCE_TASK", except: "PUTAWAY_EXECUTE")
    assert_empty Catalog.sharing("CREATE_EVENT", except: "PICK_EXECUTE") # nearly every scenario has it
    assert_equal "피킹 실행", Catalog.label("PICK_EXECUTE")
  end

  test "SCN-01 only the fixed codes are looked up" do
    ["", "pick_execute", "../approved", "UNKNOWN", nil].each { |code| assert_nil Catalog.find(code) }
  end

  test "SCN-01 a definition that is not the approved one, or cannot be read, shows no steps" do
    read = File.method(:binread)
    changed = ->(path, *rest) { read.call(path, *rest).sub("version:", "version: ") }
    %w[PICK_EXECUTE ARRIVAL_REGISTER].each do |code|
      stub_binread(changed) { assert_equal ["UNAPPROVED", [], nil], Catalog.find(code).to_h.values_at(:error, :steps, :source) }
      stub_binread(->(*) { raise Errno::ENOENT }) { assert_equal ["UNREADABLE", []], Catalog.find(code).to_h.values_at(:error, :steps) }
    end
  end

  def stub_binread(body)
    original = File.method(:binread)
    File.define_singleton_method(:binread) { |*args| body.call(*args) }
    yield
  ensure
    File.define_singleton_method(:binread, original)
  end
end
