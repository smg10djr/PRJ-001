module Wms
  # ADR-DEV-027: 예외 처리 화면의 판정 보조 조회. 읽기 전용이다. 목록과 상세 패널은 ExceptionBoardQuery 가 읽는다.
  # 창고·화주나 번호로 한정한다 (SQL-01, SQL-02). 수량은 DB 에서 소수 3자리로 반올림한다 (ADR-DEV-005).
  #   shortage_hold: 부족 보류 하나와 받아들일 수 있는 실사 수량 범위 (ADR-DEV-028)
  #   assignees:     부족 건을 맡을 수 있는 사용자 (ADR-DEV-030)
  #   count_facts:   실사의 표시 정보
  module ExceptionStatusQuery
    DEFAULT_LIMIT = 50

    # 검수 c 의 처분하지 않은 불합격 수량. v_check_remaining 과 같은 계산을 한 검수로 한정한다.
    FAILED = "ROUND(c.fail_qty - COALESCE((SELECT SUM(a.qty) FROM check_action a WHERE a.check_id = c.check_id AND a.action <> 'VOID_PASS'), 0), 3)".freeze

    HOLD_SQL = <<~SQL.freeze
      SELECT h.hold_id, h.slice_id, s.product_id, s.location_id, ROUND(s.on_hand_qty, 3) AS on_hand_qty, ROUND(h.hold_qty, 3) AS hold_qty,
             ROUND(s.allocated_qty + COALESCE((SELECT SUM(o.hold_qty) FROM stock_hold o WHERE o.slice_id = h.slice_id AND o.released_at IS NULL AND o.hold_id <> h.hold_id), 0), 3) AS claimed_qty
      FROM stock_hold h JOIN stock_slice s ON s.slice_id = h.slice_id
      WHERE s.warehouse_id = ? AND s.owner_id = ? AND h.released_at IS NULL AND h.hold_reason = 'PICK_SHORTAGE'
    SQL

    ASSIGNEE_SQL = <<~SQL.freeze
      SELECT u.user_id, u.subject FROM wms_user u
      WHERE u.status = 'ACTIVE' AND EXISTS (SELECT 1 FROM scope_grant g WHERE g.user_id = u.user_id AND g.warehouse_id = ? AND g.owner_id = ? AND g.revoked_at IS NULL)
      ORDER BY u.user_id
      LIMIT ?
    SQL

    module_function

    # 한 부족 보류의 허용 범위. 열린 부족 보류가 아니면 nil.
    def shortage_hold(hold_id, warehouse_id:, owner_id:)
      row = Sql.one("#{HOLD_SQL} AND h.hold_id = ?", warehouse_id, owner_id, hold_id)
      row && with_range(row)
    end

    # 부족 건을 맡을 수 있는 사용자: 이 창고·화주에 유효한 역할이 하나라도 있다.
    def assignees(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT) = Sql.all(ASSIGNEE_SQL, warehouse_id, owner_id, limit)

    # 받은 실사 번호의 표시 정보를 한 번에 읽는다 (SQL-08). { 번호 => { moved:, excess: } }. 분실 실사에는 check_id 도 있다.
    #   moved:  등록 뒤 구획의 원장이나 남은 불합격 수량이 바뀌어 확정할 수 없다 (엔진의 EVIDENCE_STALE, EVIDENCE_QTY 와 같은 비교)
    #   excess: 신고한 부족 수량보다 더 모자란 수량. 없으면 0 (ADR-DEV-028)
    def count_facts(evidence_ids)
      return {} if evidence_ids.empty?

      Sql.all(<<~SQL, *evidence_ids).to_h { |row| [row[:evidence_id].to_i, count_fact(row)] }
        SELECT e.evidence_id, e.ledger_mark, (SELECT max(g.event_id) FROM stock_ledger g WHERE g.slice_id = e.slice_id) AS last_mark,
               e.book_milli, e.book_milli - e.counted_milli AS lost_milli, ROUND(h.hold_qty, 3) AS hold_qty, e.check_id, #{FAILED} AS failed_qty
        FROM count_evidence e LEFT JOIN stock_hold h ON h.hold_id = e.hold_id LEFT JOIN outbound_check c ON c.check_id = e.check_id
        WHERE e.evidence_id IN (#{(['?'] * evidence_ids.size).join(',')})
      SQL
    end

    def count_fact(row)
      moved = row[:ledger_mark].to_i != row[:last_mark].to_i
      return { moved: moved || BigDecimal(row[:failed_qty].to_s) * 1000 != row[:book_milli].to_i, excess: 0, check_id: row[:check_id] } if row[:check_id]

      { moved: moved, excess: [BigDecimal(row[:lost_milli].to_s) / 1000 - BigDecimal(row[:hold_qty].to_s), 0].max }
    end

    # 엔진과 같은 범위: 이 구획의 다른 할당과 보류(claimed) 이상, 장부 이하.
    def with_range(row)
      book, held, claimed = row.values_at(:on_hand_qty, :hold_qty, :claimed_qty).map { |v| BigDecimal(v.to_s) }
      row.merge(on_hand_qty: Qty.text(book), hold_qty: Qty.text(held), claimed_qty: Qty.text(claimed), min: claimed, max: book, range: "#{Qty.short(claimed)} ~ #{Qty.short(book)}")
    end
  end
end
