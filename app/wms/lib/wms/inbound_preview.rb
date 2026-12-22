module Wms
  # 반입예정 제안의 검토값 (LLM-04). 규칙은 엔진 Documents 의 plan 과 같다. 줄 수와 관계없이 SELECT 2건 이하다.
  module InboundPreview
    COMPARED = { "lines" => { "product_code" => "상품코드", "product_name" => "상품명", "unit" => "단위" } }.freeze
    DERIVED = { "lines" => %w[product_found] }.freeze

    # 확정 화면에 보이는 같은 내용의 기존 예정 수.
    SAME_LIMIT = 10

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

      # same_order: 이 창고·화주에 상품과 수량이 모두 같은 예정이 이미 있다. 문서 번호만 바뀐 같은 예정일 수 있다.
      def rechecks(input, preview) = { same_order: same_orders(input) }.compact_blank.merge(super)

      private

      # 줄 순서와 관계없이 비교한다. 거래처가 서로 다르게 적혀 있으면 다른 예정으로 보고, 한쪽이라도 비어 있으면 같을 수 있다고
      # 본다. total 은 찾은 전체 수다. 창고·화주의 예정 문서를 모두 확인하므로 엔진 트랜잭션 밖에서만 부른다 (SQL-01, SQL-06).
      def same_orders(input)
        party = input["source_party_id"]
        groups = input["lines"].tally
        match = "(SELECT COUNT(*) FROM inbound_line l WHERE l.inbound_id=o.inbound_id AND l.product_id=? AND ROUND(l.plan_base_qty-?,3)=0)=?"
        Sql.all(<<~SQL, *input.values_at("warehouse_id", "owner_id"), party, party, input["lines"].size, *groups.flat_map { |line, n| [line["product_id"], line["plan_base_qty"].to_d, n] }, SAME_LIMIT)
          SELECT o.inbound_id, o.doc_no, sp.name AS source_party_name, COUNT(*) OVER () AS total
            FROM inbound_order o LEFT JOIN party sp ON sp.party_id=o.source_party_id
           WHERE o.warehouse_id=? AND o.owner_id=? AND (? IS NULL OR o.source_party_id IS NULL OR o.source_party_id=?)
             AND (SELECT COUNT(*) FROM inbound_line l WHERE l.inbound_id=o.inbound_id)=?
             AND #{([match] * groups.size).join(' AND ')}
           ORDER BY o.inbound_id DESC LIMIT ?
        SQL
      end

      def head_values(preview)
        { "업무일" => preview["business_day"], "예정일" => preview["effective_date"], "거래처" => preview.dig("source_party", "name") }
      end

      def target(_group, row) = "#{row['line_no']}행"
    end
  end
end
