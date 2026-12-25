module Wms
  # MVP S4: slices a hold can be made on, for the hold screen. Read only.
  # Scoped by the warehouse and owner keys, limited and ordered (SQL-01, SQL-02). Quantities are rounded to 3 decimals in the
  # database (ADR-DEV-005). The open hold quantity of a slice is read with a keyed subquery (index ix_hold_slice, SQL-08).
  # slices: AVAILABLE slices in STORAGE locations with stock, with on hand, allocated, held and free.
  module HoldStatusQuery
    DEFAULT_LIMIT = 20

    SLICE_SQL = <<~SQL.freeze
      SELECT s.slice_id, s.product_id, s.location_id, ROUND(s.on_hand_qty, 3) AS on_hand_qty, ROUND(s.allocated_qty, 3) AS allocated_qty,
             ROUND((SELECT COALESCE(SUM(h.hold_qty), 0) FROM stock_hold h WHERE h.slice_id = s.slice_id AND h.released_at IS NULL), 3) AS held_qty
      FROM stock_slice s JOIN location l ON l.location_id = s.location_id
      WHERE s.warehouse_id = ? AND s.owner_id = ? AND s.stock_status = 'AVAILABLE' AND l.location_type = 'STORAGE' AND s.on_hand_qty > 0
      ORDER BY s.slice_id
      LIMIT ?
    SQL

    module_function

    def slices(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT)
      Sql.all(SLICE_SQL, warehouse_id, owner_id, limit).map do |row|
        on_hand = BigDecimal(row[:on_hand_qty].to_s)
        allocated = BigDecimal(row[:allocated_qty].to_s)
        held = BigDecimal(row[:held_qty].to_s)
        { slice_id: row[:slice_id], product_id: row[:product_id], location_id: row[:location_id], on_hand_qty: Qty.text(on_hand),
          allocated_qty: Qty.text(allocated), held_qty: Qty.text(held), free_qty: Qty.text(on_hand - allocated - held) }
      end
    end
  end
end
