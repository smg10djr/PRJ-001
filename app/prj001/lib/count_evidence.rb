# ADR-DEV-010 / P06-B-02: WMS-side storage and single consumption of count evidence.
# The table (db/15_count_evidence.sql) is a WMS business table; A7 engine tables are untouched. No trigger.
# State changes are conditional UPDATEs whose changed-row count must be exactly 1. Registration, approval and
# cancellation are separate WMS operations; the engine only reads (`source`) and consumes (`consume!`).
module BusinessEngine
  class CountEvidenceStore
    PURPOSES = %w[SHORTAGE_COUNT MISSING].freeze
    MAX_MILLI = 999_999_999_999_999

    class << self
      def available?(db = ActiveRecord::Base.connection)
        db.select_value("SELECT 1 FROM sqlite_master WHERE type='table' AND name='count_evidence'") == 1
      end

      # Callback for Executor.call(evidence:). Returns nil for unknown numbers.
      def source
        ->(id, _scope) { lookup(id) }
      end

      def milli(value)
        text = value.to_s
        raise Error, "PRECISION" unless /\A\d{1,12}(\.\d{1,3})?\z/.match?(text)
        (BigDecimal(text) * 1000).to_i
      end

      # --- WMS operations -------------------------------------------------------------------------------
      # Scope, slice facts, book quantity and ledger position are derived by the server, never taken from
      # the request. `counted_by` must be the authenticated actor (the caller's responsibility).
      def register(purpose:, issuer:, source_ref:, counted_qty:, counted_by:, hold_id: nil, check_id: nil,
                   counted_at_ms: (Time.now.to_f * 1000).to_i)
        raise Error, "EVIDENCE_PURPOSE" unless PURPOSES.include?(purpose)
        raise Error, "ID" unless counted_by.is_a?(Integer) && counted_by.positive?
        counted = milli(counted_qty)
        db = ActiveRecord::Base.connection
        ActiveRecord::Base.transaction do
          facts = purpose == "MISSING" ? missing_facts(check_id) : shortage_facts(hold_id)
          raise Error, "EVIDENCE_QTY" unless counted <= facts[:book_milli]
          raise Error, "EVIDENCE_QTY" if purpose == "MISSING" && counted >= facts[:book_milli]
          mark = db.select_value("SELECT max(event_id) FROM stock_ledger WHERE slice_id=#{facts[:slice_id].to_i}")
          raise Error, "EVIDENCE_NO_BASIS" unless mark
          row = facts.merge(purpose_code: purpose, issuer: issuer, source_ref: source_ref, ledger_mark: mark.to_i,
                            counted_milli: counted, counted_by: counted_by, counted_at: counted_at_ms)
          existing = db.select_one(sql("SELECT * FROM count_evidence WHERE issuer=? AND source_ref=?", issuer, source_ref))
          next same_source!(existing, row) if existing
          id = db.execute("INSERT INTO lab_seq DEFAULT VALUES") && db.select_value("SELECT last_insert_rowid()").to_i
          # D3: a fresh number must never equal a number already used by a legacy disposition or count command.
          raise Error, "EVIDENCE_ID_COLLISION" if legacy_use?(id)
          cols = %i[evidence_id issuer source_ref purpose_code warehouse_id owner_id product_id lot_id location_id slice_id
                    hold_id outbound_line_id commitment_id check_id ledger_mark book_milli counted_milli counted_by counted_at]
          values = row.merge(evidence_id: id).values_at(*cols)
          db.execute(sql("INSERT INTO count_evidence(#{cols.join(',')},status) VALUES(#{(['?'] * cols.size).join(',')},'PENDING')", *values))
          id
        end
      end

      # `permission` is a server-supplied callable ->(action, actor_id, scope) { true/false }. Anything but
      # true (including errors, nil or a missing callable) leaves the evidence untouched.
      def approve(id, approver_id:, permission:, grant_id: nil, now_ms: (Time.now.to_f * 1000).to_i)
        row = fetch(id)
        raise Error, "EVIDENCE_REQUIRED" unless row
        raise Error, "MANAGER_REQUIRED" unless approver_id.is_a?(Integer) && approver_id.positive? &&
          allowed?(permission, :approve, approver_id, row)
        changed = update(<<~SQL, approver_id, grant_id, now_ms, id, now_ms)
          UPDATE count_evidence SET status='APPROVED', approved_by=?, approved_grant_id=?, approved_at=?, approved_loss_milli=book_milli-counted_milli
          WHERE evidence_id=? AND status='PENDING' AND counted_at<=?
        SQL
        raise Error, "EVIDENCE_STATE" unless changed == 1
        id
      end

      def cancel(id, actor_id:, permission:)
        row = fetch(id)
        raise Error, "EVIDENCE_REQUIRED" unless row
        raise Error, "MANAGER_REQUIRED" unless actor_id.is_a?(Integer) && actor_id.positive? && allowed?(permission, :cancel, actor_id, row)
        changed = update("UPDATE count_evidence SET status='CANCELLED' WHERE evidence_id=? AND status IN ('PENDING','APPROVED')", id)
        raise Error, "EVIDENCE_STATE" unless changed == 1
        id
      end

      # --- engine read side -----------------------------------------------------------------------------
      def fetch(id)
        return nil unless id.is_a?(Integer) && available?
        ActiveRecord::Base.connection.select_one(sql("SELECT * FROM count_evidence WHERE evidence_id=?", id))&.symbolize_keys
      end

      def registered?(id)
        !fetch(id).nil?
      end

      def lookup(id)
        r = fetch(id)
        return nil unless r
        {persistent: true, evidence_id: r[:evidence_id], kind: "COUNT", purpose: r[:purpose_code], status: r[:status],
         warehouse_id: r[:warehouse_id], owner_id: r[:owner_id], product_id: r[:product_id], lot_id: r[:lot_id],
         location_id: r[:location_id], slice_id: r[:slice_id], hold_id: r[:hold_id], outbound_line_id: r[:outbound_line_id],
         commitment_id: r[:commitment_id], check_id: r[:check_id], ledger_mark: r[:ledger_mark],
         book_milli: r[:book_milli], counted_milli: r[:counted_milli], approved_loss_milli: r[:approved_loss_milli],
         qty: (r[:approved_loss_milli] ? (BigDecimal(r[:approved_loss_milli]) / 1000).to_s("F") : nil), approver_id: r[:approved_by], approved_grant_id: r[:approved_grant_id]}
      end

      # A number already used by a legacy CHECK_ACTION or by a SHORTAGE_COUNT command (other than `except_command`).
      def legacy_use?(id, except_command: nil)
        db = ActiveRecord::Base.connection
        return true if db.select_value("SELECT 1 FROM check_action WHERE evidence_id=#{id.to_i} LIMIT 1")
        skip = except_command ? "AND command_id<>#{except_command.to_i}" : ""
        !db.select_value(<<~SQL).nil?
          SELECT 1 FROM command_receipt WHERE result_data IS NOT NULL #{skip}
            AND (result_data LIKE '%"evidence_id":#{id.to_i},%' OR result_data LIKE '%"evidence_id":#{id.to_i}}%') LIMIT 1
        SQL
      end

      # The single consumption step. All qualifiers are repeated in the WHERE clause so a concurrent change
      # of state, approver, target or ledger position yields 0 rows. Exactly one row must change.
      def consume!(id, purpose:, event_id:, command_id:, event_type:, slice_id:, approver_id:, hold_id:, check_id:,
                   loss_milli:, counted_milli:, approved_grant_id: nil, now_ms: (Time.now.to_f * 1000).to_i)
        changed = update(<<~SQL, now_ms, event_id, id, purpose, slice_id, approver_id, approved_grant_id, loss_milli, counted_milli, slice_id, event_id, command_id, event_type, *[hold_id, check_id].compact)
          UPDATE count_evidence SET status='CONSUMED', consumed_at=max(?, approved_at), consumed_event_id=?
          WHERE evidence_id=? AND status='APPROVED' AND consumed_event_id IS NULL
            AND purpose_code=? AND slice_id=? AND approved_by=? AND approved_grant_id IS ?
            AND approved_loss_milli=? AND counted_milli=?
            AND ledger_mark=(SELECT max(event_id) FROM stock_ledger WHERE slice_id=?)
            AND EXISTS (SELECT 1 FROM work_event e WHERE e.event_id=? AND e.command_id=? AND e.event_type=?)
            AND #{hold_id ? 'hold_id=?' : 'hold_id IS NULL'} AND #{check_id ? 'check_id=?' : 'check_id IS NULL'}
        SQL
        return true if changed == 1
        raise Error, (fetch(id)&.dig(:status) == "CONSUMED" ? "EVIDENCE_USED" : "EVIDENCE_STATE")
      end

      private

      def sql(text, *binds)
        ActiveRecord::Base.sanitize_sql_array([text, *binds])
      end

      def update(text, *binds)
        ActiveRecord::Base.connection.exec_update(sql(text, *binds))
      end

      def allowed?(permission, action, actor, row)
        return false unless permission.respond_to?(:call)
        permission.call(action, actor, row.slice(:warehouse_id, :owner_id, :product_id).freeze) == true
      rescue ActiveRecord::ActiveRecordError
        raise
      rescue StandardError
        false
      end

      def same_source!(existing, row)
        keys = %i[purpose_code slice_id hold_id check_id counted_milli counted_by]
        mine = keys.to_h { |k| [k, row[k]] }
        theirs = keys.to_h { |k| [k, existing[k.to_s]] }
        raise Error, "EVIDENCE_SOURCE_CONFLICT" unless mine == theirs
        existing["evidence_id"]
      end

      def slice_facts(slice)
        {warehouse_id: slice.warehouse_id, owner_id: slice.owner_id, product_id: slice.product_id, lot_id: slice.lot_id,
         location_id: slice.location_id, slice_id: slice.id}
      end

      def shortage_facts(hold_id)
        hold = StockHold.find_by(hold_id: hold_id)
        raise Error, "NOT_OPEN_SHORTAGE" unless hold && hold.hold_reason == "PICK_SHORTAGE" && hold.released_at.nil?
        slice = StockSlice.find(hold.slice_id)
        slice_facts(slice).merge(hold_id: hold.id, book_milli: (slice.on_hand_qty * 1000).to_i)
      end

      def missing_facts(check_id)
        check = OutboundCheck.find_by(check_id: check_id)
        raise Error, "CHECK_BASIS" unless check && check.status == "ACTIVE"
        claim = StockCommitment.find(check.commitment_id)
        raise Error, "CHECK_BASIS" unless claim.commitment_stage == "PICKED" && claim.slice_id
        failed = BigDecimal(VCheckRemaining.find(check.id).fail_qty.to_s)
        raise Error, "FAIL_LIMIT" unless failed.positive?
        slice_facts(StockSlice.find(claim.slice_id)).merge(outbound_line_id: claim.outbound_line_id,
          commitment_id: claim.id, check_id: check.id, book_milli: (failed * 1000).to_i)
      end
    end
  end
end
