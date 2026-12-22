# The arrivals already registered for the plan lines of an arrival proposal, newest first, to compare with the notice.
# rows: Wms::ArrivalPreview.history / preview: the stored preview
class ArrivalHistoryComponent < ApplicationComponent
  COLUMNS = [{ key: :plan, label: "예정 문서" }, { key: :doc_no, label: "도착 문서" }, { key: :at, label: "등록 시각" }, { key: :lot, label: "LOT" },
             { key: :qty, label: "도착 수량", numeric: true }, { key: :unit, label: "단위" }].freeze

  def initialize(rows:, preview:)
    super()
    @rows = rows
    @plans = preview.fetch("plans").index_by { |plan| plan["inbound_line_id"] }
  end

  def call = render(ResultTableComponent.new(caption: caption, rows: @rows.map { |row| cells(row) }, columns: COLUMNS))

  private

  # Names every plan line whose list is cut, so a missing arrival is not taken for one that never came.
  def caption
    limit = Wms::ArrivalPreview::HISTORY_LIMIT
    cut = @rows.select { |row| row[:total].to_i > limit }.uniq { |row| row[:inbound_line_id] }.map { |row| "#{plan(row)} 모두 #{row[:total]}건" }
    cut.empty? ? "이미 등록된 도착" : "이미 등록된 도착 (예정 줄마다 최근 #{limit}건만 표시: #{cut.join(', ')})"
  end

  def plan(row)
    plan = @plans.fetch(row[:inbound_line_id])
    plan["doc_no"] ? "#{plan['doc_no']} #{plan['doc_line_no']}행" : "예정 줄 #{row[:inbound_line_id]}"
  end

  def cells(row)
    { plan: plan(row), doc_no: "#{row[:doc_no]} #{row[:line_no]}행", at: time(row[:arrived_at]), lot: row[:lot_id] ? (row[:lot_no] || row[:lot_id]) : "없음",
      qty: Wms::Qty.text(row[:arrived_base_qty]), unit: @plans.fetch(row[:inbound_line_id])["unit"] || "단위 없음" }
  end

  # The column holds UTC; SQLite gives it as text without a zone.
  def time(value) = ActiveSupport::TimeZone["UTC"].parse(value.to_s).in_time_zone.strftime("%Y-%m-%d %H:%M")
end
