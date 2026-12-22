module Wms
  # MVP S2: putaway status of one warehouse and owner, for the putaway screen. Read only.
  # receipt_lines: newest confirmed receipt lines with the quantity already ordered for putaway (SQL-01, SQL-02: scoped by
  # the slice keys, newest first, limit). The ordered sums are correlated sub-queries over the page rows only (SQL-08).
  # task_lines: newest putaway task lines with request, completed and status. Quantities are rounded to 3 decimals
  # in the database (ADR-DEV-005).
  module PutawayStatusQuery
    DEFAULT_LIMIT = 20

    RECEIPT_SQL = <<~SQL.freeze
      SELECT rl.receipt_line_id, rl.slice_id, s.product_id, rl.confirmed_qty,
             ROUND(COALESCE((SELECT SUM(t.request_qty - t.cancelled_qty) FROM warehouse_task_line t
                             WHERE t.receipt_line_id = rl.receipt_line_id), 0), 3) AS ordered_qty
      FROM receipt_line rl JOIN stock_slice s ON s.slice_id = rl.slice_id
      WHERE s.warehouse_id = ? AND s.owner_id = ?
      ORDER BY rl.receipt_line_id DESC
      LIMIT ?
    SQL

    TASK_SQL = <<~SQL.freeze
      SELECT w.task_no, t.task_line_id, t.receipt_line_id, t.to_location_id, t.request_qty, t.completed_qty, t.status
      FROM warehouse_task_line t JOIN warehouse_task w ON w.task_id = t.task_id
      WHERE w.warehouse_id = ? AND w.owner_id = ? AND w.task_type = 'PUTAWAY'
      ORDER BY t.task_line_id DESC
      LIMIT ?
    SQL

    module_function

    def receipt_lines(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT)
      Sql.all(RECEIPT_SQL, warehouse_id, owner_id, limit).map do |row|
        confirmed = BigDecimal(row[:confirmed_qty].to_s)
        ordered = BigDecimal(row[:ordered_qty].to_s)
        { receipt_line_id: row[:receipt_line_id], from_slice_id: row[:slice_id], product_id: row[:product_id],
          confirmed_qty: Qty.text(confirmed), ordered_qty: Qty.text(ordered), open_qty: Qty.text([confirmed - ordered, 0].max) }
      end
    end

    def task_lines(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT)
      Sql.all(TASK_SQL, warehouse_id, owner_id, limit).map do |row|
        { task_no: row[:task_no], task_line_id: row[:task_line_id], receipt_line_id: row[:receipt_line_id],
          to_location_id: row[:to_location_id], request_qty: Qty.text(row[:request_qty]),
          completed_qty: Qty.text(row[:completed_qty]), status: row[:status] }
      end
    end
  end
end
