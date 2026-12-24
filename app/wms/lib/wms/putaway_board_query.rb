module Wms
  # UI-DESIGN-04: 적치 화면의 목록(반입 확정이 있는 예정 줄)과 상세 패널. 읽기 전용이며 트랜잭션을 열지 않는다 (SQL-01).
  # 줄의 수량 정의는 반입 목록(InboundBoardQuery)과 같다. 반입 확정이 있는 줄만 남긴 뒤 LIMIT 을 건다 (SQL-02).
  # 읽는 양은 반입 목록처럼 이력에 비례해 늘고, 도착 위치는 LIMIT 뒤의 줄에서만 읽는다. 대량 데이터의 비용은 재지 않았다 (P08).
  module PutawayBoardQuery
    LIMIT = InboundBoardQuery::LIMIT
    STEPS = %w[task execute].freeze

    ROWS_SQL = <<~SQL.freeze
      #{InboundBoardQuery::LINES_CTE}
      SELECT p.*, (SELECT MAX(t.to_location_id) FROM arrival_line al JOIN receipt_line r ON r.arrival_line_id=al.arrival_line_id
                   JOIN warehouse_task_line t ON t.receipt_line_id=r.receipt_line_id WHERE al.inbound_line_id=p.inbound_line_id) AS to_location_id
      FROM (SELECT * FROM n WHERE ROUND(confirmed,3)>0 /*filter*/
            ORDER BY CASE WHEN task_open+execute_open>0 THEN 0 ELSE 1 END, inbound_line_id DESC LIMIT ?) p
      ORDER BY CASE WHEN p.task_open+p.execute_open>0 THEN 0 ELSE 1 END, p.inbound_line_id DESC
    SQL

    # 적치지시를 만들 반입 줄. 지시 가능 = 확정 - 지시.
    RECEIPTS_SQL = <<~SQL.freeze
      SELECT r.receipt_line_id, r.receipt_id, r.slice_id,
             ROUND(r.confirmed_qty-COALESCE((SELECT SUM(t.request_qty-t.cancelled_qty) FROM warehouse_task_line t WHERE t.receipt_line_id=r.receipt_line_id),0),3) AS open_qty
      FROM arrival_line al JOIN receipt_line r ON r.arrival_line_id=al.arrival_line_id
      WHERE al.inbound_line_id=? AND al.owner_id=? ORDER BY r.receipt_line_id
    SQL

    # 적치할 지시 줄. 남은 수량 = 지시 - 적치 - 취소.
    TASKS_SQL = <<~SQL.freeze
      SELECT t.task_line_id, w.task_no, t.to_location_id, ROUND(t.request_qty-t.completed_qty-t.cancelled_qty,3) AS open_qty
      FROM arrival_line al JOIN receipt_line r ON r.arrival_line_id=al.arrival_line_id
      JOIN warehouse_task_line t ON t.receipt_line_id=r.receipt_line_id JOIN warehouse_task w ON w.task_id=t.task_id
      WHERE al.inbound_line_id=? AND al.owner_id=? AND w.task_type='PUTAWAY' ORDER BY t.task_line_id
    SQL

    LINE_OF_RECEIPT = "SELECT al.inbound_line_id FROM receipt_line r JOIN arrival_line al ON al.arrival_line_id=r.arrival_line_id WHERE r.receipt_line_id=?".freeze
    LINE_OF_TASK = "SELECT al.inbound_line_id FROM warehouse_task_line t JOIN receipt_line r ON r.receipt_line_id=t.receipt_line_id " \
                   "JOIN arrival_line al ON al.arrival_line_id=r.arrival_line_id WHERE t.task_line_id=?".freeze

    module_function

    def rows(warehouse_id:, owner_id:, filters: {}, limit: LIMIT)
      where, binds = BoardFilter.where(filters, InboundBoardQuery::FILTER_COLUMNS)
      Sql.all(ROWS_SQL.sub("/*filter*/", where), warehouse_id, owner_id, warehouse_id, owner_id, *binds, limit).map do |r|
        row = InboundBoardQuery.row(r)
        open = row[:open] & STEPS
        confirmed, stored = row.values_at(:confirmed, :stored)
        row.merge(open: open, status: InboundBoardQuery.status(open), to_location_id: r[:to_location_id], left: confirmed - stored,
                  done: (confirmed - stored).round(3) <= 0, rate: [(stored * 100 / confirmed).round, 100].min)
      end
    end

    # 반입 확정이 있는 줄의 상태는 적치 두 단계만 본다. 아직 없으면 반입 쪽 상태를 그대로 보인다.
    def detail(warehouse_id:, owner_id:, line_id:)
      line = InboundBoardQuery.detail(warehouse_id: warehouse_id, owner_id: owner_id, line_id: line_id)
      return unless line

      receipts = Sql.all(RECEIPTS_SQL, line_id, owner_id).map { |r| r.slice(:receipt_line_id, :receipt_id, :slice_id).merge(open_qty: InboundBoardQuery.decimal(r[:open_qty])) }
      tasks = Sql.all(TASKS_SQL, line_id, owner_id).map { |t| t.slice(:task_line_id, :task_no, :to_location_id).merge(open_qty: InboundBoardQuery.decimal(t[:open_qty])) }
      line = line.merge(status: InboundBoardQuery.status(line[:open] & STEPS)) if line[:confirmed].positive?
      line.merge(receipts: receipts, tasks: tasks)
    end

    def history(line_id:) = InboundBoardQuery.history(line_id: line_id)
    def stock(**args) = InboundBoardQuery.stock(**args)

    def line_of_receipt(receipt_line_id) = Sql.value(LINE_OF_RECEIPT, receipt_line_id)
    def line_of_task(task_line_id) = Sql.value(LINE_OF_TASK, task_line_id)
  end
end
