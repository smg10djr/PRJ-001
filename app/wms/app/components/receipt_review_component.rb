# RECEIPT_CONFIRM: the received lines and the inspections they rest on. This is the proposal that adds stock.
class ReceiptReviewComponent < ProposalReviewComponent
  def effect = "확정하면 입고장의 보유 재고가 #{totals} 늘어납니다."

  private

  # The day is checked when the proposal is made: it is always the business day.
  def document_facts = [["전표 번호", detail[:doc_no]], ["적용일", preview["business_day"]]]
  def place_facts = [["예정 문서", preview["arrivals"].map { |a| a["plan_doc_no"] }.compact.uniq.join(", ").presence || "없음"],
                     ["입고장", preview["arrivals"].map { |a| a["dock_location_id"] }.uniq.join(", ")]]

  def tables
    [{ caption: "입고 확정 행", rows: line_rows, columns: [number(:no, "행"), text(:arrival, "도착 문서"), text(:sku, "상품코드"), text(:name, "상품명"), text(:lot, "LOT"),
                                                     number(:portion, "검수 회차"), number(:qty, "이번 확정"), text(:unit, "단위")] },
     { caption: "검수 합격 대비 수량 (같은 검수는 합산, 제안한 시점 기준)", rows: inspection_rows,
       columns: [text(:arrival, "도착 문서"), number(:id, "검수 번호"), number(:portion, "검수 회차"), number(:passed, "합격"), number(:prior, "기존 확정"),
                 number(:added, "이번 확정"), number(:remaining, "남는 수량"), number(:custody, "인수 전 보관"), text(:unit, "단위")] }]
  end

  def arrivals = (@arrivals ||= preview["arrivals"].index_by { |a| a["arrival_line_id"] })

  def line_rows
    portions = preview["inspections"].to_h { |i| [i["inspection_id"], i["portion_no"]] }
    preview["lines"].map do |line|
      arrival = arrivals.fetch(line["arrival_line_id"])
      { no: line["line_no"], arrival: document(arrival), sku: sku(arrival), name: arrival["product_name"], lot: lot(arrival), portion: portions[line["inspection_id"]],
        qty: line["qty"], unit: unit(arrival["unit"]) }
    end
  end

  def inspection_rows
    preview["inspections"].map do |i|
      arrival = arrivals.fetch(i["arrival_line_id"])
      { arrival: document(arrival), id: i["inspection_id"], portion: i["portion_no"], passed: i["passed"], prior: i["prior"], added: i["added"], remaining: i["remaining"],
        custody: arrival["custody"], unit: unit(arrival["unit"]) }
    end
  end
end
