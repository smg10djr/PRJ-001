module Wms
  # UI-DESIGN-08: 예외 처리 화면의 목록과 상세 패널. 창고·화주 한 쌍의 읽기 전용 조회이며 트랜잭션을 열지 않는다 (SQL-01).
  # 줄 번호는 종류와 번호다: c = 부족 건, f = 불합격 검수, o = 끝나지 않은 출고 줄(되돌리기·취소).
  # 종류마다 최신순 LIMIT 건, 끝난 것은 DONE_LIMIT 건만 읽고 (SQL-02) 실사는 읽은 줄의 것을 한 번에 읽는다 (SQL-08).
  # v_shortage_status 는 부족 이력 전체를 건별로 묶으므로 이력이 늘면 읽는 양도 는다. 대량 데이터의 비용은 재지 않았다 (P08).
  # 실사 수량과 등록자·승인자를 보일지는 화면이 정한다 (실사 조회 권한).
  module ExceptionBoardQuery
    LIMIT = 200
    DONE_LIMIT = 20
    CHILD_LIMIT = 50
    KEY = /\A([cfo])(\d{1,12})\z/
    FAILED = ExceptionStatusQuery::FAILED
    REASONS = { "PICK_SHORTAGE" => "피킹 부족", "RESERVE_SHORT" => "예약 부족", "DAMAGE" => "파손", "MISSING" => "분실", "WRONG_PICK" => "오피킹" }.freeze

    CASE_SQL = <<~SQL.freeze
      SELECT v.case_id, v.hold_id, v.reason, v.qty, v.unresolved_qty, v.investigation_open, v.assignee_id, u.subject AS assignee_name, v.slice_id, v.location_id,
             v.outbound_line_id, l.product_id, o.ext_order_no, p.product_code, p.name AS product_name, ROUND(s.on_hand_qty,3) AS on_hand
      FROM v_shortage_status v JOIN outbound_line l ON l.outbound_line_id=v.outbound_line_id JOIN product p ON p.product_id=l.product_id
      LEFT JOIN outbound_order o ON o.outbound_id=l.outbound_id LEFT JOIN stock_slice s ON s.slice_id=v.slice_id LEFT JOIN wms_user u ON u.user_id=v.assignee_id
      WHERE l.warehouse_id=? AND l.owner_id=?
    SQL
    CASE_OPEN = "(v.unresolved_qty>0 OR v.investigation_open=1)".freeze

    CHECK_OPEN = "(k.commitment_stage='PICKED' AND c.status='ACTIVE' AND #{FAILED}>0)".freeze
    CHECK_SQL = <<~SQL.freeze
      SELECT CASE WHEN #{CHECK_OPEN} THEN 1 ELSE 0 END AS is_open, c.check_id, c.pass_qty, c.fail_qty, #{FAILED} AS failed_qty, k.outbound_line_id, k.product_id, ROUND(k.open_qty,3) AS picked_qty, k.slice_id, s.location_id,
             o.ext_order_no, p.product_code, p.name AS product_name
      FROM outbound_check c JOIN stock_commitment k ON k.commitment_id=c.commitment_id JOIN outbound_line l ON l.outbound_line_id=k.outbound_line_id
      JOIN product p ON p.product_id=k.product_id JOIN stock_slice s ON s.slice_id=k.slice_id LEFT JOIN outbound_order o ON o.outbound_id=l.outbound_id
      WHERE k.warehouse_id=? AND k.owner_id=? AND c.fail_qty>0
    SQL
    COUNT_SQL = <<~SQL.freeze
      SELECT evidence_id, purpose_code, status, hold_id, check_id, book_milli, counted_milli, counted_by, approved_by FROM count_evidence
      WHERE warehouse_id=? AND owner_id=?
    SQL

    # 피킹한 재고를 되돌릴 수 있는 구획: 같은 상품·로트의 저장 구획 중 실사 통제가 없는 것. 이 주문의 피킹이 출발한 구획을 먼저 놓는다.
    RETURN_SQL = <<~SQL.freeze
      SELECT k.commitment_id, d.slice_id, d.location_id
      FROM stock_commitment k JOIN stock_slice s ON s.slice_id=k.slice_id
      JOIN stock_slice d ON d.warehouse_id=s.warehouse_id AND d.owner_id=s.owner_id AND d.product_id=s.product_id AND d.lot_id IS NOT DISTINCT FROM s.lot_id AND d.stock_status='AVAILABLE'
      JOIN location l ON l.location_id=d.location_id AND l.location_type='STORAGE'
      WHERE k.outbound_line_id=? AND k.warehouse_id=? AND k.owner_id=? AND k.commitment_stage='PICKED' AND k.open_qty>0
        AND NOT EXISTS (SELECT 1 FROM stock_hold h WHERE h.slice_id=d.slice_id AND h.released_at IS NULL AND h.hold_reason='PICK_SHORTAGE')
      ORDER BY k.commitment_id, CASE WHEN EXISTS (SELECT 1 FROM warehouse_task_line t JOIN stock_commitment c ON c.commitment_id=t.commitment_id
                                                  WHERE c.outbound_line_id=k.outbound_line_id AND t.from_slice_id=d.slice_id AND t.completed_qty>0) THEN 0 ELSE 1 END, d.slice_id
      LIMIT ?
    SQL

    LINES_AT_SQL = <<~SQL.freeze
      SELECT DISTINCT k.outbound_line_id FROM stock_commitment k JOIN stock_slice s ON s.slice_id=k.slice_id
      WHERE k.warehouse_id=? AND k.owner_id=? AND #{PlaceNames.sql("s.location_id")}=? AND k.open_qty>0
    SQL

    CASE_LOG_SQL = <<~SQL.freeze
      SELECT x.action, x.qty, x.assignee_id, e.effective_date, e.source_key FROM shortage_entry x JOIN work_event e ON e.event_id=x.event_id
      WHERE x.case_id=? ORDER BY x.event_id DESC LIMIT ?
    SQL
    CHECK_LOG_SQL = <<~SQL.freeze
      SELECT x.action, x.qty, e.effective_date, e.source_key FROM check_action x JOIN work_event e ON e.event_id=x.event_id
      WHERE x.check_id=? ORDER BY x.event_id DESC LIMIT ?
    SQL
    CASE_ACTIONS = REASONS.merge("ASSIGN" => "담당자 지정", "SECURE" => "다시 예약", "REDUCE" => "주문 취소로 줄임", "REOPEN" => "부족 다시 열림").freeze
    CHECK_ACTIONS = { "PASS" => "정상 처분", "DAMAGE" => "파손 처분", "MISSING" => "분실 처분", "WRONG_PICK" => "오피킹 처분", "VOID_PASS" => "합격 무효" }.freeze

    CASE_FILTERS = { "doc" => %w[o.ext_order_no], "location" => PlaceNames.sql("v.location_id"), "product" => %w[p.product_code p.name],
                     "q" => %w[o.ext_order_no p.product_code p.name] }.freeze
    CHECK_FILTERS = CASE_FILTERS.merge("location" => PlaceNames.sql("s.location_id")).freeze

    module_function

    def rows(warehouse_id:, owner_id:, filters: {})
      pair = [warehouse_id, owner_id]
      where, binds = BoardFilter.where(filters, CASE_FILTERS)
      cases = [["", LIMIT], ["NOT ", DONE_LIMIT]].flat_map { |no, limit| Sql.all("#{CASE_SQL} AND #{no}#{CASE_OPEN}#{where} ORDER BY v.case_id DESC LIMIT ?", *pair, *binds, limit) }
      where, binds = BoardFilter.where(filters, CHECK_FILTERS)
      checks = [["", LIMIT], ["NOT ", DONE_LIMIT]].flat_map { |no, limit| Sql.all("#{CHECK_SQL} AND #{no}#{CHECK_OPEN}#{where} ORDER BY c.check_id DESC LIMIT ?", *pair, *binds, limit) }
      counts = counts_of(pair, cases.filter_map { |r| r[:hold_id] }, checks.map { |r| r[:check_id] })
      cases.map { |r| case_line(r, counts[[:hold, r[:hold_id]]]) } + checks.map { |r| check_line(r, counts[[:check, r[:check_id]]]) } + orders(pair, filters)
    end

    # 한 줄의 상세. 이 창고·화주의 것이 아니면 nil.
    def detail(warehouse_id:, owner_id:, line_id:)
      kind, id = line_id.to_s.match(KEY)&.captures
      pair = [warehouse_id, owner_id]
      case kind
      when "c"
        row = Sql.one("#{CASE_SQL} AND v.case_id=?", *pair, id.to_i)
        row && case_line(row, counts_of(pair, [row[:hold_id]].compact, [])[[:hold, row[:hold_id]]]).merge(
          range: (ExceptionStatusQuery.shortage_hold(row[:hold_id], warehouse_id: warehouse_id, owner_id: owner_id) if row[:investigation_open].to_i == 1)
        )
      when "f"
        row = Sql.one("#{CHECK_SQL} AND c.check_id=?", *pair, id.to_i)
        row && check_line(row, counts_of(pair, [], [row[:check_id]])[[:check, row[:check_id]]])
      when "o"
        line = OutboundBoardQuery.detail(warehouse_id: warehouse_id, owner_id: owner_id, line_id: id.to_i)
        line && order_line(line).merge(returns: Sql.all(RETURN_SQL, id.to_i, *pair, LIMIT).group_by { |r| r[:commitment_id] })
      end
    end

    # 이력. detail 에서 창고·화주를 확인한 줄만 부른다.
    def history(line_id:)
      kind, id = line_id.match(KEY).captures
      return OutboundBoardQuery.history(line_id: id.to_i) if kind == "o"

      names = kind == "c" ? CASE_ACTIONS : CHECK_ACTIONS
      Sql.all(kind == "c" ? CASE_LOG_SQL : CHECK_LOG_SQL, id.to_i, CHILD_LIMIT).map do |r|
        { verb: names.fetch(r[:action], r[:action]), qty: (decimal(r[:qty]) unless r[:action] == "ASSIGN"),
          note: [("담당자 #{r[:assignee_id]}번" if r[:assignee_id]), r[:effective_date], r[:source_key]].compact.join(", ") }
      end
    end

    def stock(warehouse_id:, owner_id:, product_id:) = InboundBoardQuery.stock(warehouse_id: warehouse_id, owner_id: owner_id, product_id: product_id)

    # 명령에 쓴 번호가 속한 부족 건. 권한 확인은 읽는 쪽에서 한다.
    def case_of_hold(hold_id) = Sql.value("SELECT case_id FROM shortage_entry WHERE hold_id=?", hold_id)

    # { [:hold, 번호] => [실사, ...], [:check, 번호] => [...] }. 최신순.
    def counts_of(pair, holds, checks)
      parts = { "hold_id" => holds, "check_id" => checks }.reject { |_column, ids| ids.empty? }
      return {} if parts.empty?

      list = Sql.all("#{COUNT_SQL} AND (#{parts.map { |column, ids| "#{column} IN (#{(['?'] * ids.size).join(',')})" }.join(' OR ')}) ORDER BY evidence_id DESC", *pair, *parts.values.flatten)
      live = list.select { |r| %w[PENDING APPROVED].include?(r[:status]) }
      facts = live.each_slice(LIMIT).reduce({}) { |found, part| found.merge(ExceptionStatusQuery.count_facts(part.map { |r| r[:evidence_id] })) }
      list.map { |r| count(r, facts[r[:evidence_id].to_i]) }.group_by { |c| c[:check_id] ? [:check, c[:check_id]] : [:hold, c[:hold_id]] }
    end

    def count(r, fact)
      book, counted = r.values_at(:book_milli, :counted_milli).map { |milli| BigDecimal(milli.to_i) / 1000 }
      r.slice(:evidence_id, :status, :hold_id, :check_id, :counted_by, :approved_by)
       .merge(book: book, counted: counted, loss: book - counted, live: !fact.nil?, moved: fact ? fact[:moved] : false, excess: fact ? fact[:excess] : 0)
    end

    # 실사가 지금 할 수 있게 하는 단계. 등록 뒤 재고가 움직인 실사는 취소만 할 수 있다.
    def count_steps(counts, confirm)
      live = counts.select { |c| c[:live] }
      usable = live.reject { |c| c[:moved] }
      [("count_approve" if usable.any? { |c| c[:status] == "PENDING" }), (confirm if usable.any? { |c| c[:status] == "APPROVED" }), ("count_cancel" if live.any?)].compact
    end

    # 줄에 보일 실사: 쓸 수 있는 최신 실사, 없으면 다시 세어야 하는 것.
    def current(counts) = counts.find { |c| c[:live] && !c[:moved] } || counts.find { |c| c[:live] }

    def count_status(count)
      return { text: "다시 세기 필요", tone: "warn" } if count[:moved]

      count[:status] == "APPROVED" ? { text: "확정 대기", tone: "info" } : { text: "승인 대기", tone: "warn" }
    end

    def case_line(r, counts)
      counts ||= []
      counting = r[:investigation_open].to_i == 1
      unresolved = decimal(r[:unresolved_qty])
      now = counting ? current(counts) : counts.find { |c| c[:status] == "CONSUMED" }
      status = if counting then now ? count_status(now) : { text: "등록 대기", tone: "info" }
               elsif unresolved.positive? then { text: "미해결", tone: "bad" }
               else { text: "완료", tone: "ok" }
               end
      open = counting ? ["count_register", *count_steps(counts, "count_confirm")] : []
      open << "assign" if counting || unresolved.positive?
      base(r, "c#{r[:case_id]}").merge(
        kind: counting ? :count : :short, kind_name: counting ? "부족 실사" : REASONS.fetch(r[:reason]), reason: REASONS.fetch(r[:reason]), ref: counting ? "위치 #{r[:location_id]}" : r[:ext_order_no].to_s,
        case_id: r[:case_id], hold_id: r[:hold_id], book: now ? now[:book] : (decimal(r[:on_hand]) if counting), short: decimal(r[:qty]), unresolved: unresolved,
        assignee_id: r[:assignee_id], assignee_name: r[:assignee_name], counts: counts, count: now, status: status, open: open, done: open.empty?
      )
    end

    def check_line(r, counts)
      counts ||= []
      failed = r[:is_open].to_i == 1 ? decimal(r[:failed_qty]) : BigDecimal(0)
      now = failed.positive? ? current(counts) : nil
      status = if now then count_status(now).then { |s| s.merge(text: s[:text].sub(/\A(승인|확정)/, '분실 \1')) }
               elsif failed.positive? then { text: "처분 대기", tone: "warn" }
               else { text: "완료", tone: "ok" }
               end
      open = failed.positive? ? ["dispose", "loss_register", *count_steps(counts, "loss_confirm")] : []
      base(r, "f#{r[:check_id]}").merge(
        kind: :fail, kind_name: "검수 불합격", ref: "검수 #{r[:check_id]}", check_id: r[:check_id], short: failed.positive? ? failed : decimal(r[:fail_qty]), failed: failed,
        fail_total: decimal(r[:fail_qty]), passed: decimal(r[:pass_qty]), picked: decimal(r[:picked_qty]), book: nil, counts: counts, count: now, status: status, open: open, done: open.empty?
      )
    end

    def base(r, key)
      { line_id: key, outbound_line_id: r[:outbound_line_id], order_no: r[:ext_order_no], slice_id: r[:slice_id], location_id: r[:location_id], product_id: r[:product_id],
        product_code: r[:product_code] || r[:product_id].to_s, product_name: r[:product_name] || "상품 #{r[:product_id]}" }
    end

    # 끝나지 않은 출고 줄. 출고 화면과 같은 조회를 쓴다.
    def orders(pair, filters)
      lines = OutboundBoardQuery.rows(warehouse_id: pair[0], owner_id: pair[1], filters: filters, limit: LIMIT).reject { |line| line[:done] }
      if filters["location"]
        here = Sql.all(LINES_AT_SQL, *pair, filters["location"]).map { |r| r[:outbound_line_id] }
        lines = lines.select { |line| here.include?(line[:line_id]) }
      end
      lines.map { |line| order_line(line) }
    end

    # undo: 단계마다 지금 되돌릴 수 있는 수량. 엔진의 한도 검사와 같은 정의다.
    def order_line(line)
      picked = line[:picked_total] - line[:issued]
      undo = { "unreserve" => line[:waits]["allocate"], "deallocate" => line[:waits]["pick_task"], "shortage" => line[:waits]["pick_execute"], "task_cancel" => line[:waits]["pick_execute"],
               "pick_return" => picked - line[:failed], "order_cancel" => line[:done] ? BigDecimal(0) : line[:goal] - line[:issued] - picked }
      line.merge(line_id: "o#{line[:line_id]}", outbound_line_id: line[:line_id], kind: :undo, undo: undo, picked_left: picked, counts: [], open: undo.select { |_step, qty| qty.round(3).positive? }.keys)
    end

    def decimal(value) = DashboardQuery.decimal(value)
  end
end
