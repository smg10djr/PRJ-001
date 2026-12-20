module Ui
  # S2: count evidences of one pair, shown only. Open to the evidence roles and to AUDIT_READ. No button here writes.
  class CountEvidencesController < BaseController
    include ReadScreen

    ACTIONS = %w[EVIDENCE_REGISTER EVIDENCE_APPROVE EVIDENCE_CANCEL AUDIT_READ].freeze

    def index
      result = read_screen(parser: Wms::ReadParams.method(:evidences), actions: ACTIONS, refusal: "EVIDENCE_LIST") do |query|
        Wms::EvidenceListQuery.call(**query)
      end
      @evidences = result&.fetch(:evidences)
      @next_path = result && next_page_path(:ui_count_evidences_path, result[:next_before_id])
      @screen_state = @evidences.empty? ? :empty : :list if result
    end
  end
end
