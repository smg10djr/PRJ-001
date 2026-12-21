module BusinessEngine
  # Callers supply the warehouse and owner already authorized for this session.
  class WarehouseReports
    def initialize(warehouse_id:, owner_id:)
      unless [warehouse_id, owner_id].all? { |id| id.is_a?(Integer) && id.positive? }
        raise Error, "ID"
      end
      @scope = { warehouse_id: warehouse_id, owner_id: owner_id }.freeze
    end

    def received_by_receipt
      receipts = Receipt.where(@scope).select(:receipt_id)
      ReceiptLine.where(receipt_id: receipts).group(:receipt_id).sum(:confirmed_qty)
    end

    # Planned minus confirmed receipt quantity per inbound line (LITE-01). The subtraction and the "still pending"
    # filter run in the database (one grouped query, LEFT JOIN keeps lines with no receipt), so only pending lines
    # are loaded. Lines with nothing left, or revised below what was already received, are omitted.
    def pending_inbound_by_line
      query = ActiveRecord::Base.sanitize_sql_array([<<~SQL, @scope])
        SELECT l.inbound_line_id,
               ROUND(l.plan_base_qty - COALESCE(SUM(r.confirmed_qty), 0), 3) AS pending_qty
        FROM inbound_line l
        JOIN inbound_order o ON o.inbound_id = l.inbound_id
        LEFT JOIN arrival_line a ON a.inbound_line_id = l.inbound_line_id
        LEFT JOIN receipt_line r ON r.arrival_line_id = a.arrival_line_id
        WHERE o.warehouse_id = :warehouse_id AND o.owner_id = :owner_id
        GROUP BY l.inbound_line_id, l.plan_base_qty
        HAVING ROUND(l.plan_base_qty - COALESCE(SUM(r.confirmed_qty), 0), 3) > 0
      SQL
      ActiveRecord::Base.connection.select_rows(query).to_h { |id, qty| [id.to_i, BigDecimal(qty.to_s)] }
    end
    def pending_evidence_by_purpose
      return {} unless CountEvidenceStore.available?

      query = ActiveRecord::Base.sanitize_sql_array([<<~SQL, @scope])
        SELECT purpose_code, COUNT(*) FROM count_evidence
        WHERE warehouse_id = :warehouse_id AND owner_id = :owner_id AND status = 'PENDING'
        GROUP BY purpose_code
      SQL
      ActiveRecord::Base.connection.select_rows(query).to_h
    end

    def shipped_by_order_line
      orders = OutboundOrder.where(@scope).select(:outbound_id)
      ShipmentLine.where(outbound_id: orders).group(:outbound_line_id).sum(:ship_qty)
    end

    def totals
      {
        received: sum_to_integer(received_by_receipt),
        shipped: sum_to_integer(shipped_by_order_line),
        pending_evidence: sum_to_integer(pending_evidence_by_purpose)
      }
    end

    private

    def sum_to_integer(hash)
      hash.values.sum(0).to_i
    end
  end
end
