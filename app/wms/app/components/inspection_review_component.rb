# INSPECTION_REGISTER: the passed and failed quantity per line, and the arrival lines they inspect.
class InspectionReviewComponent < ProposalReviewComponent
  def totals = preview["totals"].map { |t| "합격 #{t['pass']} · 불합격 #{t['fail']} #{unit(t['unit'])}" }.join(" / ")

  private

  def tables
    [{ caption: "검수 행", rows: line_rows, columns: [number(:no, "행"), text(:arrival, "도착 문서"), text(:sku, "상품코드"), text(:name, "상품명"), text(:lot, "LOT"),
                                                  number(:portion, "검수 회차"), number(:pass, "합격"), number(:fail, "불합격"), text(:unit, "단위")] },
     { caption: "도착 대비 수량 (같은 도착 줄은 합산, 제안한 시점 기준)", rows: arrival_rows,
       columns: [text(:arrival, "도착 문서"), number(:id, "도착 줄 번호"), number(:arrived, "도착"), number(:prior_pass, "기존 합격"), number(:prior_fail, "기존 불합격"),
                 number(:added, "이번 검수"), number(:remaining, "남는 수량"), text(:unit, "단위")] }]
  end

  def line_rows
    arrivals = preview["arrivals"].index_by { |a| a["arrival_line_id"] }
    preview["lines"].map do |line|
      arrival = arrivals.fetch(line["arrival_line_id"])
      { no: line["line_no"], arrival: document(arrival), sku: sku(arrival), name: arrival["product_name"], lot: lot(arrival), portion: line["portion_no"],
        pass: line["pass_qty"], fail: line["fail_qty"], unit: unit(arrival["unit"]) }
    end
  end

  def arrival_rows
    preview["arrivals"].map do |a|
      { arrival: document(a), id: a["arrival_line_id"], arrived: a["arrived"], prior_pass: a["prior_pass"], prior_fail: a["prior_fail"], added: a["added"],
        remaining: a["remaining"], unit: unit(a["unit"]) }
    end
  end
end
