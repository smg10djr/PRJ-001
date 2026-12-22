# LLM-02 (decision 5): everything a person compares with the original notice before confirming an arrival proposal. All
# values are the ones the server looked up when the proposal was made; the text of the AI is not part of it.
class ProposalReviewComponent < ApplicationComponent
  # detail: Wms::ProposalQuery.detail / proposer: login name
  def initialize(detail:, proposer:)
    super()
    @detail = detail
    @proposer = proposer
    @preview = detail.fetch(:preview)
  end

  attr_reader :detail, :proposer, :preview

  def facts
    [["제안자", proposer], ["경로", "AI (#{detail[:channel]})"], ["업무일", preview["business_day"]], ["도착 문서 번호", detail[:doc_no]],
     ["창고", named(detail[:warehouse_id], detail[:warehouse_code])], ["화주", named(detail[:owner_id], detail[:owner_name])],
     ["거래처", suppliers], ["도크", dock], ["제안 시각", time(detail[:created_at])], ["만료 시각", time(detail[:expires_at])]]
  end

  def line_count = preview["lines"].size
  def totals = preview["totals"].map { |t| "#{t['added']} #{unit(t['unit'])}" }.join(" · ")

  def line_rows
    preview["lines"].map do |line|
      { no: line["line_no"], plan: plan_name(plans.fetch(line["inbound_line_id"])), sku: line["product_code"] || line["product_id"],
        name: line["product_name"], lot: line["lot_id"] ? (line["lot_no"] || line["lot_id"]) : "없음", qty: line["qty"], unit: unit(line["unit"]) }
    end
  end

  def plan_rows
    preview["plans"].map do |plan|
      { plan: plan_name(plan), id: plan["inbound_line_id"], count: preview["lines"].count { |l| l["inbound_line_id"] == plan["inbound_line_id"] },
        planned: plan["planned"], prior: plan["prior"], added: plan["added"], remaining: plan["remaining"], unit: unit(plan["unit"]) }
    end
  end

  def time(milliseconds) = Time.zone.at(0, milliseconds, :millisecond).strftime("%Y-%m-%d %H:%M:%S")

  private

  def plans = (@plans ||= preview["plans"].index_by { |p| p["inbound_line_id"] })
  # A proposal stored before LLM-02 has no document number and no supplier.
  def plan_name(plan) = plan["doc_no"] ? "#{plan['doc_no']} #{plan['doc_line_no']}행" : "기록 없음"
  def named(id, name) = [id, name].compact.join(" ")
  def unit(value) = value || "단위 없음"

  def suppliers
    return "기록 없음" unless preview["plans"].all? { |p| p.key?("source_party_id") }

    preview["plans"].map { |p| p["source_party_id"] && named(p["source_party_id"], p["source_party_name"]) }.compact.uniq.join(", ").presence || "예정 문서에 없음"
  end

  def dock
    place = preview["dock"]
    "#{Wms::ArrivalPreview::DOCK_NAMES.fetch(place['location_type'], place['location_type'])} #{place['location_id']}"
  end
end
