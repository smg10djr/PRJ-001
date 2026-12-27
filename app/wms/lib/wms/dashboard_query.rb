module Wms
  # UI-DESIGN-01: 첫 화면 현황과 공통 메뉴의 건수. 창고·화주 한 쌍의 읽기 전용 조회이며 트랜잭션을 열지 않는다.
  # 단계의 처리·대기 수량은 엔진의 한도 검사와 같은 정의로 줄마다 구하고 DB 에서 합친다 (SQL-05). 소수 3자리로 비교한다 (ADR-DEV-005).
  # 창고·화주로 한정하지만 끝난 줄까지 읽으므로 읽는 양은 이력에 비례해 는다. 대량 데이터의 비용은 재지 않았다 (P08).
  module DashboardQuery
    ALERT_LIMIT = 50

    # 도착 줄의 입고장 보관 수량 (ReceiptPreview 와 같은 정의).
    CUSTODY = "(SELECT COALESCE(SUM(CASE WHEN m.to_location_id=a.dock_location_id THEN m.qty ELSE 0 END),0) " \
              "- COALESCE(SUM(CASE WHEN m.from_location_id=a.dock_location_id THEN m.qty ELSE 0 END),0) " \
              "FROM custody_movement m WHERE m.arrival_line_id=al.arrival_line_id)".freeze

    INBOUND_STAGES = { arrival: "도착", inspection: "검수", receipt: "반입 확정", task: "적치지시", execute: "적치" }.freeze
    OUTBOUND_STAGES = { reserve: "예약", allocate: "할당", pick_task: "피킹지시", pick_execute: "피킹", check: "출고 검수", ship: "출고 확정" }.freeze

    # a 와 b 중 작은 값. 0 보다 작으면 0.
    capped = ->(a, b) { "(CASE WHEN ROUND(#{a},3)<=0 OR ROUND(#{b},3)<=0 THEN 0 WHEN #{a}<#{b} THEN ROUND(#{a},3) ELSE ROUND(#{b},3) END)" }
    floor = ->(a) { "(CASE WHEN ROUND(#{a},3)>0 THEN ROUND(#{a},3) ELSE 0 END)" }
    totals = lambda do |stages|
      stages.flat_map do |key|
        ["ROUND(COALESCE(SUM(#{key}_done),0),3) AS #{key}_done", "ROUND(COALESCE(SUM(#{key}_wait),0),3) AS #{key}_wait",
         "COALESCE(SUM(CASE WHEN #{key}_wait>0 THEN 1 ELSE 0 END),0) AS #{key}_lines"]
      end.join(", ")
    end
    any = ->(columns) { "COALESCE(SUM(CASE WHEN #{columns.map { |c| "#{c}>0" }.join(' OR ')} THEN 1 ELSE 0 END),0)" }

    # 도착 줄마다 구한 값을 예정 줄로 모은다. 예정 없이 도착한 줄은 도착 수량을 예정으로 본다.
    INBOUND_SQL = <<~SQL.freeze
      WITH f AS (
        SELECT al.inbound_line_id, al.arrived_base_qty AS arrived, #{CUSTODY} AS custody,
               COALESCE((SELECT SUM(i.pass_qty) FROM inspection i WHERE i.arrival_line_id=al.arrival_line_id AND i.status='ACTIVE'),0) AS passed,
               COALESCE((SELECT SUM(i.fail_qty) FROM inspection i WHERE i.arrival_line_id=al.arrival_line_id AND i.status='ACTIVE'),0) AS failed,
               COALESCE((SELECT SUM(m.qty) FROM custody_movement m WHERE m.arrival_line_id=al.arrival_line_id AND m.move_type='RETURN'),0) AS returned,
               COALESCE((SELECT SUM(r.confirmed_qty) FROM receipt_line r WHERE r.arrival_line_id=al.arrival_line_id),0) AS confirmed,
               COALESCE((SELECT SUM(t.request_qty-t.cancelled_qty) FROM warehouse_task_line t JOIN receipt_line r ON r.receipt_line_id=t.receipt_line_id WHERE r.arrival_line_id=al.arrival_line_id),0) AS tasked,
               COALESCE((SELECT SUM(t.completed_qty) FROM warehouse_task_line t JOIN receipt_line r ON r.receipt_line_id=t.receipt_line_id WHERE r.arrival_line_id=al.arrival_line_id),0) AS stored
        FROM arrival_line al JOIN arrival a ON a.arrival_id=al.arrival_id WHERE a.warehouse_id=? AND al.owner_id=?),
      g AS (
        SELECT inbound_line_id, arrived, passed+failed AS inspected, confirmed, tasked, stored,
               #{capped.('arrived-passed-failed', 'custody')} AS inspection_wait, #{capped.('passed-confirmed', 'custody')} AS receipt_wait,
               #{capped.('failed-returned', 'custody')} AS return_wait, #{floor.('confirmed-tasked')} AS task_wait, #{floor.('tasked-stored')} AS execute_wait
        FROM f),
      n AS (
        SELECT l.plan_base_qty AS goal, COALESCE(SUM(g.arrived),0) AS arrival_done, #{floor.('l.plan_base_qty-COALESCE(SUM(g.arrived),0)')} AS arrival_wait,
               COALESCE(SUM(g.inspected),0) AS inspection_done, COALESCE(SUM(g.inspection_wait),0) AS inspection_wait,
               COALESCE(SUM(g.confirmed),0) AS receipt_done, COALESCE(SUM(g.receipt_wait),0) AS receipt_wait, COALESCE(SUM(g.return_wait),0) AS return_wait,
               COALESCE(SUM(g.tasked),0) AS task_done, COALESCE(SUM(g.task_wait),0) AS task_wait,
               COALESCE(SUM(g.stored),0) AS execute_done, COALESCE(SUM(g.execute_wait),0) AS execute_wait
        FROM inbound_line l JOIN inbound_order o ON o.inbound_id=l.inbound_id LEFT JOIN g ON g.inbound_line_id=l.inbound_line_id
        WHERE o.warehouse_id=? AND o.owner_id=? GROUP BY l.inbound_line_id, l.plan_base_qty
        UNION ALL
        SELECT arrived, arrived, 0, inspected, inspection_wait, confirmed, receipt_wait, return_wait, tasked, task_wait, stored, execute_wait FROM g WHERE inbound_line_id IS NULL)
      SELECT COUNT(*) AS line_count, ROUND(COALESCE(SUM(goal),0),3) AS goal, #{totals.(INBOUND_STAGES.keys)},
             #{any.(%w[arrival_wait inspection_wait receipt_wait return_wait task_wait execute_wait])} AS open_lines,
             #{any.(%w[arrival_wait inspection_wait receipt_wait return_wait])} AS dock_lines, #{any.(%w[task_wait execute_wait])} AS putaway_lines
      FROM n
    SQL

    # 검수 한 건에서 아직 출고할 수 있는 합격 수량 (v_check_remaining.remaining_qty 와 같은 계산).
    PASS_LEFT = "(c.pass_qty + COALESCE((SELECT SUM(CASE x.action WHEN 'PASS' THEN x.qty WHEN 'VOID_PASS' THEN -x.qty ELSE 0 END) FROM check_action x WHERE x.check_id=c.check_id),0) " \
                "- COALESCE((SELECT SUM(u.use_qty) FROM ship_check_use u WHERE u.check_id=c.check_id),0))".freeze

    claim = ->(stage) { "COALESCE((SELECT SUM(k.open_qty) FROM stock_commitment k WHERE k.outbound_line_id=l.outbound_line_id AND k.commitment_stage='#{stage}'),0)" }
    checked = lambda do |value|
      "COALESCE((SELECT SUM(#{value}) FROM outbound_check c JOIN stock_commitment k ON k.commitment_id=c.commitment_id " \
        "WHERE k.outbound_line_id=l.outbound_line_id AND k.commitment_stage='PICKED' AND c.status='ACTIVE'),0)"
    end

    # 출고 줄 하나의 수량. outbound_line 은 l, outbound_order 는 o 다 (첫 화면과 출고 화면이 함께 쓴다).
    OUTBOUND_COLUMNS = <<~SQL.freeze
      l.request_qty-l.cancelled_qty AS goal, l.issued_qty AS issued, CASE WHEN o.status IN ('REQUESTED','PARTIALLY_SHIPPED') THEN 1 ELSE 0 END AS is_open,
             #{claim.('UNALLOCATED')} AS reserved, #{claim.('ALLOCATED')} AS allocated, #{claim.('PICKED')} AS picked,
             COALESCE((SELECT SUM(t.request_qty-t.completed_qty-t.cancelled_qty) FROM warehouse_task_line t JOIN stock_commitment k ON k.commitment_id=t.commitment_id
                       WHERE k.outbound_line_id=l.outbound_line_id AND k.commitment_stage='ALLOCATED'),0) AS tasked,
             #{checked.(PASS_LEFT)} AS passed, #{checked.(ExceptionStatusQuery::FAILED)} AS failed
    SQL

    OUTBOUND_SQL = <<~SQL.freeze
      WITH f AS (
        SELECT #{OUTBOUND_COLUMNS}
        FROM outbound_line l JOIN outbound_order o ON o.outbound_id=l.outbound_id WHERE l.warehouse_id=? AND l.owner_id=?),
      n AS (
        SELECT goal, issued, failed, issued+reserved+allocated+picked AS reserve_done, CASE WHEN is_open=1 THEN #{floor.('goal-issued-reserved-allocated-picked')} ELSE 0 END AS reserve_wait,
               issued+allocated+picked AS allocate_done, #{floor.('reserved')} AS allocate_wait, issued+picked+tasked AS pick_task_done, #{floor.('allocated-tasked')} AS pick_task_wait,
               issued+picked AS pick_execute_done, #{floor.('tasked')} AS pick_execute_wait, issued+passed+failed AS check_done, #{floor.('picked-passed-failed')} AS check_wait,
               issued AS ship_done, #{floor.('passed')} AS ship_wait
        FROM f)
      SELECT COUNT(*) AS line_count, ROUND(COALESCE(SUM(goal),0),3) AS goal, #{totals.(OUTBOUND_STAGES.keys)},
             #{any.(OUTBOUND_STAGES.keys.map { |key| "#{key}_wait" } + %w[failed])} AS open_lines
      FROM n
    SQL

    PRODUCT_NAME = "COALESCE(p.name, p.product_code, '상품 ' || p.product_id)".freeze

    # 예약하지 못한 수량이 가용보다 많은 출고 줄.
    SHORT_SQL = <<~SQL.freeze
      SELECT x.ext_order_no, x.product_name, x.need, v.raw_available FROM (
        SELECT o.ext_order_no, l.outbound_line_id, l.warehouse_id, l.owner_id, l.product_id, #{PRODUCT_NAME} AS product_name,
               ROUND(l.request_qty-l.issued_qty-l.cancelled_qty-COALESCE((SELECT SUM(k.open_qty) FROM stock_commitment k WHERE k.outbound_line_id=l.outbound_line_id),0),3) AS need
        FROM outbound_line l JOIN outbound_order o ON o.outbound_id=l.outbound_id JOIN product p ON p.product_id=l.product_id
        WHERE l.warehouse_id=? AND l.owner_id=? AND o.status IN ('REQUESTED','PARTIALLY_SHIPPED')) x
      JOIN v_availability v ON v.warehouse_id=x.warehouse_id AND v.owner_id=x.owner_id AND v.product_id=x.product_id
      WHERE x.need>0 AND ROUND(x.need-v.raw_available,3)>0 ORDER BY x.outbound_line_id LIMIT ?
    SQL

    CASE_SQL = <<~SQL.freeze
      SELECT v.case_id, #{PlaceNames.sql("v.location_id")} AS location, v.unresolved_qty, v.investigation_open, o.ext_order_no, #{PRODUCT_NAME} AS product_name,
             (SELECT MAX(CASE e.status WHEN 'APPROVED' THEN 2 ELSE 1 END) FROM count_evidence e WHERE e.hold_id=v.hold_id AND e.status IN ('PENDING','APPROVED')) AS count_step
      FROM v_shortage_status v JOIN outbound_line l ON l.outbound_line_id=v.outbound_line_id JOIN product p ON p.product_id=l.product_id
      LEFT JOIN outbound_order o ON o.outbound_id=l.outbound_id
      WHERE l.warehouse_id=? AND l.owner_id=? AND (v.unresolved_qty>0 OR v.investigation_open=1) ORDER BY v.case_id LIMIT ?
    SQL

    FAILED_SQL = <<~SQL.freeze
      SELECT c.check_id, o.ext_order_no, #{PRODUCT_NAME} AS product_name
      FROM outbound_check c JOIN stock_commitment k ON k.commitment_id=c.commitment_id JOIN outbound_line l ON l.outbound_line_id=k.outbound_line_id
      JOIN product p ON p.product_id=k.product_id LEFT JOIN outbound_order o ON o.outbound_id=l.outbound_id
      WHERE k.warehouse_id=? AND k.owner_id=? AND k.commitment_stage='PICKED' AND c.status='ACTIVE' AND c.fail_qty>0 AND #{ExceptionStatusQuery::FAILED}>0
      ORDER BY c.check_id LIMIT ?
    SQL

    ZONES = { "RECEIVING" => "입고장", "STORAGE" => "보관", "STAGING" => "출고 준비" }.freeze
    # 구획의 빈 수량 중 가용에 들어가지 않는 것(보관 구역 밖, 파손·격리, 실사 중). v_availability 와 같은 조건이다. stock_slice 는 s, location 은 l 이다.
    HELD = "COALESCE((SELECT SUM(h.hold_qty) FROM stock_hold h WHERE h.slice_id=s.slice_id AND h.released_at IS NULL),0)".freeze
    EXCLUDED = "CASE WHEN l.location_type='STORAGE' AND s.stock_status='AVAILABLE' AND NOT EXISTS (SELECT 1 FROM v_count_block b WHERE b.slice_id=s.slice_id) " \
               "THEN 0 ELSE s.on_hand_qty-s.allocated_qty-#{HELD} END".freeze
    ZONE_SQL = <<~SQL.freeze
      SELECT l.location_type, ROUND(SUM(s.on_hand_qty),3) AS on_hand, ROUND(SUM(s.allocated_qty),3) AS allocated,
             ROUND(SUM(#{HELD}),3) AS held, ROUND(SUM(#{EXCLUDED}),3) AS excluded
      FROM stock_slice s JOIN location l ON l.location_id=s.location_id WHERE s.warehouse_id=? AND s.owner_id=? GROUP BY l.location_type
    SQL

    module_function

    # { line_count:, goal:, open_lines:, stages: { key => { name:, done:, wait:, lines: } } }. 반입은 dock_lines, putaway_lines 도 준다.
    def inbound(warehouse_id:, owner_id:) = summary(Sql.one(INBOUND_SQL, warehouse_id, owner_id, warehouse_id, owner_id), INBOUND_STAGES)
    def outbound(warehouse_id:, owner_id:) = summary(Sql.one(OUTBOUND_SQL, warehouse_id, owner_id), OUTBOUND_STAGES)

    def summary(row, stages)
      { line_count: row[:line_count].to_i, goal: decimal(row[:goal]), open_lines: row[:open_lines].to_i, dock_lines: row[:dock_lines].to_i, putaway_lines: row[:putaway_lines].to_i,
        stages: stages.to_h { |key, name| [key, { name: name, done: decimal(row[:"#{key}_done"]), wait: decimal(row[:"#{key}_wait"]), lines: row[:"#{key}_lines"].to_i }] } }
    end

    # 확인할 것: 가용 부족, 부족 실사와 미해결 부족, 검수 불합격. 종류마다 최대 ALERT_LIMIT 건.
    def alerts(warehouse_id:, owner_id:)
      pair = [warehouse_id, owner_id, ALERT_LIMIT]
      short = Sql.all(SHORT_SQL, *pair).map do |r|
        { kind: :short, title: "#{r[:ext_order_no]} 가용 부족", text: "#{r[:product_name]} #{Qty.short(r[:need])}개 필요, 가용 #{Qty.short(r[:raw_available])}" }
      end
      cases = Sql.all(CASE_SQL, *pair).map do |r|
        next { kind: :case, line: "c#{r[:case_id]}", title: "#{r[:ext_order_no]} 부족", text: "#{r[:product_name]} #{Qty.short(r[:unresolved_qty])}개 미해결" } unless r[:investigation_open].to_i == 1

        { kind: :count, line: "c#{r[:case_id]}", title: "위치 #{r[:location]} 부족 실사", text: "#{r[:product_name]}, #{['등록 대기', '승인 대기', '확정 대기'][r[:count_step].to_i]}" }
      end
      short + cases + Sql.all(FAILED_SQL, *pair).map { |r| { kind: :failed, line: "f#{r[:check_id]}", title: "#{r[:ext_order_no]} 검수 불합격", text: "#{r[:product_name]}, 처분 대기" } }
    end

    # 구역 세 곳을 항상 같은 순서로 준다.
    def zones(warehouse_id:, owner_id:)
      rows = Sql.all(ZONE_SQL, warehouse_id, owner_id).index_by { |r| r[:location_type] }
      ZONES.map do |type, name|
        on, allocated, held, excluded = %i[on_hand allocated held excluded].map { |key| decimal(rows.dig(type, key)) }
        { name: name, on_hand: on, allocated: allocated, held: held, wait: excluded, free: on - allocated - held - excluded }
      end
    end

    def site(warehouse_id:, owner_id:)
      Sql.one("SELECT w.warehouse_code, p.name AS owner_name FROM warehouse w, party p WHERE w.warehouse_id=? AND p.party_id=?", warehouse_id, owner_id)
         .then { |r| { warehouse: r&.dig(:warehouse_code) || warehouse_id, owner: r&.dig(:owner_name) || owner_id } }
    end

    def decimal(value) = BigDecimal((value || 0).to_s).round(3)
  end
end
