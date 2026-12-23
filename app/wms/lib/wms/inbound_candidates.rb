module Wms
  # LLM-04: 예정, 검수, 입고 확정 제안에 쓸 번호의 후보. 읽기 전용이며 트랜잭션을 열지 않는다 (E2).
  # 문서 번호나 코드의 정확한 값으로만 찾고 최대 LIMIT 행을 돌려준다. 다른 창고·화주의 문서는 없는 문서와 같다 (nil).
  # 판정은 제안을 저장할 때와 확정할 때 다시 하므로 여기의 잔량은 안내다.
  module InboundCandidates
    LIMIT = ArrivalCandidates::LIMIT

    # 상품과 거래처 기준정보에는 화주가 없다. 여기서는 원문에서 읽은 값으로만 찾게 한다. 비슷한 값을 고르지 못하게 하려는
    # 것이며 기준정보를 숨기는 장치는 아니다. 제안의 요약과 반입 화면도 번호로 상품과 거래처의 이름을 보여 준다.
    PRODUCTS = "SELECT product_id, product_code, name AS product_name, base_uom AS unit FROM product WHERE product_code=? ORDER BY product_id LIMIT ?".freeze
    PARTIES = "SELECT party_id AS source_party_id, name AS source_party_name FROM party WHERE name=? ORDER BY party_id LIMIT ?".freeze

    # 도착 문서는 창고 안에서 유일하고 줄마다 화주가 있다.
    FACTS = <<~SQL.freeze
      l.arrival_line_id, l.line_no, p.product_code, p.name AS product_name, p.base_uom AS unit, t.lot_no
    SQL
    FROM = <<~SQL.freeze
      FROM arrival a JOIN arrival_line l ON l.arrival_id=a.arrival_id
      LEFT JOIN product p ON p.product_id=l.actual_product_id LEFT JOIN lot t ON t.lot_id=l.lot_id
    SQL
    KNOWN = "SELECT 1 FROM arrival a JOIN arrival_line l ON l.arrival_id=a.arrival_id WHERE a.warehouse_id=? AND a.doc_no=? AND l.owner_id=? LIMIT 1".freeze
    # 유효한 검수를 뺀 수량이 남은 도착행. next_portion_no 는 취소된 검수까지 본 다음 회차다.
    TO_INSPECT = <<~SQL.freeze
      SELECT * FROM (
        SELECT #{FACTS}, l.arrived_base_qty AS arrived,
               ROUND(COALESCE((SELECT SUM(i.pass_qty+i.fail_qty) FROM inspection i WHERE i.arrival_line_id=l.arrival_line_id AND i.status='ACTIVE'), 0), 3) AS prior,
               COALESCE((SELECT MAX(i.portion_no) FROM inspection i WHERE i.arrival_line_id=l.arrival_line_id), 0) + 1 AS next_portion_no
        #{FROM} WHERE a.warehouse_id=? AND a.doc_no=? AND l.owner_id=? AND l.line_no>?) x
       WHERE ROUND(x.arrived - x.prior, 3) > 0 ORDER BY x.line_no LIMIT ?
    SQL
    # 합격 수량이 남은 유효한 검수.
    TO_RECEIVE = <<~SQL.freeze
      SELECT * FROM (
        SELECT #{FACTS}, i.inspection_id, i.portion_no, o.doc_no AS plan_doc_no, i.pass_qty AS passed,
               ROUND(COALESCE((SELECT SUM(r.confirmed_qty) FROM receipt_line r WHERE r.inspection_id=i.inspection_id), 0), 3) AS prior
        #{FROM} JOIN inspection i ON i.arrival_line_id=l.arrival_line_id AND i.status='ACTIVE'
              LEFT JOIN inbound_line n ON n.inbound_line_id=l.inbound_line_id LEFT JOIN inbound_order o ON o.inbound_id=n.inbound_id
         WHERE a.warehouse_id=? AND a.doc_no=? AND l.owner_id=? AND i.inspection_id>?) x
       WHERE ROUND(x.passed - x.prior, 3) > 0 ORDER BY x.inspection_id LIMIT ?
    SQL

    module_function

    def inbound(product_code: nil, source_party_name: nil, **)
      ReadRefusal.ensure_no_outer_transaction!
      { business_day: BusinessDay.current!, products: product_code ? Sql.all(PRODUCTS, product_code, LIMIT) : [],
        source_parties: source_party_name ? Sql.all(PARTIES, source_party_name, LIMIT) : [] }
    end

    def inspection(warehouse_id:, owner_id:, doc_no:, after: 0)
      page(TO_INSPECT, [warehouse_id, doc_no, owner_id], after) do |rows, more|
        { doc_no: doc_no, lines: rows.map { |row| open_qty(row, :arrived) }, next_after_line_no: more ? rows.last[:line_no] : nil }
      end
    end

    def receipt(warehouse_id:, owner_id:, doc_no:, after: 0)
      page(TO_RECEIVE, [warehouse_id, doc_no, owner_id], after) do |rows, more|
        { doc_no: doc_no, effective_date: BusinessDay.current!, inspections: rows.map { |row| open_qty(row, :passed) },
          next_after_inspection_id: more ? rows.last[:inspection_id] : nil }
      end
    end

    def page(sql, document, after)
      ReadRefusal.ensure_no_outer_transaction!
      return nil unless Sql.value(KNOWN, *document)

      rows = Sql.all(sql, *document, after, LIMIT + 1)
      yield rows.first(LIMIT), rows.size > LIMIT
    end

    def open_qty(row, total)
      all, prior = row.values_at(total, :prior).map { |value| BigDecimal(value.to_s) }
      row.merge(total => Qty.text(all), prior: Qty.text(prior), remaining: Qty.text(all - prior))
    end
  end
end
