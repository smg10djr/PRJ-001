module Wms
  # UI-DESIGN-01: 첫 화면의 시간대별 처리 건수와 최근 처리. 성공한 처리의 감사 행(auth_audit)에서 읽는다. 읽기 전용이다.
  # 감사 표에는 창고·화주 색인이 없어 시간대별 집계는 감사 이벤트 화면과 같이 표를 훑는다 (P08 미결).
  # 처리자 이름은 감사 조회 권한(AUDIT_READ)이 있는 사용자와 본인에게만 준다.
  module RecentWork
    LIMIT = 7
    SLOT_MS = 30 * 60 * 1000
    MIN_SLOTS = 9 # 처리한 시간이 짧아도 4시간 반을 그린다

    # 동작 => [방향, 이름]
    VERBS = {
      "INBOUND_REGISTER" => [:in, "반입예정"], "TRANSFER_PLAN_REGISTER" => [:in, "이동 예정"], "INBOUND_REVISE" => [:in, "예정 정정"], "ARRIVAL_REGISTER" => [:in, "도착"],
      "INSPECTION_REGISTER" => [:in, "검수"], "RECEIPT_CONFIRM" => [:in, "반입 확정"], "CUSTODY_RETURN" => [:in, "반송"], "PUTAWAY_TASK_CREATE" => [:put, "적치지시"],
      "PUTAWAY_EXECUTE" => [:put, "적치"], "OUTBOUND_REGISTER" => [:out, "출고 지시"], "STOCK_RESERVE" => [:out, "예약"], "STOCK_ALLOCATE" => [:out, "할당"],
      "PICK_TASK_CREATE" => [:out, "피킹지시"], "PICK_EXECUTE" => [:out, "피킹"], "OUTBOUND_CHECK" => [:out, "검수"], "SHIP_CONFIRM" => [:out, "출고 확정"],
      "STOCK_UNRESERVE" => [:out, "예약 해제"], "STOCK_DEALLOCATE" => [:out, "할당 해제"], "PICK_TASK_CANCEL" => [:out, "피킹지시 취소"], "PICK_SHORTAGE" => [:out, "부족 신고"],
      "PICK_RETURN" => [:out, "피킹 되돌림"], "OUTBOUND_CANCEL" => [:out, "주문 취소"], "STOCK_HOLD" => [:hold, "보류"], "RELEASE_HOLD" => [:hold, "보류 해제"],
      "EVIDENCE_REGISTER" => [:count, "실사 등록"], "EVIDENCE_APPROVE" => [:count, "실사 승인"], "EVIDENCE_CANCEL" => [:count, "실사 취소"], "SHORTAGE_COUNT" => [:count, "실사 확정"],
      "SHORTAGE_ASSIGN" => [:ex, "담당 지정"], "CHECK_DISPOSE:PASS" => [:ex, "정상 처분"], "CHECK_DISPOSE:DAMAGE" => [:ex, "파손 처분"],
      "CHECK_DISPOSE:WRONG_PICK" => [:ex, "오피킹 처분"], "CHECK_DISPOSE:MISSING" => [:ex, "분실 처분"]
    }.freeze
    SIDES = { in: :in, put: :in, out: :out }.freeze

    NAME = DashboardQuery::PRODUCT_NAME
    arrival = "JOIN arrival a ON a.arrival_id=al.arrival_id LEFT JOIN product p ON p.product_id=al.actual_product_id"
    plan = "SELECT l.inbound_line_id AS id, o.doc_no AS no, #{NAME} AS product, l.plan_base_qty AS qty FROM inbound_line l JOIN inbound_order o ON o.inbound_id=l.inbound_id " \
           "JOIN product p ON p.product_id=l.product_id WHERE l.inbound_line_id IN (?)"
    task = "SELECT t.task_line_id AS id, w.task_no AS no, #{NAME} AS product, t.request_qty AS qty FROM warehouse_task_line t JOIN warehouse_task w ON w.task_id=t.task_id " \
           "JOIN stock_slice s ON s.slice_id=t.from_slice_id JOIN product p ON p.product_id=s.product_id WHERE t.task_line_id IN (?)"
    # 문서 명령은 결과의 줄 번호로 문서와 상품을 찾는다.
    DOCUMENTS = {
      "INBOUND_REGISTER" => plan, "TRANSFER_PLAN_REGISTER" => plan, "PUTAWAY_TASK_CREATE" => task, "PICK_TASK_CREATE" => task,
      "ARRIVAL_REGISTER" => "SELECT al.arrival_line_id AS id, a.doc_no AS no, #{NAME} AS product, al.arrived_base_qty AS qty FROM arrival_line al #{arrival} WHERE al.arrival_line_id IN (?)",
      "INSPECTION_REGISTER" => "SELECT i.inspection_id AS id, a.doc_no AS no, #{NAME} AS product, i.pass_qty+i.fail_qty AS qty FROM inspection i " \
                               "JOIN arrival_line al ON al.arrival_line_id=i.arrival_line_id #{arrival} WHERE i.inspection_id IN (?)",
      "CUSTODY_RETURN" => "SELECT m.custody_move_id AS id, a.doc_no AS no, #{NAME} AS product, m.qty FROM custody_movement m " \
                          "JOIN arrival_line al ON al.arrival_line_id=m.arrival_line_id #{arrival} WHERE m.custody_move_id IN (?)",
      "OUTBOUND_REGISTER" => "SELECT l.outbound_line_id AS id, o.ext_order_no AS no, #{NAME} AS product, l.request_qty AS qty FROM outbound_line l " \
                             "JOIN outbound_order o ON o.outbound_id=l.outbound_id JOIN product p ON p.product_id=l.product_id WHERE l.outbound_line_id IN (?)",
      "OUTBOUND_CHECK" => "SELECT c.check_id AS id, o.ext_order_no AS no, #{NAME} AS product, c.pass_qty+c.fail_qty AS qty FROM outbound_check c " \
                          "JOIN stock_commitment k ON k.commitment_id=c.commitment_id JOIN outbound_line l ON l.outbound_line_id=k.outbound_line_id " \
                          "LEFT JOIN outbound_order o ON o.outbound_id=l.outbound_id JOIN product p ON p.product_id=k.product_id WHERE c.check_id IN (?)"
    }.freeze

    # 재고 명령은 사건과 원장에서 찾는다. 수량은 한 방향의 합 중 가장 큰 값이다 (이동은 나간 수량과 들어온 수량이 같다).
    EVENTS = <<~SQL.freeze
      SELECT e.command_id, e.source_key, e.hold_qty_delta, g.on_hand_delta, g.commitment_delta, #{NAME} AS product, o.ext_order_no, a.doc_no, #{PlaceNames.sql("hs.location_id")} AS hold_location
      FROM work_event e LEFT JOIN stock_ledger g ON g.event_id=e.event_id LEFT JOIN stock_slice s ON s.slice_id=g.slice_id
      LEFT JOIN stock_commitment k ON k.commitment_id=g.commitment_id LEFT JOIN outbound_line l ON l.outbound_line_id=k.outbound_line_id LEFT JOIN outbound_order o ON o.outbound_id=l.outbound_id
      LEFT JOIN receipt_line r ON r.event_id=e.event_id LEFT JOIN arrival_line al ON al.arrival_line_id=r.arrival_line_id LEFT JOIN arrival a ON a.arrival_id=al.arrival_id
      LEFT JOIN stock_hold h ON h.hold_id=e.hold_id LEFT JOIN stock_slice hs ON hs.slice_id=h.slice_id
      LEFT JOIN product p ON p.product_id=COALESCE(s.product_id, k.product_id, hs.product_id)
      WHERE e.command_id IN (?) ORDER BY e.event_id, g.leg_no
    SQL

    COUNTS = "SELECT e.evidence_id AS id, #{NAME} AS product, e.counted_milli FROM count_evidence e JOIN product p ON p.product_id=e.product_id WHERE e.evidence_id IN (?)".freeze

    module_function

    # 오늘(서버 시간대) 처리한 건수. { bins: [{ time:, in:, out: }], in:, out: }
    def hourly(warehouse_id:, owner_id:, now: Time.zone.now)
      start = now.beginning_of_day.to_i * 1000
      rows = Sql.all("SELECT (occurred_at-?)/#{SLOT_MS} AS slot, action_code, COUNT(*) AS n FROM auth_audit " \
                     "WHERE warehouse_id=? AND owner_id=? AND kind='COMMAND_COMMITTED' AND occurred_at>=? GROUP BY 1, 2", start, warehouse_id, owner_id, start)
      counts = Hash.new { |hash, slot| hash[slot] = { in: 0, out: 0 } }
      rows.each do |row|
        side = SIDES[VERBS.dig(row[:action_code], 0)]
        counts[row[:slot].to_i][side] += row[:n].to_i if side
      end
      last = counts.keys.max || ((now.to_i * 1000) - start) / SLOT_MS
      first = [[counts.keys.min || last, last - MIN_SLOTS + 1].min, 0].max
      last = [last, first + MIN_SLOTS - 1].max
      bins = (first..last).map { |slot| { time: format("%02d:%02d", slot / 2, (slot % 2) * 30), **counts.fetch(slot, { in: 0, out: 0 }) } }
      { bins: bins, in: bins.sum { |b| b[:in] }, out: bins.sum { |b| b[:out] } }
    end

    # 최근 처리 LIMIT 건. 문장 수는 건수와 관계없이 종류 수까지다 (SQL-08).
    def recent(warehouse_id:, owner_id:, user_id:)
      names = Grants.open_for(user_id, warehouse_id, owner_id, "AUDIT_READ").any?
      rows = Sql.all("SELECT a.audit_id, a.action_code, a.occurred_at, a.actor_id, a.command_id, a.evidence_id, u.subject, d.result_data FROM auth_audit a " \
                     "LEFT JOIN wms_user u ON u.user_id=a.actor_id LEFT JOIN be_doc_request d ON d.request_id=a.doc_request_id " \
                     "WHERE a.warehouse_id=? AND a.owner_id=? AND a.kind IN ('COMMAND_COMMITTED','REGISTERED','APPROVAL_COMMITTED','CANCELLED') " \
                     "ORDER BY a.audit_id DESC LIMIT ?", warehouse_id, owner_id, LIMIT)
      facts = facts(rows)
      rows.map do |row|
        side, verb = VERBS.fetch(row[:action_code], [nil, row[:action_code]])
        { time: Time.zone.at(row[:occurred_at] / 1000).strftime("%H:%M"), side: side, verb: verb,
          by: names || row[:actor_id] == user_id ? row[:subject] : "다른 사용자", **facts.fetch(row[:audit_id], { no: nil, product: nil, qty: nil }) }
      end
    end

    def facts(rows)
      events = by_id(EVENTS, rows.filter_map { |r| r[:command_id] }, :command_id)
      evidence = by_id(COUNTS, rows.select { |r| r[:command_id].nil? }.filter_map { |r| r[:evidence_id] }, :id)
      lines = rows.to_h { |r| [r[:audit_id], r[:result_data] ? Array(JSON.parse(r[:result_data])["line_ids"]) : []] }
      documents = rows.group_by { |r| r[:action_code] }.to_h { |code, group| [code, DOCUMENTS[code] ? by_id(DOCUMENTS[code], group.flat_map { |r| lines[r[:audit_id]] }, :id) : {}] }
      rows.to_h do |r|
        [r[:audit_id], if r[:command_id] then event_fact(events.fetch(r[:command_id], []))
                       elsif r[:evidence_id] then evidence_fact(r[:evidence_id], evidence.fetch(r[:evidence_id], []))
                       else document_fact(lines[r[:audit_id]].flat_map { |id| documents[r[:action_code]].fetch(id, []) })
                       end]
      end
    end

    def by_id(sql, ids, key) = ids.empty? ? {} : Sql.all(sql, ids.uniq).group_by { |row| row[key] }

    def event_fact(legs)
      first = legs.first
      return { no: nil, product: nil, qty: nil } unless first

      sums = %i[on_hand_delta commitment_delta hold_qty_delta].flat_map do |key|
        values = (key == :hold_qty_delta ? [first] : legs).map { |leg| DashboardQuery.decimal(leg[key]) }
        [values.select(&:positive?).sum, -values.select(&:negative?).sum]
      end
      no = first[:hold_location] ? "위치 #{first[:hold_location]}" : legs.filter_map { |leg| leg[:ext_order_no] || leg[:doc_no] }.first
      { no: no || first[:source_key].to_s.delete_prefix("WMS:"), product: names_of(legs), qty: sums.max }
    end

    def evidence_fact(id, rows) = { no: "실사 #{id}", product: names_of(rows), qty: rows.first && DashboardQuery.decimal(rows.first[:counted_milli]) / 1000 }

    def document_fact(rows) = { no: rows.first&.dig(:no), product: names_of(rows), qty: rows.empty? ? nil : rows.sum { |row| DashboardQuery.decimal(row[:qty]) } }

    def names_of(rows)
      names = rows.filter_map { |row| row[:product] }.uniq
      names.size > 1 ? "#{names.first} 외 #{names.size - 1}" : names.first
    end
  end
end
