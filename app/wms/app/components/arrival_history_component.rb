# The arrivals already registered for the plan lines of an arrival proposal, newest first, to compare with the notice.
# rows: Wms::ArrivalPreview.history, one more than the limit when there are more / preview: the stored preview
class ArrivalHistoryComponent < ApplicationComponent
  COLUMNS = [{ key: :plan, label: "예정 문서" }, { key: :doc_no, label: "도착 문서" }, { key: :lot, label: "LOT" }, { key: :qty, label: "도착 수량", numeric: true }, { key: :unit, label: "단위" }].freeze

  def initialize(rows:, preview:)
    super()
    @rows = rows
    @plans = preview.fetch("plans").index_by { |plan| plan["inbound_line_id"] }
  end

  def call = render(ResultTableComponent.new(caption: caption, rows: @rows.first(limit).map { |row| cells(row) }, columns: COLUMNS))

  private

  def limit = Wms::ArrivalPreview::HISTORY_LIMIT
  def caption = @rows.size > limit ? "이미 등록된 도착 (최근 #{limit}행만 표시)" : "이미 등록된 도착"

  def cells(row)
    plan = @plans.fetch(row[:inbound_line_id])
    { plan: plan["doc_no"] ? "#{plan['doc_no']} #{plan['doc_line_no']}행" : "예정 줄 #{row[:inbound_line_id]}", doc_no: "#{row[:doc_no]} #{row[:line_no]}행",
      lot: row[:lot_id] ? (row[:lot_no] || row[:lot_id]) : "없음", qty: Wms::Qty.text(row[:arrived_base_qty]), unit: plan["unit"] || "단위 없음" }
  end
end
