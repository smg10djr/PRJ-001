# One reason to look twice before the confirmation, with what is already registered when there is something to compare.
# recheck: [reason, facts] of PreviewSupport#rechecks / preview: the stored preview
class RecheckComponent < ApplicationComponent
  with_collection_parameter :recheck

  ORDER_COLUMNS = [{ key: :doc_no, label: "예정 문서" }, { key: :party, label: "거래처" }].freeze

  def initialize(recheck:, preview:)
    super()
    @reason, @facts = recheck
    @preview = preview
  end

  def call
    safe_join([tag.div(render(NoticeComponent.new(state: :warning, message: message)), class: "mb-2", data: { recheck: @reason }), table].compact)
  end

  private

  def message
    case @reason
    when :prior_arrival then "이 예정 줄에는 이미 등록된 도착이 있습니다. 문서 번호만 바뀐 같은 반입이면 확정하지 말고 제안을 취소하세요."
    when :same_line then "#{"검수 회차를 빼면 " if @preview["lines"].first.key?("portion_no")}내용이 똑같은 행이 있습니다: #{@facts.map { |group| "#{group.join(', ')}행" }.join(' / ')}. 원문에도 따로 적힌 행인지 확인하고, 한 번만 적혀 있으면 제안을 취소하세요."
    when :no_unit then "#{@facts.join(', ')}행은 원문에 단위가 없어 기준단위 수량으로 보았습니다. 상자처럼 다른 단위일 수 있으면 확정하지 말고 제안을 취소하세요."
    when :no_lot then "#{@facts.join(', ')}행은 LOT 없이 제안되었지만, 이 상품에는 등록된 LOT가 있습니다. 원문에 LOT가 있으면 확정하지 말고 제안을 취소하세요."
    when :same_order then "상품과 수량이 모두 같은 예정이 이미 있습니다. 문서 번호만 바뀐 같은 예정이면 확정하지 말고 제안을 취소하세요."
    else raise ArgumentError, "unknown reason #{@reason}"
    end
  end

  def table
    case @reason
    when :prior_arrival then render(ArrivalHistoryComponent.new(rows: @facts, preview: @preview))
    when :same_order then render(ResultTableComponent.new(caption: order_caption, rows: @facts.map { |row| { doc_no: row[:doc_no], party: row[:source_party_name] || "지정하지 않음" } }, columns: ORDER_COLUMNS))
    end
  end

  def order_caption
    total = @facts.first[:total].to_i
    total > @facts.size ? "내용이 같은 기존 예정 (최근 #{@facts.size}건만 표시, 모두 #{total}건)" : "내용이 같은 기존 예정"
  end
end
