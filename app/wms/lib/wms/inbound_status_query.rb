module Wms
  # MVP S1 follow-up: inbound status of the newest plan lines of one warehouse and owner, for the inbound screen.
  # Read only. One statement, scoped by the order keys (SQL-01), newest first with a limit (SQL-02); the per-line sums
  # are correlated sub-queries over the page rows only, so the cost follows the limit, not the table size (SQL-08).
  # Quantities are summed and rounded to 3 decimals in the database (ADR-DEV-005). Pending follows LITE-01:
  # plan - confirmed, never below zero.
  module InboundStatusQuery
    DEFAULT_LIMIT = 20

    SQL = <<~SQL.freeze
      SELECT o.doc_no, o.inbound_type, l.inbound_line_id, l.revision_no, l.product_id, l.plan_base_qty,
             ROUND(COALESCE((SELECT SUM(cm.qty) FROM custody_movement cm JOIN arrival_line al ON al.arrival_line_id = cm.arrival_line_id
                             WHERE al.inbound_line_id = l.inbound_line_id AND cm.move_type = 'ARRIVAL'), 0), 3) AS arrived_qty,
             ROUND(COALESCE((SELECT SUM(rl.confirmed_qty) FROM receipt_line rl JOIN arrival_line al ON al.arrival_line_id = rl.arrival_line_id
                             WHERE al.inbound_line_id = l.inbound_line_id), 0), 3) AS confirmed_qty,
             ROUND(COALESCE((SELECT SUM(cm.qty) FROM custody_movement cm JOIN arrival_line al ON al.arrival_line_id = cm.arrival_line_id
                             WHERE al.inbound_line_id = l.inbound_line_id AND cm.move_type = 'RETURN'), 0), 3) AS returned_qty
      FROM inbound_line l JOIN inbound_order o ON o.inbound_id = l.inbound_id
      WHERE o.warehouse_id = ? AND o.owner_id = ?
      ORDER BY l.inbound_line_id DESC
      LIMIT ?
    SQL

    TYPE_NAMES = { "PURCHASE" => "구매", "TRANSFER" => "이동" }.freeze

    module_function

    def lines(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT)
      Sql.all(SQL, warehouse_id, owner_id, limit).map do |row|
        plan = BigDecimal(row[:plan_base_qty].to_s)
        confirmed = BigDecimal(row[:confirmed_qty].to_s)
        { doc_no: row[:doc_no], inbound_line_id: row[:inbound_line_id], product_id: row[:product_id],
          plan_qty: Qty.text(plan), arrived_qty: Qty.text(row[:arrived_qty]), confirmed_qty: Qty.text(confirmed),
          returned_qty: Qty.text(row[:returned_qty]), pending_qty: Qty.text([plan - confirmed, 0].max),
          type_name: TYPE_NAMES.fetch(row[:inbound_type], row[:inbound_type]), revision_no: row[:revision_no] }
      end
    end
  end
end
