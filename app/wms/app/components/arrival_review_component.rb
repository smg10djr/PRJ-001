# ARRIVAL_REGISTER: the arrived lines, and the plan lines they belong to.
class ArrivalReviewComponent < ProposalReviewComponent
  private

  def document_facts = [["도착 문서 번호", detail[:doc_no]]]
  def place_facts = [["거래처", suppliers], ["도크", dock]]

  def tables
    [{ caption: "도착 행", rows: line_rows, columns: [number(:no, "행"), text(:plan, "예정 문서"), text(:sku, "상품코드"), text(:name, "상품명"), text(:lot, "LOT"),
                                                  number(:qty, "이번 도착"), text(:unit, "단위")] },
     { caption: "예정 대비 수량 (같은 예정 줄은 합산, 제안한 시점 기준)", rows: plan_rows,
       columns: [text(:plan, "예정 문서"), number(:id, "예정 줄 번호"), number(:count, "합산 행 수"), number(:planned, "예정"), number(:prior, "기존 도착"),
                 number(:added, "이번 도착"), number(:remaining, "남는 수량"), text(:unit, "단위")] }]
  end

  def line_rows
    plans = preview["plans"].index_by { |p| p["inbound_line_id"] }
    preview["lines"].map do |line|
      { no: line["line_no"], plan: document(plans.fetch(line["inbound_line_id"])), sku: sku(line), name: line["product_name"], lot: lot(line), qty: line["qty"], unit: unit(line["unit"]) }
    end
  end

  def plan_rows
    counts = preview["lines"].map { |line| line["inbound_line_id"] }.tally
    preview["plans"].map do |plan|
      { plan: document(plan), id: plan["inbound_line_id"], count: counts[plan["inbound_line_id"]], planned: plan["planned"], prior: plan["prior"],
        added: plan["added"], remaining: plan["remaining"], unit: unit(plan["unit"]) }
    end
  end

  # A proposal stored before LLM-02 has no supplier.
  def suppliers
    return "기록 없음" unless preview["plans"].all? { |p| p.key?("source_party_id") }

    preview["plans"].map { |p| p["source_party_id"] && named(p["source_party_id"], p["source_party_name"]) }.compact.uniq.join(", ").presence || "예정 문서에 없음"
  end

  def dock
    place = preview["dock"]
    "#{Wms::ArrivalPreview::DOCK_NAMES.fetch(place['location_type'], place['location_type'])} #{place['location_id']}"
  end
end
