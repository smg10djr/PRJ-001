module Wms
  # UI-DESIGN-03: 출고 화면의 목록(출고 줄)과 상세 패널. 창고·화주 한 쌍의 읽기 전용 조회이며 트랜잭션을 열지 않는다 (SQL-01).
  # 줄의 수량은 첫 화면·메뉴 건수와 같은 열(DashboardQuery::OUTBOUND_COLUMNS)이다. 소수 3자리로 비교한다 (ADR-DEV-005).
  # 처리할 것이 남은 줄을 먼저, 그다음 최신순으로 LIMIT 만큼 준다 (SQL-02). 순서와 탭 건수를 정하려면 끝난 줄까지 읽으므로
  # 읽는 양은 이력에 비례해 는다. 대량 데이터의 비용은 재지 않았다 (P08).
  module OutboundBoardQuery
    LIMIT = 200
    CHILD_LIMIT = 50

    STEPS = { "reserve" => "예약", "allocate" => "할당", "pick_task" => "피킹지시", "pick_execute" => "피킹", "check" => "검수", "ship" => "출고 확정" }.freeze
    EVENT_NAMES = { "RESERVE" => "예약", "UNRESERVE" => "예약 해제", "ALLOCATE" => "할당", "DEALLOCATE" => "할당 해제", "PICK" => "피킹",
                    "PICK_SHORTAGE" => "피킹 부족", "PICK_RETURN" => "피킹 되돌림", "SHIP" => "출고 확정" }.freeze

    LINE_SQL = <<~SQL.freeze
      SELECT l.outbound_line_id, l.product_id, o.ext_order_no, o.split_no, o.ship_to_party_id, d.name AS party_name, p.product_code, p.name AS product_name,
             v.raw_available, #{DashboardQuery::OUTBOUND_COLUMNS}
      FROM outbound_line l JOIN outbound_order o ON o.outbound_id=l.outbound_id JOIN product p ON p.product_id=l.product_id
      LEFT JOIN party d ON d.party_id=o.ship_to_party_id
      LEFT JOIN v_availability v ON v.warehouse_id=l.warehouse_id AND v.owner_id=l.owner_id AND v.product_id=l.product_id
      WHERE l.warehouse_id=? AND l.owner_id=?
    SQL

    ROWS_SQL = <<~SQL.freeze
      WITH f AS (#{LINE_SQL})
      SELECT * FROM f WHERE 1=1 /*filter*/
      ORDER BY CASE WHEN (is_open=1 AND ROUND(goal-issued,3)>0) OR ROUND(failed,3)>0 THEN 0 ELSE 1 END, outbound_line_id DESC
      LIMIT ?
    SQL

    # 줄의 예약·할당·피킹 재고. tasked 는 피킹하지 않은 지시 수량, passed·failed 는 검수의 남은 합격·처분 전 불합격이다.
    CLAIMS_SQL = <<~SQL.freeze
      SELECT k.commitment_id, k.slice_id, k.commitment_stage, k.open_qty, s.location_id,
             COALESCE((SELECT SUM(t.request_qty-t.completed_qty-t.cancelled_qty) FROM warehouse_task_line t WHERE t.commitment_id=k.commitment_id),0) AS tasked,
             COALESCE((SELECT SUM(#{DashboardQuery::PASS_LEFT}) FROM outbound_check c WHERE c.commitment_id=k.commitment_id AND c.status='ACTIVE'),0) AS passed,
             COALESCE((SELECT SUM(#{ExceptionStatusQuery::FAILED}) FROM outbound_check c WHERE c.commitment_id=k.commitment_id AND c.status='ACTIVE'),0) AS failed
      FROM stock_commitment k LEFT JOIN stock_slice s ON s.slice_id=k.slice_id
      WHERE k.outbound_line_id=? AND k.warehouse_id=? AND k.owner_id=? AND ROUND(k.open_qty,3)>0
      ORDER BY k.commitment_id LIMIT ?
    SQL

    TASKS_SQL = <<~SQL.freeze
      SELECT w.task_no, t.task_line_id, ROUND(t.request_qty-t.completed_qty-t.cancelled_qty,3) AS open_qty
      FROM stock_commitment k JOIN warehouse_task_line t ON t.commitment_id=k.commitment_id JOIN warehouse_task w ON w.task_id=t.task_id
      WHERE k.outbound_line_id=? AND w.warehouse_id=? AND w.owner_id=? AND w.task_type='PICK' AND t.status IN ('READY','IN_PROGRESS')
        AND ROUND(t.request_qty-t.completed_qty-t.cancelled_qty,3)>0
      ORDER BY t.task_line_id LIMIT ?
    SQL

    # 할당할 수 있는 구획: 저장 위치의 사용 가능 구획 중 빈 수량(보유 - 할당 - 보류)이 있는 것.
    SLICES_SQL = <<~SQL.freeze
      SELECT x.slice_id, x.location_id, x.free_qty FROM (
        SELECT s.slice_id, s.location_id,
               ROUND(s.on_hand_qty-s.allocated_qty-COALESCE((SELECT SUM(h.hold_qty) FROM stock_hold h WHERE h.slice_id=s.slice_id AND h.released_at IS NULL),0),3) AS free_qty
        FROM stock_slice s JOIN location l ON l.location_id=s.location_id
        WHERE s.warehouse_id=? AND s.owner_id=? AND s.product_id=? AND s.stock_status='AVAILABLE' AND l.location_type='STORAGE') x
      WHERE x.free_qty>0 ORDER BY x.location_id, x.slice_id LIMIT ?
    SQL

    # 이력: 그 줄(detail 에서 창고·화주를 확인한 줄)의 재고를 움직인 사건. 수량은 사건의 줄 중 가장 큰 증감이다.
    HISTORY_SQL = <<~SQL.freeze
      SELECT e.event_id, e.event_type, e.effective_date, e.source_key,
             MAX(CASE WHEN ABS(g.commitment_delta)>ABS(g.on_hand_delta) THEN ABS(g.commitment_delta) ELSE ABS(g.on_hand_delta) END) AS qty
      FROM stock_commitment k JOIN stock_ledger g ON g.commitment_id=k.commitment_id JOIN work_event e ON e.event_id=g.event_id
      WHERE k.outbound_line_id=?
      GROUP BY e.event_id, e.event_type, e.effective_date, e.source_key
      ORDER BY e.event_id DESC LIMIT ?
    SQL

    QUANTITIES = %i[goal issued reserved allocated picked tasked passed failed].freeze

    module_function

    FILTER_COLUMNS = { "doc" => %w[ext_order_no], "party" => "ship_to_party_id", "product" => "product_id",
                       "q" => %w[ext_order_no party_name product_code product_name] }.freeze

    def rows(warehouse_id:, owner_id:, filters: {}, limit: LIMIT)
      where, binds = BoardFilter.where(filters, FILTER_COLUMNS)
      Sql.all(ROWS_SQL.sub("/*filter*/", where), warehouse_id, owner_id, *binds, limit).map { |r| line(r) }
    end

    # 한 줄의 상세. 이 창고·화주의 줄이 아니면 nil.
    def detail(warehouse_id:, owner_id:, line_id:)
      row = Sql.one("#{LINE_SQL} AND l.outbound_line_id=?", warehouse_id, owner_id, line_id)
      return unless row

      claims = Sql.all(CLAIMS_SQL, line_id, warehouse_id, owner_id, CHILD_LIMIT).map do |c|
        open, tasked, passed, failed = %i[open_qty tasked passed failed].map { |key| decimal(c[key]) }
        { commitment_id: c[:commitment_id], slice_id: c[:slice_id], location_id: c[:location_id], stage: c[:commitment_stage],
          open_qty: open, tasked: tasked, passed: passed, failed: failed }
      end
      tasks = Sql.all(TASKS_SQL, line_id, warehouse_id, owner_id, CHILD_LIMIT).map { |t| { task_no: t[:task_no], task_line_id: t[:task_line_id], open_qty: decimal(t[:open_qty]) } }
      slices = Sql.all(SLICES_SQL, warehouse_id, owner_id, row[:product_id], CHILD_LIMIT).map { |s| { slice_id: s[:slice_id], location_id: s[:location_id], free: decimal(s[:free_qty]) } }
      line(row).merge(claims: claims, tasks: tasks, slices: slices)
    end

    def history(line_id:, limit: CHILD_LIMIT)
      Sql.all(HISTORY_SQL, line_id, limit).map do |r|
        { verb: EVENT_NAMES.fetch(r[:event_type], r[:event_type]), qty: decimal(r[:qty]), note: [r[:effective_date], r[:source_key]].compact.join(", ") }
      end
    end

    def stock(warehouse_id:, owner_id:, product_id:) = InboundBoardQuery.stock(warehouse_id: warehouse_id, owner_id: owner_id, product_id: product_id)

    def line(r)
      q = QUANTITIES.to_h { |key| [key, decimal(r[key])] }
      open_order = r[:is_open].to_i == 1
      positive = ->(value) { value.positive? ? value : BigDecimal(0) }
      waits = { "reserve" => open_order ? positive.(q[:goal] - q[:issued] - q[:reserved] - q[:allocated] - q[:picked]) : BigDecimal(0),
                "allocate" => q[:reserved], "pick_task" => positive.(q[:allocated] - q[:tasked]), "pick_execute" => q[:tasked],
                "check" => positive.(q[:picked] - q[:passed] - q[:failed]), "ship" => q[:passed] }
      open = waits.select { |_step, qty| qty.round(3).positive? }.keys
      available = decimal(r[:raw_available])
      { line_id: r[:outbound_line_id], product_id: r[:product_id], order_no: r[:ext_order_no], split_no: r[:split_no], party: r[:party_name],
        product_code: r[:product_code] || r[:product_id].to_s, product_name: r[:product_name] || "상품 #{r[:product_id]}", available: available,
        goal: q[:goal], failed: q[:failed], waits: waits, open: open,
        reserved_total: q[:issued] + q[:reserved] + q[:allocated] + q[:picked], allocated_total: q[:issued] + q[:allocated] + q[:picked],
        tasked_total: q[:issued] + q[:picked] + q[:tasked], picked_total: q[:issued] + q[:picked], checked_total: q[:issued] + q[:passed],
        issued: q[:issued], status: status(open, q, available), done: !open_order || (q[:goal] - q[:issued]).round(3) <= 0,
        rate: q[:goal].positive? ? [(q[:issued] * 100 / q[:goal]).round, 100].min : 0 }
    end

    def status(open, q, available)
      return { text: "재고 부족", tone: "bad" } if open == ["reserve"] && available <= 0

      step = STEPS.keys.find { |key| open.include?(key) }
      return { text: "#{STEPS[step]} 대기", tone: %w[reserve allocate pick_task].include?(step) ? "neutral" : "info" } if step
      return { text: "불합격 처분 대기", tone: "warn" } if q[:failed].positive?
      return { text: "취소", tone: "neutral" } if q[:goal] <= 0

      q[:issued] >= q[:goal] ? { text: "완료", tone: "ok" } : { text: "확인 필요", tone: "warn" }
    end

    def decimal(value) = DashboardQuery.decimal(value)
  end
end
