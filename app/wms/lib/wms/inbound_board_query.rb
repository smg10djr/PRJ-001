module Wms
  # UI-DESIGN-02: 반입 화면의 목록(예정 줄)과 상세 패널. 창고·화주 한 쌍의 읽기 전용 조회이며 트랜잭션을 열지 않는다 (SQL-01).
  # 대기 수량은 첫 화면·메뉴 건수(DashboardQuery)와 같은 정의다. 소수 3자리로 비교한다 (ADR-DEV-005).
  # 처리할 것이 남은 줄을 먼저, 그다음 최신순으로 LIMIT 만큼 준다 (SQL-02). 순서를 정하려면 끝난 줄까지 읽으므로
  # 읽는 양은 이력에 비례해 는다. 대량 데이터의 비용은 재지 않았다 (P08).
  module InboundBoardQuery
    LIMIT = 200
    HISTORY_LIMIT = 50

    # 단계: 키(화면의 act) => 이름. 처음으로 대기 수량이 있는 단계가 줄의 상태다.
    STEPS = { "arrival" => "도착", "inspection" => "검수", "receipt" => "반입 확정", "custody_return" => "반송", "task" => "적치지시", "execute" => "적치" }.freeze
    TYPE_NAMES = { "PURCHASE" => "구매", "TRANSFER" => "이동" }.freeze

    # 도착 줄 하나의 수량. WHERE 는 호출한 쪽이 붙인다.
    ARRIVAL_COLUMNS = <<~SQL.freeze
      al.arrival_line_id, al.inbound_line_id, al.arrived_base_qty AS arrived, al.actual_product_id, al.lot_id, #{DashboardQuery::CUSTODY} AS custody,
      COALESCE((SELECT SUM(i.pass_qty) FROM inspection i WHERE i.arrival_line_id=al.arrival_line_id AND i.status='ACTIVE'),0) AS passed,
      COALESCE((SELECT SUM(i.fail_qty) FROM inspection i WHERE i.arrival_line_id=al.arrival_line_id AND i.status='ACTIVE'),0) AS failed,
      COALESCE((SELECT SUM(m.qty) FROM custody_movement m WHERE m.arrival_line_id=al.arrival_line_id AND m.move_type='RETURN'),0) AS returned,
      COALESCE((SELECT SUM(r.confirmed_qty) FROM receipt_line r WHERE r.arrival_line_id=al.arrival_line_id),0) AS confirmed,
      COALESCE((SELECT SUM(t.request_qty-t.cancelled_qty) FROM warehouse_task_line t JOIN receipt_line r ON r.receipt_line_id=t.receipt_line_id WHERE r.arrival_line_id=al.arrival_line_id),0) AS tasked,
      COALESCE((SELECT SUM(t.completed_qty) FROM warehouse_task_line t JOIN receipt_line r ON r.receipt_line_id=t.receipt_line_id WHERE r.arrival_line_id=al.arrival_line_id),0) AS stored
    SQL

    LINE_COLUMNS = <<~SQL.freeze
      l.inbound_line_id, l.line_no, l.revision_no, l.product_id, l.plan_base_qty, o.doc_no, o.inbound_type, o.source_party_id,
      v.name AS vendor_name, p.product_code, p.name AS product_name
    SQL

    LINE_JOINS = "FROM inbound_line l JOIN inbound_order o ON o.inbound_id=l.inbound_id " \
                 "JOIN product p ON p.product_id=l.product_id LEFT JOIN party v ON v.party_id=o.source_party_id".freeze

    LINES_CTE = <<~SQL.freeze
      WITH f AS (
        SELECT #{ARRIVAL_COLUMNS}
        FROM arrival_line al JOIN arrival a ON a.arrival_id=al.arrival_id WHERE a.warehouse_id=? AND al.owner_id=?),
      g AS (
        SELECT inbound_line_id, SUM(arrived) AS arrived, SUM(passed) AS passed, SUM(failed) AS failed, SUM(confirmed) AS confirmed,
               SUM(returned) AS returned, SUM(tasked) AS tasked, SUM(stored) AS stored,
               SUM(CASE WHEN ROUND(arrived-passed-failed,3)>0 AND ROUND(custody,3)>0 THEN 1 ELSE 0 END) AS inspection_open,
               SUM(CASE WHEN ROUND(passed-confirmed,3)>0 AND ROUND(custody,3)>0 THEN 1 ELSE 0 END) AS receipt_open,
               SUM(CASE WHEN ROUND(failed-returned,3)>0 AND ROUND(custody,3)>0 THEN 1 ELSE 0 END) AS return_open,
               SUM(CASE WHEN ROUND(confirmed-tasked,3)>0 THEN 1 ELSE 0 END) AS task_open,
               SUM(CASE WHEN ROUND(tasked-stored,3)>0 THEN 1 ELSE 0 END) AS execute_open
        FROM f GROUP BY inbound_line_id),
      n AS (
        SELECT #{LINE_COLUMNS},
               COALESCE(g.arrived,0) AS arrived, COALESCE(g.passed,0) AS passed, COALESCE(g.failed,0) AS failed, COALESCE(g.confirmed,0) AS confirmed,
               COALESCE(g.returned,0) AS returned, COALESCE(g.tasked,0) AS tasked, COALESCE(g.stored,0) AS stored,
               CASE WHEN ROUND(l.plan_base_qty-COALESCE(g.arrived,0),3)>0 THEN 1 ELSE 0 END AS arrival_open,
               COALESCE(g.inspection_open,0) AS inspection_open, COALESCE(g.receipt_open,0) AS receipt_open, COALESCE(g.return_open,0) AS return_open,
               COALESCE(g.task_open,0) AS task_open, COALESCE(g.execute_open,0) AS execute_open
        #{LINE_JOINS} LEFT JOIN g ON g.inbound_line_id=l.inbound_line_id
        WHERE o.warehouse_id=? AND o.owner_id=?)
    SQL

    ROWS_SQL = <<~SQL.freeze
      #{LINES_CTE}
      SELECT * FROM n WHERE 1=1 /*filter*/
      ORDER BY CASE WHEN arrival_open+inspection_open+receipt_open+return_open+task_open+execute_open>0 THEN 0 ELSE 1 END, inbound_line_id DESC
      LIMIT ?
    SQL

    FILTER_COLUMNS = { "doc" => %w[doc_no], "party" => "source_party_id", "product" => "product_id", "q" => %w[doc_no vendor_name product_code product_name], "kind" => "inbound_type" }.freeze

    OPEN_KEYS = { "arrival" => :arrival_open, "inspection" => :inspection_open, "receipt" => :receipt_open,
                  "custody_return" => :return_open, "task" => :task_open, "execute" => :execute_open }.freeze

    LINE_SQL = "SELECT #{LINE_COLUMNS} #{LINE_JOINS} WHERE o.warehouse_id=? AND o.owner_id=? AND l.inbound_line_id=?".freeze

    ARRIVALS_SQL = <<~SQL.freeze
      SELECT a.doc_no AS arrival_doc_no, #{ARRIVAL_COLUMNS},
             (SELECT COALESCE(MAX(i.portion_no),0)+1 FROM inspection i WHERE i.arrival_line_id=al.arrival_line_id) AS next_portion
      FROM arrival_line al JOIN arrival a ON a.arrival_id=al.arrival_id WHERE al.inbound_line_id=? AND a.warehouse_id=? AND al.owner_id=?
      ORDER BY al.arrival_line_id
    SQL

    INSPECTIONS_SQL = <<~SQL.freeze
      SELECT i.inspection_id, i.arrival_line_id, i.portion_no, i.pass_qty, i.fail_qty,
             ROUND(i.pass_qty-COALESCE((SELECT SUM(r.confirmed_qty) FROM receipt_line r WHERE r.inspection_id=i.inspection_id),0),3) AS open_qty
      FROM arrival_line al JOIN inspection i ON i.arrival_line_id=al.arrival_line_id
      WHERE al.inbound_line_id=? AND al.owner_id=? AND i.status='ACTIVE' ORDER BY i.inspection_id
    SQL

    # 이력: 그 줄의 도착·검수·반송·확정·적치지시를 처리 순서(단계)대로. 처리 시각과 사람은 문서에 모두 있지 않아 보이지 않는다.
    HISTORY_SQL = <<~SQL.freeze
      SELECT 1 AS step, al.arrival_line_id AS id, '도착' AS verb, al.arrived_base_qty AS qty, a.doc_no AS note, NULL AS fail_qty
      FROM arrival_line al JOIN arrival a ON a.arrival_id=al.arrival_id WHERE al.inbound_line_id=?
      UNION ALL
      SELECT 2, i.inspection_id, '검수', i.pass_qty+i.fail_qty, i.portion_no || '회차', i.fail_qty
      FROM arrival_line al JOIN inspection i ON i.arrival_line_id=al.arrival_line_id WHERE al.inbound_line_id=? AND i.status='ACTIVE'
      UNION ALL
      SELECT 3, r.receipt_line_id, '반입 확정', r.confirmed_qty, '반입 번호 ' || r.receipt_id, NULL
      FROM arrival_line al JOIN receipt_line r ON r.arrival_line_id=al.arrival_line_id WHERE al.inbound_line_id=?
      UNION ALL
      SELECT 4, m.custody_move_id, '반송', m.qty, NULL, NULL
      FROM arrival_line al JOIN custody_movement m ON m.arrival_line_id=al.arrival_line_id WHERE al.inbound_line_id=? AND m.move_type='RETURN'
      UNION ALL
      SELECT 5, t.task_line_id, '적치지시', t.request_qty-t.cancelled_qty, h.task_no, NULL
      FROM arrival_line al JOIN receipt_line r ON r.arrival_line_id=al.arrival_line_id
      JOIN warehouse_task_line t ON t.receipt_line_id=r.receipt_line_id JOIN warehouse_task h ON h.task_id=t.task_id WHERE al.inbound_line_id=?
      ORDER BY step DESC, id DESC LIMIT ?
    SQL

    STOCK_SQL = <<~SQL.freeze
      SELECT l.location_type, s.location_id, l.location_code, ROUND(SUM(s.on_hand_qty),3) AS on_hand, ROUND(SUM(s.allocated_qty),3) AS allocated,
             ROUND(SUM(#{DashboardQuery::HELD}),3) AS held, ROUND(SUM(#{DashboardQuery::EXCLUDED}),3) AS excluded
      FROM stock_slice s JOIN location l ON l.location_id=s.location_id WHERE s.warehouse_id=? AND s.owner_id=? AND s.product_id=?
      GROUP BY s.location_id, l.location_type, l.location_code HAVING ROUND(SUM(s.on_hand_qty),3)>0 ORDER BY s.location_id LIMIT ?
    SQL

    module_function

    def rows(warehouse_id:, owner_id:, filters: {}, limit: LIMIT)
      where, binds = BoardFilter.where(filters, FILTER_COLUMNS)
      Sql.all(ROWS_SQL.sub("/*filter*/", where), warehouse_id, owner_id, warehouse_id, owner_id, *binds, limit).map { |r| row(r) }
    end

    # 목록 한 줄 (LINES_CTE 의 n 한 행).
    def row(r)
      quantities = %i[arrived passed failed confirmed returned tasked stored].to_h { |key| [key, decimal(r[key])] }
      open = OPEN_KEYS.select { |_step, key| r[key].to_i.positive? }.keys
      plan = decimal(r[:plan_base_qty])
      goal = plan - quantities[:failed]
      line(r).merge(quantities, line_id: r[:inbound_line_id], open: open, status: status(open), done: quantities[:confirmed] + quantities[:failed] >= plan,
                    rate: goal.positive? ? [(quantities[:stored] * 100 / goal).round, 100].min : 0)
    end

    # 한 줄의 상세. 이 창고·화주의 줄이 아니면 nil.
    def detail(warehouse_id:, owner_id:, line_id:)
      row = Sql.one(LINE_SQL, warehouse_id, owner_id, line_id)
      return unless row

      arrivals = Sql.all(ARRIVALS_SQL, line_id, warehouse_id, owner_id).map { |a| arrival(a) }
      custody = arrivals.to_h { |a| [a[:arrival_line_id], a[:custody]] }
      inspections = Sql.all(INSPECTIONS_SQL, line_id, owner_id).map do |i|
        { inspection_id: i[:inspection_id], arrival_line_id: i[:arrival_line_id], portion_no: i[:portion_no],
          open_qty: [[decimal(i[:open_qty]), custody.fetch(i[:arrival_line_id], 0)].min, 0].max }
      end
      sum = ->(key) { arrivals.sum(BigDecimal(0)) { |a| a[key] } }
      totals = %i[arrived passed failed confirmed returned tasked stored].to_h { |key| [key, sum.(key)] }
      plan = decimal(row[:plan_base_qty])
      waits = { "arrival" => plan - totals[:arrived], "inspection" => sum.(:inspection_wait), "receipt" => sum.(:receipt_wait),
                "custody_return" => sum.(:return_wait), "task" => totals[:confirmed] - totals[:tasked], "execute" => totals[:tasked] - totals[:stored] }
      open = waits.select { |_step, qty| qty.round(3).positive? }.keys
      line(row).merge(totals, line_id: row[:inbound_line_id], arrivals: arrivals, inspections: inspections, waits: waits, open: open, status: status(open))
    end

    def history(line_id:, limit: HISTORY_LIMIT)
      Sql.all(HISTORY_SQL, *([line_id] * 5), limit).map do |r|
        fail_qty = decimal(r[:fail_qty])
        { verb: r[:verb], qty: decimal(r[:qty]), note: [r[:note], ("불합격 #{Qty.short(fail_qty)}" if fail_qty.positive?)].compact.join(", ") }
      end
    end

    def stock(warehouse_id:, owner_id:, product_id:, limit: HISTORY_LIMIT)
      Sql.all(STOCK_SQL, warehouse_id, owner_id, product_id, limit).map do |r|
        on, allocated, held, excluded = %i[on_hand allocated held excluded].map { |key| decimal(r[key]) }
        { place: "#{DashboardQuery::ZONES.fetch(r[:location_type], r[:location_type])} #{r[:location_code] || r[:location_id]}", on_hand: on, allocated: allocated, held: held, wait: excluded, free: on - allocated - held - excluded }
      end
    end

    # 예정 줄 번호를 찾는다 (등록 후 그 줄을 열기 위한 것). 권한 확인은 읽는 쪽에서 한다.
    def line_of_arrival(arrival_line_id) = Sql.value("SELECT inbound_line_id FROM arrival_line WHERE arrival_line_id=?", arrival_line_id)

    def arrival(a)
      values = %i[arrived custody passed failed returned confirmed tasked stored].to_h { |key| [key, decimal(a[key])] }
      wait = ->(qty) { [[qty, values[:custody]].min, 0].max }
      values.merge(arrival_line_id: a[:arrival_line_id], doc_no: a[:arrival_doc_no], actual_product_id: a[:actual_product_id], lot_id: a[:lot_id], next_portion: a[:next_portion],
                   inspection_wait: wait.(values[:arrived] - values[:passed] - values[:failed]),
                   receipt_wait: wait.(values[:passed] - values[:confirmed]), return_wait: wait.(values[:failed] - values[:returned]))
    end

    def line(r)
      { inbound_line_id: r[:inbound_line_id], revision_no: r[:revision_no], product_id: r[:product_id], plan: decimal(r[:plan_base_qty]), doc_no: r[:doc_no],
        type_name: TYPE_NAMES.fetch(r[:inbound_type], r[:inbound_type]), vendor: r[:vendor_name],
        product_code: r[:product_code] || r[:product_id].to_s, product_name: r[:product_name] || "상품 #{r[:product_id]}" }
    end

    def status(open)
      step = STEPS.keys.find { |key| open.include?(key) }
      return { text: "완료", tone: "ok" } unless step

      { text: "#{STEPS[step]} 대기", tone: %w[arrival task].include?(step) ? "neutral" : "info" }
    end

    def decimal(value) = DashboardQuery.decimal(value)
  end
end
