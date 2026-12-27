module Ui
  # S2: count evidences of one pair, shown only. Open to the evidence roles and to AUDIT_READ. No button here writes.
  class CountEvidencesController < BaseController
    include ReadScreen

    ACTIONS = %w[EVIDENCE_REGISTER EVIDENCE_APPROVE EVIDENCE_CANCEL AUDIT_READ].freeze

    def index
      result = read_screen(parser: Wms::ReadParams.method(:evidences), actions: ACTIONS, refusal: "EVIDENCE_LIST") do |query|
        Wms::EvidenceListQuery.call(**query)
      end
      @evidences = result && named_rows(result[:evidences])
      @next_path = result && next_page_path(:ui_count_evidences_path, result[:next_before_id])
      @screen_state = @evidences.empty? ? :empty : :list if result
    end

    private

    # U-04: names and Korean time instead of the codes, product numbers and UTC of the query object (the JSON API keeps those).
    def named_rows(rows)
      products = Wms::EvidenceListQuery.product_names(rows.map { |row| row[:product_id] }.uniq)
      rows.map do |row|
        row.merge(purpose_code: Wms::CodeNames.named(Wms::CodeNames::EVIDENCE_PURPOSE, row[:purpose_code]), status: Wms::CodeNames.named(Wms::CodeNames::EVIDENCE_STATUS, row[:status]),
                  product: products.fetch(row[:product_id]), **row.slice(:counted_at, :approved_at, :consumed_at).transform_values { |at| Wms::CodeNames.korean_time(at) })
      end
    end
  end
end
