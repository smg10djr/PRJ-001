# INBOUND_REGISTER: the planned lines of a new inbound order.
class InboundReviewComponent < ProposalReviewComponent
  private

  def document_facts = [["예정 문서 번호", detail[:doc_no]], ["예정일", preview["date_given"] ? preview["effective_date"] : "지정하지 않음 (업무일 적용)"]]

  def place_facts
    party = preview["source_party"]
    [["거래처", party ? named(party["party_id"], party["name"]) : "지정하지 않음"]]
  end

  def tables
    rows = preview["lines"].map { |line| { no: line["line_no"], sku: sku(line), name: line["product_name"], qty: line["qty"], unit: unit(line["unit"]) } }
    [{ caption: "예정 행", rows: rows, columns: [number(:no, "행"), text(:sku, "상품코드"), text(:name, "상품명"), number(:qty, "예정 수량"), text(:unit, "단위")] }]
  end
end
