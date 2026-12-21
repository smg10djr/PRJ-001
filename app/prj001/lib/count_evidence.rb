# ADR-DEV-010 / P06-B-02: 실사 증빙(count evidence)의 WMS 쪽 저장과 단일 소비.
# 표(db/15_count_evidence.sql)는 WMS 업무 표이며 A7 엔진 표는 건드리지 않는다. 트리거는 없다.
# 상태 변경은 조건부 UPDATE 이고, 바뀐 행 수가 정확히 1 이어야 한다. 등록·승인·취소는 서로 별도의 WMS 작업이며,
# 엔진은 읽기(`source`)와 소비(`consume!`)만 한다.
module BusinessEngine
  class CountEvidenceStore
    # 증빙 용도: 피킹 부족 실사(SHORTAGE_COUNT), 반출검수 불합격분 분실 처분(MISSING).
    PURPOSES = %w[SHORTAGE_COUNT MISSING].freeze
    # 증빙 상태 값(list 조건 검증용).
    STATUSES = %w[PENDING APPROVED CANCELLED CONSUMED].freeze
    # 수량을 1000배한 정수(milli)의 상한. 정수부 12자리 + 소수 3자리.
    MAX_MILLI = 999_999_999_999_999

    class << self
      # 증빙 표가 이 데이터베이스에 있는지 확인한다(SQLite, PostgreSQL).
      def available?(db = ActiveRecord::Base.connection)
        return db.select_value("SELECT to_regclass('count_evidence') IS NOT NULL") == true if db.adapter_name == "PostgreSQL"
        db.select_value("SELECT 1 FROM sqlite_master WHERE type='table' AND name='count_evidence'") == 1
      end

      # Executor.call(evidence:)에 넘기는 콜백. 알 수 없는 번호면 nil 을 돌려준다.
      def source
        ->(id, _scope) { lookup(id) }
      end

      # 수량 문자열을 1000배한 정수로 바꾼다. 정수부 12자리, 소수 3자리까지만 허용한다(PRECISION).
      def milli(value)
        text = value.to_s
        raise Error, "PRECISION" unless /\A\d{1,12}(\.\d{1,3})?\z/.match?(text)
        (BigDecimal(text) * 1000).to_i
      end

      # --- WMS 작업 -------------------------------------------------------------------------------
      # 범위, 구획 사실, 장부 수량, 원장 위치는 서버가 직접 읽어 채우며 요청에서 받지 않는다.
      # `counted_by` 는 인증된 행위자여야 한다(호출자의 책임).
      # 증빙을 PENDING 으로 등록하고 번호를 돌려준다. 실사 수량은 장부 수량 이하여야 하고(MISSING 은 미만, EVIDENCE_QTY),
      # 원장 근거가 있어야 한다(EVIDENCE_NO_BASIS). 같은 (issuer, source_ref)가 이미 있으면 같은 내용일 때만 기존 번호를 돌려주고 아니면 EVIDENCE_SOURCE_CONFLICT 다.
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
          id = BusinessEngine.next_id(db)
          # D3: 새 번호는 기존 처분(CHECK_ACTION)이나 실사 명령이 이미 쓴 번호와 같으면 안 된다.
          raise Error, "EVIDENCE_ID_COLLISION" if legacy_use?(id)
          cols = %i[evidence_id issuer source_ref purpose_code warehouse_id owner_id product_id lot_id location_id slice_id
                    hold_id outbound_line_id commitment_id check_id ledger_mark book_milli counted_milli counted_by counted_at]
          values = row.merge(evidence_id: id).values_at(*cols)
          db.execute(sql("INSERT INTO count_evidence(#{cols.join(',')},status) VALUES(#{(['?'] * cols.size).join(',')},'PENDING')", *values))
          id
        end
      end

      # `permission` 은 서버가 넘기는 호출 가능 객체 ->(action, actor_id, scope) { true/false } 이다. true 가 아닌 모든 결과
      # (오류, nil, 호출 불가 객체 포함)는 증빙을 건드리지 않고 거절한다. PENDING 일 때만 APPROVED 로 바꾸며 승인 때의 권한(approved_grant_id)을 함께 고정한다.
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

      # PENDING 또는 APPROVED 증빙을 CANCELLED 로 바꾼다. 소비된 증빙은 취소할 수 없다(EVIDENCE_STATE).
      def cancel(id, actor_id:, permission:)
        row = fetch(id)
        raise Error, "EVIDENCE_REQUIRED" unless row
        raise Error, "MANAGER_REQUIRED" unless actor_id.is_a?(Integer) && actor_id.positive? && allowed?(permission, :cancel, actor_id, row)
        changed = update("UPDATE count_evidence SET status='CANCELLED' WHERE evidence_id=? AND status IN ('PENDING','APPROVED')", id)
        raise Error, "EVIDENCE_STATE" unless changed == 1
        id
      end

      # --- 엔진 읽기 쪽 -----------------------------------------------------------------------------
      # 번호로 증빙 행을 읽는다(심볼 키 해시). 번호가 정수가 아니거나 표가 없으면 nil.
      def fetch(id)
        return nil unless id.is_a?(Integer) && available?
        ActiveRecord::Base.connection.select_one(sql("SELECT * FROM count_evidence WHERE evidence_id=?", id))&.symbolize_keys
      end

      # 증빙을 evidence_id 오름차순으로 읽는다(각 원소는 fetch 와 같은 심볼 키 해시). 표가 없으면 빈 배열.
      # status, purpose, limit 조건은 모두 AND 이며, 입력 검증은 표 확인과 DB 읽기보다 먼저 한다.
      def list(status: nil, purpose: nil, limit: nil)
        raise Error, "EVIDENCE_STATUS" unless status.nil? || STATUSES.include?(status)
        raise Error, "EVIDENCE_PURPOSE" unless purpose.nil? || PURPOSES.include?(purpose)
        raise Error, "LIMIT" unless limit.nil? || (limit.is_a?(Integer) && limit >= 1 && limit <= 200)
        return [] unless available?
        conds = []
        binds = []
        unless status.nil?
          conds << "status=?"
          binds << status
        end
        unless purpose.nil?
          conds << "purpose_code=?"
          binds << purpose
        end
        text = "SELECT * FROM count_evidence"
        text += " WHERE #{conds.join(' AND ')}" unless conds.empty?
        text += " ORDER BY evidence_id"
        text += " LIMIT #{limit}" unless limit.nil?
        ActiveRecord::Base.connection.select_all(sql(text, *binds)).map { |r| r.symbolize_keys }
      end

      # 등록된 번호인지 확인한다.
      def registered?(id)
        !fetch(id).nil?
      end

      # 엔진이 쓰는 형태로 증빙을 돌려준다. `persistent: true` 는 저장된 행이라는 표시이며, 엔진은 이 값만 믿지 않고 같은 내용이 표에 있는지 다시 확인한다.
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

      # 번호가 기존 CHECK_ACTION 이나 SHORTAGE_COUNT 명령(`except_command` 는 제외)에서 이미 쓰였는지 확인한다.
      def legacy_use?(id, except_command: nil)
        db = ActiveRecord::Base.connection
        return true if db.select_value("SELECT 1 FROM check_action WHERE evidence_id=#{id.to_i} LIMIT 1")
        skip = except_command ? "AND command_id<>#{except_command.to_i}" : ""
        !db.select_value(<<~SQL).nil?
          SELECT 1 FROM command_receipt WHERE result_data IS NOT NULL #{skip}
            AND (result_data LIKE '%"evidence_id":#{id.to_i},%' OR result_data LIKE '%"evidence_id":#{id.to_i}}%') LIMIT 1
        SQL
      end

      # 단일 소비 단계. 상태·승인자·대상·원장 위치의 조건을 모두 WHERE 에 다시 적어, 동시에 무엇이 바뀌면 0 행이 바뀌게 한다.
      # 정확히 1 행이 바뀌어야 하며, 아니면 이미 소비된 증빙은 EVIDENCE_USED, 그 밖은 EVIDENCE_STATE 로 거절한다.
      def consume!(id, purpose:, event_id:, command_id:, event_type:, slice_id:, approver_id:, hold_id:, check_id:,
                   loss_milli:, counted_milli:, approved_grant_id: nil, now_ms: (Time.now.to_f * 1000).to_i)
        # 소비 시각은 승인 시각보다 앞설 수 없다(둘 중 큰 값). SQLite 스칼라 max(a,b) 대신 두 DB에서 같은 CASE 를 쓴다(P07 S11).
        # 승인 권한 비교는 NULL 안전 비교 IS NOT DISTINCT FROM 이다(P07 설계 검토 M1, SQLite 3.39 이상과 PostgreSQL).
        changed = update(<<~SQL, now_ms, now_ms, event_id, id, purpose, slice_id, approver_id, approved_grant_id, loss_milli, counted_milli, slice_id, event_id, command_id, event_type, *[hold_id, check_id].compact)
          UPDATE count_evidence SET status='CONSUMED', consumed_at=CASE WHEN ? > approved_at THEN ? ELSE approved_at END, consumed_event_id=?
          WHERE evidence_id=? AND status='APPROVED' AND consumed_event_id IS NULL
            AND purpose_code=? AND slice_id=? AND approved_by=? AND approved_grant_id IS NOT DISTINCT FROM ?
            AND approved_loss_milli=? AND counted_milli=?
            AND ledger_mark=(SELECT max(event_id) FROM stock_ledger WHERE slice_id=?)
            AND EXISTS (SELECT 1 FROM work_event e WHERE e.event_id=? AND e.command_id=? AND e.event_type=?)
            AND #{hold_id ? 'hold_id=?' : 'hold_id IS NULL'} AND #{check_id ? 'check_id=?' : 'check_id IS NULL'}
        SQL
        return true if changed == 1
        raise Error, (fetch(id)&.dig(:status) == "CONSUMED" ? "EVIDENCE_USED" : "EVIDENCE_STATE")
      end

      private

      # `?` 자리표시자에 값을 바인딩(이스케이프)한 SQL 문자열을 만든다.
      def sql(text, *binds)
        ActiveRecord::Base.sanitize_sql_array([text, *binds])
      end

      # 변경 SQL 을 실행하고 바뀐 행 수를 돌려준다.
      def update(text, *binds)
        ActiveRecord::Base.connection.exec_update(sql(text, *binds))
      end

      # 서버가 넘긴 권한 함수를 부른다. 정확히 true 일 때만 허용이며, 일반 오류는 거절로 보고, 데이터베이스 오류(BUSY 등)는 다시 던져 호출자가 재시도하게 한다.
      def allowed?(permission, action, actor, row)
        return false unless permission.respond_to?(:call)
        permission.call(action, actor, row.slice(:warehouse_id, :owner_id, :product_id).freeze) == true
      rescue ActiveRecord::ActiveRecordError
        raise
      rescue StandardError
        false
      end

      # 같은 원천으로 이미 등록된 증빙이 목적·구획·대상·수량·등록자까지 같으면 기존 번호를 돌려주고, 하나라도 다르면 EVIDENCE_SOURCE_CONFLICT 다.
      def same_source!(existing, row)
        keys = %i[purpose_code slice_id hold_id check_id counted_milli counted_by]
        mine = keys.to_h { |k| [k, row[k]] }
        theirs = keys.to_h { |k| [k, existing[k.to_s]] }
        raise Error, "EVIDENCE_SOURCE_CONFLICT" unless mine == theirs
        existing["evidence_id"]
      end

      # 구획에서 증빙에 저장할 범위·상품·위치 사실을 뽑는다.
      def slice_facts(slice)
        {warehouse_id: slice.warehouse_id, owner_id: slice.owner_id, product_id: slice.product_id, lot_id: slice.lot_id,
         location_id: slice.location_id, slice_id: slice.id}
      end

      # 열려 있는 피킹 부족 보류에서 구획 사실과 장부 수량(보유량)을 읽는다(NOT_OPEN_SHORTAGE).
      def shortage_facts(hold_id)
        hold = StockHold.find_by(hold_id: hold_id)
        raise Error, "NOT_OPEN_SHORTAGE" unless hold && hold.hold_reason == "PICK_SHORTAGE" && hold.released_at.nil?
        slice = StockSlice.find(hold.slice_id)
        slice_facts(slice).merge(hold_id: hold.id, book_milli: (slice.on_hand_qty * 1000).to_i)
      end

      # 활성 반출검수와 피킹 완료 할당에서 구획 사실과 장부 수량(불합격 잔량)을 읽는다(CHECK_BASIS, FAIL_LIMIT).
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
