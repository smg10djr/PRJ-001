module Wms
  # 반입예정 제안의 검토값 (LLM-04). 규칙은 엔진 Documents 의 plan 과 같다. 줄 수와 관계없이 SELECT 2건 이하다.
  module InboundPreview
    COMPARED = { "lines" => { "product_code" => "상품코드", "product_name" => "상품명", "unit" => "단위" } }.freeze
    DERIVED = { "lines" => %w[product_found] }.freeze

    extend PreviewSupport

    class << self
      def build(input, business_day)
        products = products(ids(input["lines"], "product_id"))
        party = input["source_party_id"] && Sql.one("SELECT party_id, name FROM party WHERE party_id=?", input["source_party_id"])
        lines = input["lines"].each_with_index.map do |line, i|
          product = products[line["product_id"]]
          { "line_no" => i + 1, "product_id" => line["product_id"], "product_found" => !product.nil?, "product_code" => product&.dig(:product_code),
            "product_name" => product&.dig(:name), "unit" => product&.dig(:base_uom), "qty" => line["plan_base_qty"] }
        end
        { "business_day" => business_day, "effective_date" => input["effective_date"] || business_day, "date_given" => input.key?("effective_date"), "source_party" => party&.stringify_keys, "lines" => lines,
          "totals" => lines.group_by { |l| l["unit"] }.map { |unit, group| { "unit" => unit, "added" => Qty.text(sum(group, "qty")) } } }
      end

      def validate!(input, preview)
        refuse!("PERIOD_MISMATCH") if preview["effective_date"] < preview["business_day"] # 예정은 오늘이나 미래만
        check_day!(preview["effective_date"])
        refuse!("NOT_FOUND") if input["source_party_id"] && !preview["source_party"]
        preview["lines"].each { |line| refuse!("NOT_FOUND", line["line_no"]) unless line["product_found"] }
        return unless Sql.value("SELECT 1 FROM inbound_order WHERE warehouse_id=? AND owner_id=? AND doc_no=?", *input.values_at("warehouse_id", "owner_id", "doc_no"))

        refuse!("DOCUMENT_CONFLICT")
      end

      def summary(preview)
        { line_count: preview["lines"].size, effective_date: preview["effective_date"], totals: preview["totals"],
          lines: preview["lines"].map { |line| line.slice("line_no", "product_code", "product_name", "unit", "qty") } }
      end

      private

      def head_values(preview)
        { "업무일" => preview["business_day"], "예정일" => preview["effective_date"], "거래처" => preview.dig("source_party", "name") }
      end

      def target(_group, row) = "#{row['line_no']}행"
    end
  end
end
