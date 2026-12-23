module Wms
  # ADR-DEV-027: 예외 처리 화면의 현황. 읽기 전용이다.
  # 모든 조회는 창고·화주로 한정하고 최신순으로 최대 DEFAULT_LIMIT 건만 읽는다 (SQL-01, SQL-02). 수량은 DB 에서 소수 3자리로 반올림한다 (ADR-DEV-005).
  #   pick_lines:     남은 수량이 있는 피킹지시 줄 (피킹 부족 신고 대상)
  #   shortage_holds: 실사를 기다리는 부족 보류와 받아들일 수 있는 실사 수량 범위 (ADR-DEV-028)
  #   picked:         출고 준비 위치에 남은 피킹 완료 재고와 되돌릴 저장 구획
  #   orders:         끝나지 않은 출고 줄과 바로 취소할 수 있는 수량
  module ExceptionStatusQuery
    DEFAULT_LIMIT = 20

    PICK_SQL = <<~SQL.freeze
      SELECT w.task_no, t.task_line_id, c.outbound_line_id, t.from_slice_id, t.request_qty, t.completed_qty,
             ROUND(t.request_qty - t.completed_qty - t.cancelled_qty, 3) AS open_qty
      FROM warehouse_task_line t JOIN warehouse_task w ON w.task_id = t.task_id
      JOIN stock_commitment c ON c.commitment_id = t.commitment_id
      WHERE w.warehouse_id = ? AND w.owner_id = ? AND w.task_type = 'PICK' AND t.status IN ('READY', 'IN_PROGRESS')
      ORDER BY t.task_line_id DESC
      LIMIT ?
    SQL

    HOLD_SQL = <<~SQL.freeze
      SELECT h.hold_id, h.slice_id, s.product_id, s.location_id, ROUND(s.on_hand_qty, 3) AS on_hand_qty, ROUND(h.hold_qty, 3) AS hold_qty,
             ROUND(s.allocated_qty + COALESCE((SELECT SUM(o.hold_qty) FROM stock_hold o WHERE o.slice_id = h.slice_id AND o.released_at IS NULL AND o.hold_id <> h.hold_id), 0), 3) AS claimed_qty
      FROM stock_hold h JOIN stock_slice s ON s.slice_id = h.slice_id
      WHERE s.warehouse_id = ? AND s.owner_id = ? AND h.released_at IS NULL AND h.hold_reason = 'PICK_SHORTAGE'
    SQL

    # 되돌릴 구획: 같은 상품·로트의 저장 구획 중 실사 통제가 없는 것. 이 주문의 피킹이 출발한 구획을 먼저 고른다.
    PICKED_SQL = <<~SQL.freeze
      SELECT k.commitment_id, k.outbound_line_id, k.product_id, ROUND(k.open_qty, 3) AS open_qty,
             (SELECT d.slice_id FROM stock_slice d JOIN location l ON l.location_id = d.location_id
              WHERE d.warehouse_id = s.warehouse_id AND d.owner_id = s.owner_id AND d.product_id = s.product_id
                AND d.lot_id IS NOT DISTINCT FROM s.lot_id AND d.stock_status = 'AVAILABLE' AND l.location_type = 'STORAGE'
                AND NOT EXISTS (SELECT 1 FROM stock_hold h WHERE h.slice_id = d.slice_id AND h.released_at IS NULL AND h.hold_reason = 'PICK_SHORTAGE')
              ORDER BY CASE WHEN EXISTS (SELECT 1 FROM warehouse_task_line t JOIN stock_commitment c ON c.commitment_id = t.commitment_id
                                         WHERE c.outbound_line_id = k.outbound_line_id AND t.from_slice_id = d.slice_id AND t.completed_qty > 0) THEN 0 ELSE 1 END, d.slice_id
              LIMIT 1) AS return_slice_id
      FROM stock_commitment k JOIN stock_slice s ON s.slice_id = k.slice_id
      WHERE k.warehouse_id = ? AND k.owner_id = ? AND k.commitment_stage = 'PICKED' AND k.open_qty > 0
      ORDER BY k.commitment_id DESC
      LIMIT ?
    SQL

    ORDER_SQL = <<~SQL.freeze
      SELECT o.ext_order_no, l.outbound_line_id, l.product_id, l.request_qty, l.issued_qty, l.cancelled_qty,
             (SELECT ROUND(COALESCE(SUM(k.open_qty), 0), 3) FROM stock_commitment k WHERE k.outbound_line_id = l.outbound_line_id AND k.commitment_stage = 'PICKED') AS picked_qty
      FROM outbound_line l JOIN outbound_order o ON o.outbound_id = l.outbound_id
      WHERE l.warehouse_id = ? AND l.owner_id = ? AND o.status IN ('REQUESTED', 'PARTIALLY_SHIPPED')
        AND ROUND(l.request_qty - l.issued_qty - l.cancelled_qty, 3) > 0
      ORDER BY l.outbound_line_id DESC
      LIMIT ?
    SQL

    module_function

    def pick_lines(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT)
      texts(Sql.all(PICK_SQL, warehouse_id, owner_id, limit), :request_qty, :completed_qty, :open_qty)
    end

    def shortage_holds(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT)
      Sql.all("#{HOLD_SQL} ORDER BY h.hold_id DESC LIMIT ?", warehouse_id, owner_id, limit).map { |row| with_range(row) }
    end

    # 한 부족 보류의 허용 범위. 열린 부족 보류가 아니면 nil.
    def shortage_hold(hold_id, warehouse_id:, owner_id:)
      row = Sql.one("#{HOLD_SQL} AND h.hold_id = ?", warehouse_id, owner_id, hold_id)
      row && with_range(row)
    end

    def picked(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT)
      texts(Sql.all(PICKED_SQL, warehouse_id, owner_id, limit), :open_qty)
    end

    def orders(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT)
      Sql.all(ORDER_SQL, warehouse_id, owner_id, limit).map do |row|
        request, issued, cancelled, picked = row.values_at(:request_qty, :issued_qty, :cancelled_qty, :picked_qty).map { |v| BigDecimal(v.to_s) }
        row.merge(request_qty: Qty.text(request), issued_qty: Qty.text(issued), cancelled_qty: Qty.text(cancelled), picked_qty: Qty.text(picked),
                  cancellable_qty: Qty.text(request - issued - cancelled - picked))
      end
    end

    # 받은 실사 번호의 표시 정보를 한 번에 읽는다 (SQL-08). { 번호 => { moved:, excess: } }
    #   moved:  등록 뒤 구획의 원장이 움직여 확정할 수 없다 (엔진의 EVIDENCE_STALE 과 같은 비교)
    #   excess: 신고한 부족 수량보다 더 모자란 수량. 없으면 0 (ADR-DEV-028)
    def count_facts(evidence_ids)
      return {} if evidence_ids.empty?

      Sql.all(<<~SQL, *evidence_ids).to_h { |row| [row[:evidence_id].to_i, { moved: row[:ledger_mark].to_i != row[:last_mark].to_i, excess: [BigDecimal(row[:lost_milli].to_s) / 1000 - BigDecimal(row[:hold_qty].to_s), 0].max }] }
        SELECT e.evidence_id, e.ledger_mark, (SELECT max(g.event_id) FROM stock_ledger g WHERE g.slice_id = e.slice_id) AS last_mark,
               e.book_milli - e.counted_milli AS lost_milli, ROUND(h.hold_qty, 3) AS hold_qty
        FROM count_evidence e JOIN stock_hold h ON h.hold_id = e.hold_id
        WHERE e.evidence_id IN (#{(['?'] * evidence_ids.size).join(',')})
      SQL
    end

    # 엔진과 같은 범위: 이 구획의 다른 할당과 보류(claimed) 이상, 장부 이하.
    def with_range(row)
      book, held, claimed = row.values_at(:on_hand_qty, :hold_qty, :claimed_qty).map { |v| BigDecimal(v.to_s) }
      row.merge(on_hand_qty: Qty.text(book), hold_qty: Qty.text(held), claimed_qty: Qty.text(claimed), min: claimed, max: book, range: "#{Qty.text(claimed)} ~ #{Qty.text(book)}")
    end

    def texts(rows, *keys) = rows.map { |row| row.merge(keys.to_h { |key| [key, Qty.text(row[key])] }) }
  end
end
