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
  end
end
