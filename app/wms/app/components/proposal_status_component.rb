# State of one LLM proposal in words (LLM-02). Each ended state has its own text, so the user knows whether to propose
# again. It does not decide the state: Wms::Proposals.effective does.
class ProposalStatusComponent < ApplicationComponent
  LABELS = {
    ["PENDING", nil] => ["확정 대기", "badge-info"],
    ["CONFIRMED", nil] => ["등록 완료", "badge-success"],
    %w[CANCELLED USER_CANCEL] => ["직접 취소함", "badge-neutral"],
    %w[CANCELLED BASIS_CHANGED] => ["기준 변경으로 종료", "badge-warning"],
    %w[CANCELLED INSTANCE_ENDED] => ["서버 재기동으로 종료", "badge-neutral"],
    %w[EXPIRED TTL] => ["시간 만료", "badge-neutral"]
  }.freeze

  def self.label(status, reason) = LABELS.fetch([status, reason]).first

  def initialize(status:, reason: nil)
    super()
    @status = status
    @text, @css = LABELS.fetch([status, reason])
  end

  def call = tag.span(@text, class: "badge #{@css}", data: { proposal_status: @status })
end
