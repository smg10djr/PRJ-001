module Wms
  # UI-DESIGN-01: 첫 화면 현황. 창고·화주 한 쌍의 읽기 전용 조회이며 트랜잭션을 열지 않는다.
  # 단계 건수는 "지금 그 단계에 처리할 수량이 남은 줄"의 수다. 남은 수량의 정의는 엔진의 한도 검사와 같고
  # 소수 3자리로 반올림해 비교한다 (ADR-DEV-005). 상품마다 단위가 달라 수량은 합치지 않는다.
  # SQL-08: 단계마다 한 문장이며 반복 조회는 없다. 창고·화주로 한정하지만 끝난 줄까지 읽으므로 읽는 양은 이력에 비례해 는다.
  module DashboardQuery
    PRODUCT_LIMIT = 10

    # 도착 줄의 입고장 보관 수량 (ReceiptPreview 와 같은 정의).
    CUSTODY = "(SELECT COALESCE(SUM(CASE WHEN m.to_location_id=a.dock_location_id THEN m.qty ELSE 0 END),0) " \
              "- COALESCE(SUM(CASE WHEN m.from_location_id=a.dock_location_id THEN m.qty ELSE 0 END),0) " \
              "FROM custody_movement m WHERE m.arrival_line_id=al.arrival_line_id)".freeze

    ARRIVAL_LINES = "FROM arrival_line al JOIN arrival a ON a.arrival_id=al.arrival_id WHERE a.warehouse_id=? AND al.owner_id=?".freeze

    TASK_LINES = "FROM warehouse_task_line t JOIN warehouse_task w ON w.task_id=t.task_id WHERE w.warehouse_id=? AND w.owner_id=? " \
                 "AND w.task_type=%s AND t.status IN ('READY','IN_PROGRESS') AND ROUND(t.request_qty-t.completed_qty-t.cancelled_qty,3)>0".freeze

    CLAIMS = "FROM stock_commitment k WHERE k.warehouse_id=? AND k.owner_id=? AND k.commitment_stage=%s AND ROUND(k.open_qty,3)>0".freeze

    # 검수 한 건에서 아직 출고할 수 있는 합격 수량 (v_check_remaining.remaining_qty 와 같은 계산).
    PASS_LEFT = "c.pass_qty " \
                "+ COALESCE((SELECT SUM(x.qty) FROM check_action x WHERE x.check_id=c.check_id AND x.action='PASS'),0) " \
                "- COALESCE((SELECT SUM(x.qty) FROM check_action x WHERE x.check_id=c.check_id AND x.action='VOID_PASS'),0) " \
                "- COALESCE((SELECT SUM(u.use_qty) FROM ship_check_use u WHERE u.check_id=c.check_id),0)".freeze

    # 피킹 완료 번호 하나의 (합격 잔량 + 처분하지 않은 불합격). 엔진 CHECK_LIMIT 의 pending 과 같다.
    CHECK_PENDING = "(SELECT COALESCE(SUM(#{PASS_LEFT} + #{ExceptionStatusQuery::FAILED}),0) FROM outbound_check c " \
                    "WHERE c.commitment_id=k.commitment_id AND c.status='ACTIVE')".freeze

    # key => [단계 이름, FROM/WHERE]. 모든 문장의 바인딩은 (창고, 화주) 두 개다.
    INBOUND = {
      arrival: ["도착 등록", "FROM inbound_line l JOIN inbound_order o ON o.inbound_id=l.inbound_id WHERE o.warehouse_id=? AND o.owner_id=? " \
                        "AND ROUND(l.plan_base_qty - COALESCE((SELECT SUM(x.arrived_base_qty) FROM arrival_line x WHERE x.inbound_line_id=l.inbound_line_id),0),3)>0"],
      inspection: ["검수", "#{ARRIVAL_LINES} AND ROUND(al.arrived_base_qty - COALESCE((SELECT SUM(i.pass_qty+i.fail_qty) FROM inspection i " \
                        "WHERE i.arrival_line_id=al.arrival_line_id AND i.status='ACTIVE'),0),3)>0 AND ROUND(#{CUSTODY},3)>0"],
      receipt: ["입고 확정", "#{ARRIVAL_LINES} AND ROUND(COALESCE((SELECT SUM(i.pass_qty) FROM inspection i WHERE i.arrival_line_id=al.arrival_line_id " \
                         "AND i.status='ACTIVE'),0) - COALESCE((SELECT SUM(r.confirmed_qty) FROM receipt_line r WHERE r.arrival_line_id=al.arrival_line_id),0),3)>0 " \
                         "AND ROUND(#{CUSTODY},3)>0"]
    }.freeze

    PUTAWAY = {
      task: ["적치 지시", "FROM receipt_line r JOIN stock_slice s ON s.slice_id=r.slice_id WHERE s.warehouse_id=? AND s.owner_id=? " \
                     "AND ROUND(r.confirmed_qty - COALESCE((SELECT SUM(t.request_qty-t.cancelled_qty) FROM warehouse_task_line t " \
                     "WHERE t.receipt_line_id=r.receipt_line_id),0),3)>0"],
      execute: ["적치 실행", format(TASK_LINES, "'PUTAWAY'")]
    }.freeze

    OUTBOUND = {
      reserve: ["재고 예약", "FROM outbound_line l JOIN outbound_order o ON o.outbound_id=l.outbound_id WHERE l.warehouse_id=? AND l.owner_id=? " \
                        "AND o.status IN ('REQUESTED','PARTIALLY_SHIPPED') AND ROUND(l.request_qty-l.issued_qty-l.cancelled_qty " \
                        "- COALESCE((SELECT SUM(x.open_qty) FROM stock_commitment x WHERE x.outbound_line_id=l.outbound_line_id),0),3)>0"],
      allocate: ["구획 할당", format(CLAIMS, "'UNALLOCATED'")],
      pick_task: ["피킹지시 만들기", "#{format(CLAIMS, "'ALLOCATED'")} AND ROUND(k.open_qty - COALESCE((SELECT SUM(t.request_qty-t.completed_qty-t.cancelled_qty) " \
                              "FROM warehouse_task_line t WHERE t.commitment_id=k.commitment_id),0),3)>0"],
      pick_execute: ["피킹 실행", format(TASK_LINES, "'PICK'")],
      check: ["출고 검수", "#{format(CLAIMS, "'PICKED'")} AND ROUND(k.open_qty - #{CHECK_PENDING},3)>0"],
      ship: ["출고 확정", "#{format(CLAIMS, "'PICKED'")} AND ROUND((SELECT COALESCE(SUM(#{PASS_LEFT}),0) FROM outbound_check c " \
                       "WHERE c.commitment_id=k.commitment_id AND c.status='ACTIVE'),3)>0"]
    }.freeze

    ATTENTION = {
      shortage: ["해결되지 않은 부족 건", "FROM v_shortage_status v JOIN outbound_line l ON l.outbound_line_id=v.outbound_line_id " \
                                 "WHERE l.warehouse_id=? AND l.owner_id=? AND (v.unresolved_qty>0 OR v.investigation_open=1)"],
      failed_check: ["처분을 기다리는 검수 불합격", "FROM outbound_check c JOIN stock_commitment k ON k.commitment_id=c.commitment_id " \
                                        "WHERE k.warehouse_id=? AND k.owner_id=? AND k.commitment_stage='PICKED' AND c.status='ACTIVE' " \
                                        "AND c.fail_qty>0 AND #{ExceptionStatusQuery::FAILED}>0"],
      hold: ["풀지 않은 보류", "FROM stock_hold h JOIN stock_slice s ON s.slice_id=h.slice_id WHERE s.warehouse_id=? AND s.owner_id=? " \
                        "AND h.released_at IS NULL AND h.hold_reason<>'PICK_SHORTAGE'"]
    }.freeze

    STOCK_SQL = <<~SQL.freeze
      SELECT s.product_id, p.product_code, p.name, p.base_uom, ROUND(SUM(s.on_hand_qty),3) AS on_hand_qty, ROUND(SUM(s.allocated_qty),3) AS allocated_qty,
             ROUND(SUM(COALESCE((SELECT SUM(h.hold_qty) FROM stock_hold h WHERE h.slice_id=s.slice_id AND h.released_at IS NULL),0)),3) AS held_qty
      FROM stock_slice s JOIN product p ON p.product_id=s.product_id
      WHERE s.warehouse_id=? AND s.owner_id=?
      GROUP BY s.product_id, p.product_code, p.name, p.base_uom
      HAVING ROUND(SUM(s.on_hand_qty),3)<>0
      ORDER BY s.product_id
      LIMIT ?
    SQL

    module_function

    # { key => { label:, count: } }, 단계 순서대로.
    def counts(stages, warehouse_id:, owner_id:)
      stages.to_h do |key, (label, from)|
        [key, { label: label, count: Sql.value("SELECT COUNT(*) #{from}", warehouse_id, owner_id).to_i }]
      end
    end

    # 보유 수량이 있는 상품(번호순, 최대 limit 건)과 v_availability 의 가용량. 문장 수는 2개다.
    def products(warehouse_id:, owner_id:, limit: PRODUCT_LIMIT)
      rows = Sql.all(STOCK_SQL, warehouse_id, owner_id, limit + 1)
      more = rows.size > limit
      rows = rows.first(limit)
      return { rows: [], more: false } if rows.empty?

      ids = rows.map { |row| row[:product_id] }
      available = Sql.all("SELECT product_id, raw_available FROM v_availability WHERE warehouse_id=? AND owner_id=? AND product_id IN (#{(['?'] * ids.size).join(',')})",
                          warehouse_id, owner_id, *ids).to_h { |row| [row[:product_id], row[:raw_available]] }
      items = rows.map do |row|
        { product: "#{row[:product_code]} · #{row[:name]}", unit: row[:base_uom], on_hand_qty: Qty.text(row[:on_hand_qty]),
          allocated_qty: Qty.text(row[:allocated_qty]), held_qty: Qty.text(row[:held_qty]),
          available_qty: available.key?(row[:product_id]) ? Qty.text(available[row[:product_id]]) : nil }
      end
      { rows: items, more: more }
    end
  end
end
