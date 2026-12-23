module Wms
  # 반입검수 제안의 검토값 (LLM-04). 규칙은 엔진 Documents 의 inspection 과 같다. 줄 수와 관계없이 SELECT 2건이다.
  module InspectionPreview
    COMPARED = { "lines" => {},
                 "arrivals" => { "arrived" => "도착 수량", "prior_pass" => "기존 합격", "prior_fail" => "기존 불합격", "doc_no" => "도착 문서",
                                 "product_code" => "상품코드", "product_name" => "상품명", "unit" => "단위", "lot_no" => "LOT" } }.freeze
    DERIVED = { "lines" => %w[portion_used], "arrivals" => %w[added remaining] }.freeze

    extend PreviewSupport

    class << self
      def build(input, business_day)
        ids = ids(input["lines"], "arrival_line_id")
        arrivals = arrival_lines(ids)
        prior = Sql.all("SELECT arrival_line_id, portion_no, revision_no, status, pass_qty, fail_qty FROM inspection WHERE arrival_line_id IN (?)", ids)
                   .group_by { |row| row[:arrival_line_id] }
        lines = input["lines"].each_with_index.map do |line, i|
          { "line_no" => i + 1, **line, "portion_used" => prior.fetch(line["arrival_line_id"], []).any? { |row| taken?(row, line["portion_no"]) } }
        end
        groups = lines.group_by { |line| line["arrival_line_id"] }.map { |id, group| arrival_of(id, group, arrivals[id], prior.fetch(id, [])) }
        { "business_day" => business_day, "lines" => lines, "arrivals" => groups, "totals" => totals(lines, groups) }
      end

      def validate!(input, preview)
        check_day!(preview["business_day"])
        arrivals = preview["arrivals"].index_by { |a| a["arrival_line_id"] }
        open = arrivals.transform_values { |a| a["arrived"].to_d - a["prior_pass"].to_d - a["prior_fail"].to_d }
        seen = []
        preview["lines"].each do |line|
          no, id = line.values_at("line_no", "arrival_line_id")
          arrival = arrivals.fetch(id)
          refuse!("NOT_FOUND", no) unless arrival["arrived"]
          refuse!("SCOPE", no) unless arrival.values_at("warehouse_id", "owner_id") == input.values_at("warehouse_id", "owner_id")
          refuse!("INSPECTION_LIMIT", no) if (open[id] -= line["pass_qty"].to_d + line["fail_qty"].to_d).negative?
          key = [id, line["portion_no"]]
          refuse!("DOCUMENT_CONFLICT", no) if line["portion_used"] || seen.include?(key) # 회차의 유일키
          seen << key
        end
      end

      def summary(preview)
        { line_count: preview["lines"].size, totals: preview["totals"],
          arrivals: preview["arrivals"].map { |a| a.slice("arrival_line_id", "doc_no", "product_code", "unit", "arrived", "prior_pass", "prior_fail", "added", "remaining") } }
      end

      # 회차는 원문이 아니라 조회에서 온 번호다. 같은 줄이 두 번 옮겨지면 회차만 달라지므로 빼고 비교한다.
      def rechecks(input, preview) = super(input.merge("lines" => input["lines"].map { |line| line.except("portion_no") }), preview)

      private

      # 엔진이 만드는 행은 개정 1, ACTIVE 다. 두 유일 인덱스 중 하나라도 걸리는 회차인지 본다.
      def taken?(row, portion_no) = row[:portion_no] == portion_no && (row[:status] == "ACTIVE" || row[:revision_no] == 1)

      def arrival_of(id, group, row, prior)
        active = prior.select { |i| i[:status] == "ACTIVE" }
        pass, fail = %i[pass_qty fail_qty].map { |key| active.sum(BigDecimal(0)) { |i| decimal(i[key]) }.round(3) }
        added = sum(group, "pass_qty") + sum(group, "fail_qty")
        arrival_facts(id, row).merge("arrived" => Qty.text(row&.dig(:arrived_base_qty)), "prior_pass" => Qty.text(pass), "prior_fail" => Qty.text(fail),
                                     "added" => Qty.text(added), "remaining" => row && Qty.text(decimal(row[:arrived_base_qty]) - pass - fail - added))
      end

      def totals(lines, groups)
        units = groups.to_h { |a| [a["arrival_line_id"], a["unit"]] }
        lines.group_by { |line| units[line["arrival_line_id"]] }
             .map { |unit, group| { "unit" => unit, "pass" => Qty.text(sum(group, "pass_qty")), "fail" => Qty.text(sum(group, "fail_qty")) } }
      end

      def head_values(preview) = { "업무일" => preview["business_day"] }
      def target(group, row) = group == "arrivals" ? "도착 줄 #{row['arrival_line_id']}" : "#{row['line_no']}행"
    end
  end
end
