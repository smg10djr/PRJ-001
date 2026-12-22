module Wms
  # MVP S3: outbound status of one warehouse and owner, for the outbound screen. Read only.
  # Every query is scoped by the warehouse and owner keys, ordered newest first and limited (SQL-01, SQL-02). Quantities
  # are rounded to 3 decimals in the database (ADR-DEV-005). No aggregate over history: each row is one stored row.
  #   order_lines: outbound order lines with ordered and shipped quantity.
  #   commitments: reservation (UNALLOCATED, no slice), allocation (ALLOCATED) and picked (PICKED) claims with open quantity.
  #   pick_lines: pick task lines with request, completed and status.
  #   storage_slices: AVAILABLE slices in STORAGE locations (the place to allocate from).
  module OutboundStatusQuery
    DEFAULT_LIMIT = 20

    ORDER_SQL = <<~SQL.freeze
      SELECT o.ext_order_no, o.split_no, o.status, l.outbound_line_id, l.product_id, l.request_qty, l.issued_qty, l.cancelled_qty
      FROM outbound_line l JOIN outbound_order o ON o.outbound_id = l.outbound_id
      WHERE l.warehouse_id = ? AND l.owner_id = ?
      ORDER BY l.outbound_line_id DESC
      LIMIT ?
    SQL

    COMMITMENT_SQL = <<~SQL.freeze
      SELECT commitment_id, outbound_line_id, slice_id, commitment_stage, ROUND(open_qty, 3) AS open_qty
      FROM stock_commitment
      WHERE warehouse_id = ? AND owner_id = ?
      ORDER BY commitment_id DESC
      LIMIT ?
    SQL

    PICK_SQL = <<~SQL.freeze
      SELECT w.task_no, t.task_line_id, t.commitment_id, t.from_slice_id, t.to_location_id, t.request_qty, t.completed_qty, t.status
      FROM warehouse_task_line t JOIN warehouse_task w ON w.task_id = t.task_id
      WHERE w.warehouse_id = ? AND w.owner_id = ? AND w.task_type = 'PICK'
      ORDER BY t.task_line_id DESC
      LIMIT ?
    SQL

    SLICE_SQL = <<~SQL.freeze
      SELECT s.slice_id, s.product_id, s.location_id, ROUND(s.on_hand_qty, 3) AS on_hand_qty, ROUND(s.allocated_qty, 3) AS allocated_qty
      FROM stock_slice s JOIN location l ON l.location_id = s.location_id
      WHERE s.warehouse_id = ? AND s.owner_id = ? AND s.stock_status = 'AVAILABLE' AND l.location_type = 'STORAGE' AND s.on_hand_qty > 0
      ORDER BY s.slice_id
      LIMIT ?
    SQL

    module_function

    def order_lines(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT)
      Sql.all(ORDER_SQL, warehouse_id, owner_id, limit).map do |row|
        { ext_order_no: row[:ext_order_no], split_no: row[:split_no], status: row[:status], outbound_line_id: row[:outbound_line_id],
          product_id: row[:product_id], request_qty: Qty.text(row[:request_qty]), issued_qty: Qty.text(row[:issued_qty]),
          cancelled_qty: Qty.text(row[:cancelled_qty]) }
      end
    end

    STAGE_NAMES = { "UNALLOCATED" => "예약", "ALLOCATED" => "할당", "PICKED" => "피킹 완료" }.freeze

    def commitments(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT)
      Sql.all(COMMITMENT_SQL, warehouse_id, owner_id, limit).map do |row|
        { commitment_id: row[:commitment_id], outbound_line_id: row[:outbound_line_id], slice_id: row[:slice_id],
          stage: STAGE_NAMES.fetch(row[:commitment_stage], row[:commitment_stage]), open_qty: Qty.text(row[:open_qty]) }
      end
    end

    def pick_lines(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT)
      Sql.all(PICK_SQL, warehouse_id, owner_id, limit).map do |row|
        { task_no: row[:task_no], task_line_id: row[:task_line_id], commitment_id: row[:commitment_id], from_slice_id: row[:from_slice_id],
          to_location_id: row[:to_location_id], request_qty: Qty.text(row[:request_qty]), completed_qty: Qty.text(row[:completed_qty]),
          status: row[:status] }
      end
    end

    def storage_slices(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT)
      Sql.all(SLICE_SQL, warehouse_id, owner_id, limit).map do |row|
        { slice_id: row[:slice_id], product_id: row[:product_id], location_id: row[:location_id],
          on_hand_qty: Qty.text(row[:on_hand_qty]), allocated_qty: Qty.text(row[:allocated_qty]) }
      end
    end
  end
end
