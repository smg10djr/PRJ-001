module Wms
  # P09-04 API contract 5. Count evidences of one (warehouse, owner) pair, read only, shared by the JSON API and the
  # screens (Q7). Only the 16 listed columns are selected: issuer, source_ref, ledger_mark, approved_grant_id,
  # consumed_event_id, outbound_line_id, commitment_id and check_id never leave the database (SQL-02).
  module EvidenceListQuery
    COLUMNS = %w[evidence_id purpose_code status product_id lot_id location_id slice_id hold_id book_milli counted_milli
                 approved_loss_milli counted_by counted_at approved_by approved_at consumed_at].freeze
    STATUSES = %w[PENDING APPROVED CANCELLED CONSUMED].freeze
    PURPOSES = %w[SHORTAGE_COUNT MISSING].freeze
    DEFAULT_LIMIT = 50
    MAX_LIMIT = 200

    module_function

    # Returns { evidences: [...], limit:, next_before_id: }. There is no per-pair index yet (P09-03 open point, P08).
    def call(warehouse_id:, owner_id:, status: nil, purpose_code: nil, product_id: nil, limit: DEFAULT_LIMIT, before_id: nil)
      ReadRefusal.ensure_no_outer_transaction!
      where = ["warehouse_id=?", "owner_id=?"]
      binds = [warehouse_id, owner_id]
      { "status=?" => status, "purpose_code=?" => purpose_code, "product_id=?" => product_id,
        "evidence_id<?" => before_id }.each do |fragment, value|
        next if value.nil?

        where << fragment
        binds << value
      end
      rows = Sql.all("SELECT #{COLUMNS.join(', ')} FROM count_evidence WHERE #{where.join(' AND ')} " \
                     "ORDER BY evidence_id DESC LIMIT ?", *binds, limit + 1)
      more = rows.size > limit
      page = rows.first(limit).map { |row| present(row) }
      { evidences: page, limit: limit, next_before_id: more ? page.last[:evidence_id] : nil }
    end

    def present(row)
      { evidence_id: row[:evidence_id], purpose_code: row[:purpose_code], status: row[:status],
        product_id: row[:product_id], lot_id: row[:lot_id], location_id: row[:location_id], slice_id: row[:slice_id],
        hold_id: row[:hold_id], book_qty: Qty.milli_text(row[:book_milli]), counted_qty: Qty.milli_text(row[:counted_milli]),
        approved_loss_qty: Qty.milli_text(row[:approved_loss_milli]), counted_by: row[:counted_by],
        counted_at: iso(row[:counted_at]), approved_by: row[:approved_by], approved_at: iso(row[:approved_at]),
        consumed_at: iso(row[:consumed_at]) }
    end

    # { 상품 번호 => "이름 (코드)" }. 화면의 한 쪽(최대 MAX_LIMIT 건)에 나온 상품만 읽는다.
    def product_names(ids)
      return {} if ids.empty?

      Sql.all("SELECT product_id, product_code, name FROM product WHERE product_id IN (#{(['?'] * ids.size).join(',')})", *ids)
         .to_h { |p| [p[:product_id], p[:name] ? [p[:name], ("(#{p[:product_code]})" if p[:product_code])].compact.join(" ") : (p[:product_code] || p[:product_id].to_s)] }
    end

    def iso(ms) = ms.nil? ? nil : AuditQuery.iso(ms)
  end
end
