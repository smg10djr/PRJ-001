module Wms
  # LLM-03 (결정 4): 도착 제안에 쓸 번호의 후보. 읽기 전용이며 트랜잭션을 열지 않는다 (E2).
  # 예정 문서 하나로 먼저 좁히고(창고·화주·문서번호 유일키), 그 문서의 미완료 행과 관련 상품·LOT·도크만 돌려준다 (SQL-01).
  # 다른 창고·화주의 문서는 없는 문서와 같다 (nil). 줄마다 조회하지 않으며 SELECT 는 최대 4건이다 (SQL-08).
  #
  # LOT 표에는 화주가 없다. 그래서 lot_no 를 주지 않으면 이 창고·화주의 재고나 이 예정행의 도착에 쓰인 LOT 만 보이고,
  # 처음 쓰는 LOT 는 사용자가 원문에서 읽은 lot_no 로 정확히 찾게 한다. 다른 화주의 LOT 목록을 보여 주지 않기 위해서다.
  module ArrivalCandidates
    LIMIT = 20

    ORDER = <<~SQL.freeze
      SELECT o.inbound_id, o.doc_no, sp.name AS source_party_name
        FROM inbound_order o LEFT JOIN party sp ON sp.party_id=o.source_party_id
       WHERE o.warehouse_id=? AND o.owner_id=? AND o.doc_no=?
    SQL
    # 누계는 ArrivalPreview 와 같은 정의다 (도착행 합계, 소수 3자리).
    LINES = <<~SQL.freeze
      SELECT * FROM (
        SELECT l.inbound_line_id, l.line_no, l.product_id, p.product_code, p.name AS product_name, p.base_uom AS unit, l.plan_base_qty AS planned,
               ROUND(COALESCE((SELECT SUM(a.arrived_base_qty) FROM arrival_line a WHERE a.inbound_line_id=l.inbound_line_id), 0), 3) AS prior
          FROM inbound_line l JOIN product p ON p.product_id=l.product_id
         WHERE l.inbound_id=? AND l.line_no>? AND (? IS NULL OR p.product_code=?)) x
       WHERE ROUND(x.planned - x.prior, 3) > 0
       ORDER BY x.line_no LIMIT ?
    SQL
    LOTS_USED = <<~SQL.freeze
      SELECT lot_id, product_id, lot_no FROM lot
       WHERE product_id IN (?)
         AND (lot_id IN (SELECT s.lot_id FROM stock_slice s WHERE s.warehouse_id=? AND s.owner_id=? AND s.product_id IN (?))
              OR lot_id IN (SELECT a.lot_id FROM arrival_line a WHERE a.inbound_line_id IN (?)))
       ORDER BY lot_id DESC LIMIT ?
    SQL
    LOTS_NAMED = "SELECT lot_id, product_id, lot_no FROM lot WHERE product_id IN (?) AND lot_no=? ORDER BY lot_id DESC LIMIT ?".freeze
    DOCKS = "SELECT location_id, location_type FROM location WHERE warehouse_id=? AND location_type='RECEIVING' ORDER BY location_id LIMIT ?".freeze

    module_function

    def call(warehouse_id:, owner_id:, doc_no:, product_code: nil, lot_no: nil, after_line_no: 0)
      ReadRefusal.ensure_no_outer_transaction!
      order = Sql.one(ORDER, warehouse_id, owner_id, doc_no)
      return nil unless order

      lines, more_lines = page(Sql.all(LINES, order[:inbound_id], after_line_no, product_code, product_code, LIMIT + 1))
      lots, more_lots = lines.empty? ? [[], false] : page(lots(lines, warehouse_id, owner_id, lot_no))
      docks, more_docks = page(Sql.all(DOCKS, warehouse_id, LIMIT + 1))
      { doc_no: order[:doc_no], source_party_name: order[:source_party_name], lines: lines.map { |line| line_of(line) },
        next_after_line_no: more_lines ? lines.last[:line_no] : nil, lots: lots, more_lots: more_lots, docks: docks.map { |dock| dock_of(dock) }, more_docks: more_docks }
    end

    def page(rows) = [rows.first(LIMIT), rows.size > LIMIT]

    def lots(lines, warehouse_id, owner_id, lot_no)
      products = lines.map { |line| line[:product_id] }.uniq
      return Sql.all(LOTS_NAMED, products, lot_no, LIMIT + 1) if lot_no

      Sql.all(LOTS_USED, products, warehouse_id, owner_id, products, lines.map { |line| line[:inbound_line_id] }, LIMIT + 1)
    end

    # 도크 이름 열이 없어 확정 화면과 같은 표시명("입고장 1")을 준다.
    def dock_of(dock)
      { location_id: dock[:location_id], name: "#{ArrivalPreview::DOCK_NAMES.fetch(dock[:location_type])} #{dock[:location_id]}" }
    end

    def line_of(line)
      planned, prior = line.values_at(:planned, :prior).map { |value| BigDecimal(value.to_s) }
      line.merge(planned: Qty.text(planned), prior: Qty.text(prior), remaining: Qty.text(planned - prior))
    end
  end
end
