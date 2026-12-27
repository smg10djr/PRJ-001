require_relative "application_system_test_case"

# UAT-02: 인수 시험(UAT-01)에서 확인하지 않은 흐름을 작업자와 관리자가 각자의 브라우저 창에서 진행한다.
# 기대 수량은 손으로 계산했다. 순서는 [저장, 출고 준비, 파손, 가용].
class AcceptanceRestBrowserTest < ApplicationSystemTestCase
  include WmsTestDatabase
  include AuthSupport

  setup do
    @saved_admins = Rails.configuration.x.wms.account_admins
    @secret = SecureRandom.hex(16)
    @people = Wms::Demo.seed_users!
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: @secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
    @lab = FullLab.new
  end

  teardown { Rails.configuration.x.wms.account_admins = @saved_admins }

  def worker(&) = using_session(:worker, &)
  def manager(&) = using_session(:manager, &)

  def both_login
    worker { login_as "demo-operator" }
    manager { login_as "demo-manager" }
  end

  def quantities
    at = ->(where) { Wms::Sql.value("SELECT coalesce(sum(s.on_hand_qty),0) FROM stock_slice s JOIN location l USING(location_id) WHERE #{where}").to_d }
    [at.("l.location_type='STORAGE' AND s.stock_status='AVAILABLE'"), at.("l.location_type='STAGING' AND s.stock_status='AVAILABLE'"), at.("s.stock_status='DAMAGED'"),
     Wms::Sql.value("SELECT raw_available FROM v_availability WHERE warehouse_id=1 AND owner_id=1 AND product_id=1").to_d].map(&:to_i)
  end

  def newest(table, column, where = "1=1") = Wms::Sql.value("SELECT max(#{column}) FROM #{table} WHERE #{where}").to_i

  # 화면을 열고 적은 칸만 바꾼 뒤 단추를 누른다. 나머지 칸은 화면이 채운 값 그대로다.
  def fill(path, form, fields)
    visit path
    yield if block_given?
    fields.each do |name, value|
      field = find("##{form}_#{name}")
      field.tag_name == "select" ? field.find("option[value='#{value}']").select_option : set_number(field, value)
    end
  end

  def press(form) = within("##{form}") { find("button[type=submit]").click }

  def act(step, pick, notice, **fields)
    fill(exceptions_form_path(step, pick), "exceptions_#{step}", fields)
    press("exceptions_#{step}")
    assert_selector "#exceptions_notice", text: notice
  end

  def refused(step, pick, text, **fields)
    before = quantities
    fill(exceptions_form_path(step, pick), "exceptions_#{step}", fields)
    press("exceptions_#{step}")
    assert_selector "#exceptions_#{step} [role=alert]", text: text
    assert_equal before, quantities
  end

  test "UAT-02-1 a transfer plan is registered and corrected by choosing from the screen" do
    @lab.run(8)
    login_as "demo-operator"
    fill("/ui/inbound?new=1", "inbound_transfer_plan", { doc_no: "TR-001", product_id: "1", plan_base_qty: "100" }) { find("summary", text: "이동 반입예정").click }
    press("inbound_transfer_plan")
    assert_selector "#inbound_notice", text: "이동 반입예정 등록 완료 · TR-001 · 예정 수량 100"
    fill(inbound_form_path("revise"), "inbound_revise", { plan_base_qty: "90" })
    press("inbound_revise")
    assert_selector "#inbound_notice", text: "반입예정 수정 완료"
    row = Wms::InboundStatusQuery.lines(warehouse_id: 1, owner_id: 1).first
    assert_equal ["이동", 2, 90], [row[:type_name], row[:revision_no], row[:plan_qty].to_i]
    assert_invariants_clean
  end

  test "UAT-02-2 task cancel, deallocation, unreservation, every disposition, a loss with its count, the assignee, and the shipment of what is left" do
    @lab.run(13) # 주문 80, 50 피킹
    both_login
    assert_equal [40, 50, 0, 10], quantities
    line = newest("outbound_line", "outbound_line_id")
    worker do
      fill(outbound_form_path("check"), "outbound_check", { pass_qty: "40", fail_qty: "10" })
      press("outbound_check")
      assert_selector "#outbound_notice", text: "6. 출고 검수 완료"

      allocated = newest("stock_commitment", "commitment_id", "commitment_stage='ALLOCATED'")
      visit exceptions_form_path("deallocate", { commitment_id: allocated })
      assert_selector "#exceptions_panel"
      assert_no_selector "#exceptions_deallocate" # 피킹지시가 걸린 할당은 지시를 취소하기 전에는 풀 수 없다
      act("task_cancel", { task_line_id: newest("warehouse_task_line", "task_line_id") }, "피킹지시를 취소했습니다", source_id: "TC1", cancel_qty: "10")
      act("deallocate", { commitment_id: allocated }, "할당을 해제했습니다", source_id: "DA1", release_qty: "10")
      assert_equal 10, quantities.last
      act("unreserve", { outbound_line_id: line }, "예약을 해제했습니다", source_id: "UR1", release_qty: "10")
      assert_equal [40, 50, 0, 20], quantities
    end
    check = newest("outbound_check", "check_id")
    manager do
      act("dispose", { check_id: check }, "파손으로 처분했습니다", source_id: "CD1", disposition: "DAMAGE", dispose_qty: "4")
      assert_equal [40, 46, 4, 20], quantities
      act("dispose", { check_id: check }, "정상으로 처분했습니다", source_id: "CD2", disposition: "PASS", dispose_qty: "3")
      refused("dispose", { check_id: check }, "남은 불합격 수량을 넘거나", source_id: "CD3", disposition: "WRONG_PICK", dispose_qty: "4")
    end
    worker { act("loss_register", { check_id: check }, "분실 실사를 등록했습니다", source_ref: "LS1", counted_qty: "1") }
    count = newest("count_evidence", "evidence_id")
    manager { act("count_approve", { evidence_id: count }, "승인") }
    worker do
      act("loss_confirm", { evidence_id: count }, "보유 재고가 2 줄었습니다", source_id: "LC1")
      assert_equal [40, 44, 4, 20], quantities
      assert_sheet_fits "uat02-loss"
    end
    manager do
      act("dispose", { check_id: check }, "오피킹으로 처분했습니다", source_id: "CD4", disposition: "WRONG_PICK", dispose_qty: "1")
      assert_equal [41, 43, 4, 21], quantities
      damage = Wms::Sql.value("SELECT min(case_id) FROM shortage_entry").to_i
      act("assign", { case_id: damage }, "부족 담당자를 정했습니다", source_id: "AS1", assignee_id: @people.fetch("demo-operator"))
      assert_selector "#exceptions_panel", text: "demo-operator"
      assert_sheet_fits "uat02-assign"
    end
    worker do
      fill(outbound_form_path("ship"), "outbound_ship", { source_id: "SH1", ship_qty: "43" })
      press("outbound_ship")
      assert_selector "#outbound_notice", text: "7. 출고 확정 완료"
    end
    assert_equal [41, 0, 4, 21], quantities
    assert_invariants_clean
  end

  # 두 창이 같은 순간에 누른다. 단추를 예약해 두고 두 요청이 함께 나가게 한다.
  def press_together(form)
    at = (Time.now.to_f * 1000).to_i + 1500
    [:worker, :manager].each do |who|
      using_session(who) do
        page.execute_script("const f = document.getElementById(arguments[0]); f.setAttribute('data-old', '1'); setTimeout(() => f.querySelector('button[type=submit]').click(), arguments[1] - Date.now())", form, at)
      end
    end
    [:worker, :manager].map do |who|
      using_session(who) do
        assert_no_selector "[data-old]", visible: :all, wait: 15
        # 등록 창은 서서히 나타나므로 거절 문구가 바로 보이지 않을 수 있다. 완료 문구나 거절 문구가 보일 때까지 기다린다.
        shown = find("#outbound_notice, ##{form} [role=alert]", wait: 15)
        shown[:id] == "outbound_notice" ? :done : shown.text
      end
    end
  end

  def each_fills(path, form, worker:, manager:)
    { worker: worker, manager: manager }.each { |who, fields| using_session(who) { fill(path, form, fields) } }
  end

  test "UAT-02-3 two people press at the same moment: one order number, one stock, one task, and nothing is counted twice" do
    @lab.run(8) # 저장 90
    both_login
    order = { ship_to_party_id: "2", ext_order_no: "SO-A", product_id: "1", request_qty: "60" }
    each_fills(outbound_form_path("order"), "outbound_order", worker: order, manager: order)
    results = press_together("outbound_order")
    assert_equal 1, results.count(:done), results.inspect
    assert_equal 1, Wms::Sql.value("SELECT count(*) FROM outbound_order").to_i

    manager do
      fill(outbound_form_path("order"), "outbound_order", order.merge(ext_order_no: "SO-B"))
      press("outbound_order")
      assert_selector "#outbound_notice", text: "1. 출고 지시 완료"
    end
    first, second = Wms::Sql.all("SELECT outbound_line_id FROM outbound_line ORDER BY 1").pluck(:outbound_line_id)
    # 재고 90 을 두 주문이 60 씩 동시에 예약한다. 먼저 온 60 만 잡히고 다른 쪽은 거절된다. 모자라면 일부만 예약하지 않는다.
    worker { fill(outbound_form_path("reserve", first), "outbound_reserve", { source_id: "RS-A", reserve_qty: "60" }) }
    manager { fill(outbound_form_path("reserve", second), "outbound_reserve", { source_id: "RS-B", reserve_qty: "60" }) }
    results = press_together("outbound_reserve")
    assert_equal 1, results.count(:done), results.inspect
    assert_includes (results - [:done]).first, "가용 재고가 부족합니다"
    assert_equal 60, Wms::Sql.value("SELECT sum(open_qty) FROM stock_commitment").to_i
    assert_equal [90, 0, 0, 30], quantities

    full = Wms::Sql.value("SELECT outbound_line_id FROM stock_commitment WHERE open_qty=60").to_i
    worker do
      { "allocate" => { source_id: "AL-1", allocate_qty: "60" }, "pick_task" => { task_no: "TK-1", to_location_id: "3", request_qty: "60" } }.each do |step, fields|
        fill(outbound_form_path(step, full), "outbound_#{step}", fields)
        press("outbound_#{step}")
        assert_selector "#outbound_notice", text: "완료"
      end
    end
    # 같은 피킹지시를 두 사람이 동시에 전부 실행한다. 한 번만 옮겨진다.
    each_fills(outbound_form_path("pick_execute", full), "outbound_pick_execute", worker: { source_id: "PK-W", pick_qty: "60" }, manager: { source_id: "PK-M", pick_qty: "60" })
    results = press_together("outbound_pick_execute")
    assert_equal 1, results.count(:done), results.inspect
    assert_equal [30, 60, 0, 30], quantities
    assert_invariants_clean
  end
end
