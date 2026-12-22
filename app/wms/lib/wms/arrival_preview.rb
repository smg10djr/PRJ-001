module Wms
  # 도착 제안의 검토값 (ADR-DEV-025). 발행 때 저장하고, 확정 때 엔진 트랜잭션 안에서 다시 계산해 전체를 비교한다.
  # 읽기는 입력에 든 번호로만 한정하고 줄마다 조회하지 않는다 (SQL-01, SQL-08): 줄 수와 관계없이 SELECT 5건이다.
  module ArrivalPreview
    # 화면에 쓰는 도크 유형 이름.
    DOCK_NAMES = { "RECEIVING" => "입고장", "STORAGE" => "보관", "STAGING" => "출고 준비" }.freeze

    class << self
      # 정규화된 입력의 검토값. 없는 번호는 nil 로 남기며 거절하지 않는다: 확정 때 값이 사라진 것도 "바뀜"이다.
      def build(input, business_day) = present(input, business_day, facts(input))

      # 발행 때만 하는 업무 검사. 엔진과 같은 코드를 쓰며, 최종 판정은 확정 때 엔진이 다시 한다.
      def validate!(input, preview)
        check_day!(preview["business_day"])
        refuse!("DOCK") unless preview.dig("dock", "location_type") == "RECEIVING"
        plans = preview["plans"].index_by { |p| p["inbound_line_id"] }
        sums = plans.transform_values { |p| p["prior"].to_d }
        preview["lines"].each { |line| check_line!(input, line, plans.fetch(line["inbound_line_id"]), sums) }
        return unless Sql.value("SELECT 1 FROM arrival WHERE warehouse_id=? AND doc_no=?", input["warehouse_id"], input["doc_no"])

        refuse!("DOCUMENT_CONFLICT")
      end

      # 응답에 싣는 요약. 제안자가 원문과 대조할 숫자만 담는다.
      def summary(preview)
        { line_count: preview["lines"].size, totals: preview["totals"],
          plans: preview["plans"].map { |p| p.slice("inbound_line_id", "unit", "planned", "prior", "added", "remaining") } }
      end

      COMPARED = { "plans" => { "planned" => "예정 수량", "prior" => "기존 도착", "revision_no" => "예정 개정", "doc_no" => "예정 문서",
                                "source_party_name" => "거래처" },
                   "lines" => { "product_code" => "상품코드", "product_name" => "상품명", "unit" => "단위", "lot_no" => "LOT" } }.freeze

      # 위 항목에서 계산되는 값. 바뀌어도 따로 알리지 않는다.
      DERIVED = { "plans" => %w[unit added remaining], "lines" => %w[product_found] }.freeze

      # 화면에 보일 변경 전후. 판정은 전체 비교(old == new)이며 여기서는 사람이 알아볼 항목을 고르고, 나머지가 다르면
      # "그 밖의 기준 값" 한 줄을 더한다. 옛 버전이 저장하지 않은 항목은 비교하지 않는다.
      def changes(old, new)
        return [] if old == new

        found = []
        found << change("업무일", nil, old["business_day"], new["business_day"]) if old["business_day"] != new["business_day"]
        docks = [old, new].map { |p| p.dig("dock", "location_type") }
        found << change("도크 유형", nil, *docks.map { |type| DOCK_NAMES.fetch(type, type) }) if docks.uniq.size > 1
        rest = false
        COMPARED.each do |group, fields|
          old[group].zip(new[group]).each do |a, b|
            target = group == "plans" ? "예정 줄 #{a['inbound_line_id']}" : "#{a['line_no']}행"
            differ = a.keys.reject { |key| a[key] == b[key] }
            fields.each { |key, label| found << change(label, target, a[key], b[key]) if differ.include?(key) }
            rest ||= (differ - fields.keys - DERIVED.fetch(group)).any?
          end
        end
        found << change("그 밖의 기준 값", nil, nil, nil) if rest || found.empty?
        found
      end

      private

      def change(label, target, before, after) = { label: label, target: target, before: before, after: after }

      def check_day!(day)
        status = Sql.value("SELECT status FROM be_period WHERE business_day=?", day)
        refuse!("PERIOD_MISSING") unless status
        refuse!("CLOSED") unless status == "OPEN"
      end

      def check_line!(input, line, plan, sums)
        no = line["line_no"]
        refuse!("NOT_FOUND", no) unless plan["planned"] && line["product_found"]
        refuse!("SCOPE", no) unless plan.values_at("warehouse_id", "owner_id") == input.values_at("warehouse_id", "owner_id")
        refuse!("LOT", no) if line["lot_id"] && line["lot_product_id"] != line["product_id"]
        refuse!("PRODUCT_MISMATCH", no) unless plan["product_id"] == line["product_id"]
        total = (sums[plan["inbound_line_id"]] += line["qty"].to_d)
        refuse!("PLAN_LIMIT", no) if total > plan["planned"].to_d
      end

      def facts(input)
        lines = input["lines"]
        plan_ids = ids(lines, "inbound_line_id")
        {
          dock: Sql.one("SELECT location_id, location_type FROM location WHERE location_id=? AND warehouse_id=?", input["dock_location_id"], input["warehouse_id"]),
          products: rows("SELECT product_id, product_code, name, base_uom FROM product WHERE product_id IN (?)", ids(lines, "actual_product_id"), :product_id),
          lots: rows("SELECT lot_id, product_id, lot_no FROM lot WHERE lot_id IN (?)", ids(lines, "lot_id"), :lot_id),
          plans: rows(<<~SQL, plan_ids, :inbound_line_id),
            SELECT l.inbound_line_id, l.line_no, l.product_id, l.plan_base_qty, l.revision_no, o.doc_no, o.warehouse_id, o.owner_id,
                   o.source_party_id, sp.name AS source_party_name
              FROM inbound_line l JOIN inbound_order o ON o.inbound_id=l.inbound_id LEFT JOIN party sp ON sp.party_id=o.source_party_id
             WHERE l.inbound_line_id IN (?)
          SQL
          prior: rows("SELECT inbound_line_id, ROUND(SUM(arrived_base_qty),3) AS qty FROM arrival_line WHERE inbound_line_id IN (?) GROUP BY inbound_line_id",
                      plan_ids, :inbound_line_id)
        }
      end

      def ids(lines, key) = lines.filter_map { |line| line[key] }.uniq
      def rows(text, ids, key) = Sql.all(text, ids).index_by { |row| row[key] }

      def present(input, business_day, facts)
        lines = input["lines"].each_with_index.map { |line, i| line_of(line, i + 1, facts) }
        { "business_day" => business_day, "dock" => facts[:dock]&.stringify_keys, "lines" => lines,
          "plans" => lines.group_by { |l| l["inbound_line_id"] }.map { |id, group| plan_of(id, group, facts) },
          "totals" => lines.group_by { |l| l["unit"] }.map { |unit, group| { "unit" => unit, "added" => Qty.text(added(group)) } } }
      end

      def line_of(line, no, facts)
        product = facts[:products][line["actual_product_id"]]
        lot = facts[:lots][line["lot_id"]]
        { "line_no" => no, "inbound_line_id" => line["inbound_line_id"], "product_id" => line["actual_product_id"], "product_found" => !product.nil?,
          "product_code" => product&.dig(:product_code), "product_name" => product&.dig(:name), "unit" => product&.dig(:base_uom),
          "lot_id" => line["lot_id"], "lot_no" => lot&.dig(:lot_no), "lot_product_id" => lot&.dig(:product_id), "qty" => line["arrived_base_qty"] }
      end

      # 같은 예정행의 줄은 합산한다. 잔량 = 예정 - 누계 - 이번.
      def plan_of(id, group, facts)
        plan = facts[:plans][id] || {}
        prior = decimal(facts[:prior].dig(id, :qty) || 0)
        now = added(group)
        { "inbound_line_id" => id, "doc_no" => plan[:doc_no], "doc_line_no" => plan[:line_no], "source_party_id" => plan[:source_party_id],
          "source_party_name" => plan[:source_party_name], "product_id" => plan[:product_id], "warehouse_id" => plan[:warehouse_id], "owner_id" => plan[:owner_id],
          "revision_no" => plan[:revision_no], "unit" => group.first["unit"], "planned" => Qty.text(plan[:plan_base_qty]), "prior" => Qty.text(prior),
          "added" => Qty.text(now), "remaining" => plan[:plan_base_qty] && Qty.text(decimal(plan[:plan_base_qty]) - prior - now) }
      end

      def added(group) = group.sum(BigDecimal(0)) { |line| line["qty"].to_d }
      def decimal(value) = BigDecimal(value.to_s)
      def refuse!(code, no = nil) = raise(ProposalError.new(code, line_no: no))
    end
  end
end
