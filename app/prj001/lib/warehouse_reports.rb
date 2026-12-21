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

    # Planned minus confirmed receipt quantity per inbound line (LITE-01). Lines with nothing pending are omitted;
    # a line revised below what was already received counts as 0 and is omitted too.
    def pending_inbound_by_line
      lines = InboundLine.where(inbound_id: InboundOrder.where(@scope).select(:inbound_id))
      planned = lines.group(:inbound_line_id).sum(:plan_base_qty)
      received = ReceiptLine.joins("JOIN arrival_line ON arrival_line.arrival_line_id = receipt_line.arrival_line_id")
                            .where("arrival_line.inbound_line_id" => lines.select(:inbound_line_id))
                            .group("arrival_line.inbound_line_id").sum(:confirmed_qty)
      planned.filter_map do |id, qty|
        pending = qty - received.fetch(id, 0)
        [id, pending] if pending.positive?
      end.to_h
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
