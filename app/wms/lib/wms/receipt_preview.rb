module Wms
  # 입고 확정 제안의 검토값 (LLM-04). 규칙은 엔진 ReceiptDocument#check_totals 와 같다. 줄 수와 관계없이 SELECT 6건이다.
  # 확정하면 확정 수량만큼 입고장 재고가 늘어난다. 현재 재고량은 다른 작업으로도 바뀌므로 비교 대상에 넣지 않는다.
  module ReceiptPreview
    COMPARED = { "lines" => {},
                 "inspections" => { "status" => "검수 상태", "passed" => "합격 수량", "prior" => "기존 확정" },
                 "arrivals" => { "custody" => "인수 전 보관", "doc_no" => "도착 문서", "plan_doc_no" => "예정 문서", "product_code" => "상품코드",
                                 "product_name" => "상품명", "unit" => "단위", "lot_no" => "LOT" } }.freeze
    DERIVED = { "lines" => [], "inspections" => %w[added remaining], "arrivals" => %w[added] }.freeze

    extend PreviewSupport

    class << self
      def build(input, business_day)
        facts = facts(input["lines"])
        lines = input["lines"].each_with_index.map { |line, i| { "line_no" => i + 1, "arrival_line_id" => line["arrival_line_id"], "inspection_id" => line["inspection_id"], "qty" => line["confirmed_qty"] } }
        arrivals = lines.group_by { |line| line["arrival_line_id"] }.map { |id, group| arrival_of(id, group, facts) }
        units = arrivals.to_h { |a| [a["arrival_line_id"], a["unit"]] }
        { "business_day" => business_day, "lines" => lines,
          "inspections" => lines.group_by { |line| line["inspection_id"] }.map { |id, group| inspection_of(id, group, facts) }, "arrivals" => arrivals,
          "totals" => lines.group_by { |l| units[l["arrival_line_id"]] }.map { |unit, group| { "unit" => unit, "added" => Qty.text(sum(group, "qty")) } } }
      end

      def validate!(input, preview)
        refuse!("PERIOD_MISMATCH") unless input["effective_date"] == preview["business_day"]
        check_day!(preview["business_day"])
        refuse!("DUPLICATE_EVENT") if Sql.value("SELECT 1 FROM work_event WHERE source_key=?", "WMS:#{input['source_id']}")
        arrivals = preview["arrivals"].index_by { |a| a["arrival_line_id"] }
        inspections = preview["inspections"].index_by { |i| i["inspection_id"] }
        left = [inspections.transform_values { |i| i["passed"].to_d - i["prior"].to_d }, arrivals.transform_values { |a| a["custody"].to_d }]
        basis = basis_of(preview["arrivals"].first)
        preview["lines"].each { |line| check_line!(line, arrivals.fetch(line["arrival_line_id"]), inspections.fetch(line["inspection_id"]), left, basis) }
      end

      def summary(preview)
        arrivals = preview["arrivals"].index_by { |a| a["arrival_line_id"] }
        { line_count: preview["lines"].size, effective_date: preview["business_day"], totals: preview["totals"],
          inspections: preview["inspections"].map do |i|
            i.slice("inspection_id", "arrival_line_id", "passed", "prior", "added", "remaining").merge(arrivals.fetch(i["arrival_line_id"], {}).slice("product_code", "unit"))
          end }
      end

      private

      # 한 전표의 줄은 모두 같은 예정 문서(없으면 같은 도착 문서)에서 와야 한다.
      def basis_of(arrival) = arrival["plan_id"] ? [:plan, arrival["plan_id"]] : [:arrival, arrival["arrival_id"]]

      def check_line!(line, arrival, inspection, left, basis)
        no = line["line_no"]
        refuse!("NOT_FOUND", no) unless arrival["arrival_id"]
        refuse!("UNKNOWN_PRODUCT", no) unless arrival["product_id"]
        refuse!("CTRL_MISSING", no) unless arrival["stock_ready"]
        refuse!("BASIS", no) unless inspection["arrival_line_id"] == arrival["arrival_line_id"] && arrival["plan_matches"]
        refuse!("INACTIVE", no) unless inspection["status"] == "ACTIVE"
        refuse!("MIXED_PLAN", no) unless basis_of(arrival) == basis
        qty = line["qty"].to_d
        refuse!("PASS_LIMIT", no) if (left[0][line["inspection_id"]] -= qty).negative?
        refuse!("CUSTODY", no) if (left[1][line["arrival_line_id"]] -= qty).negative?
      end

      def facts(lines)
        arrival_ids = ids(lines, "arrival_line_id")
        inspection_ids = ids(lines, "inspection_id")
        arrivals = arrival_lines(arrival_ids)
        {
          arrivals: arrivals,
          plans: rows(<<~SQL, arrivals.values.filter_map { |a| a[:inbound_line_id] }.uniq, :inbound_line_id),
            SELECT l.inbound_line_id, l.product_id, o.inbound_id, o.doc_no, o.warehouse_id, o.owner_id
              FROM inbound_line l JOIN inbound_order o ON o.inbound_id=l.inbound_id WHERE l.inbound_line_id IN (?)
          SQL
          # 엔진 dock_balance 와 같은 정의: 도크로 들어온 수량 - 도크에서 나간 수량
          custody: rows(<<~SQL, arrival_ids, :arrival_line_id),
            SELECT m.arrival_line_id, ROUND(SUM(CASE WHEN m.to_location_id=a.dock_location_id THEN m.qty ELSE 0 END)
                                          - SUM(CASE WHEN m.from_location_id=a.dock_location_id THEN m.qty ELSE 0 END), 3) AS qty
              FROM custody_movement m JOIN arrival_line l ON l.arrival_line_id=m.arrival_line_id JOIN arrival a ON a.arrival_id=l.arrival_id
             WHERE m.arrival_line_id IN (?) GROUP BY m.arrival_line_id
          SQL
          inspections: rows("SELECT inspection_id, arrival_line_id, portion_no, status, pass_qty FROM inspection WHERE inspection_id IN (?)", inspection_ids, :inspection_id),
          used: rows("SELECT inspection_id, ROUND(SUM(confirmed_qty),3) AS qty FROM receipt_line WHERE inspection_id IN (?) GROUP BY inspection_id", inspection_ids, :inspection_id),
          controls: Sql.all("SELECT warehouse_id, owner_id, product_id FROM stock_avail_ctrl WHERE product_id IN (?)", arrivals.values.filter_map { |a| a[:product_id] }.uniq)
                       .map { |c| c.values_at(:warehouse_id, :owner_id, :product_id) }
        }
      end

      def arrival_of(id, group, facts)
        row = facts[:arrivals][id]
        plan = row && facts[:plans][row[:inbound_line_id]]
        scope = row&.values_at(:warehouse_id, :owner_id, :product_id)
        arrival_facts(id, row).merge("arrival_id" => row&.dig(:arrival_id), "dock_location_id" => row&.dig(:dock_location_id),
                                     "plan_id" => plan&.dig(:inbound_id), "plan_doc_no" => plan&.dig(:doc_no),
                                     "plan_matches" => plan.nil? || plan.values_at(:warehouse_id, :owner_id, :product_id) == scope,
                                     "stock_ready" => facts[:controls].include?(scope), "custody" => Qty.text(facts[:custody].dig(id, :qty) || 0), "added" => Qty.text(sum(group, "qty")))
      end

      def inspection_of(id, group, facts)
        row = facts[:inspections][id] || {}
        prior = decimal(facts[:used].dig(id, :qty))
        added = sum(group, "qty")
        { "inspection_id" => id, "arrival_line_id" => row[:arrival_line_id], "portion_no" => row[:portion_no], "status" => row[:status], "passed" => Qty.text(row[:pass_qty]),
          "prior" => Qty.text(prior), "added" => Qty.text(added), "remaining" => row[:pass_qty] && Qty.text(decimal(row[:pass_qty]) - prior - added) }
      end

      def head_values(preview) = { "업무일" => preview["business_day"] }

      def target(group, row)
        { "arrivals" => "도착 줄 #{row['arrival_line_id']}", "inspections" => "검수 #{row['inspection_id']}" }.fetch(group) { "#{row['line_no']}행" }
      end
    end
  end
end
