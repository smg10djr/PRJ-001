# LLM-02 (decision 5): everything a person compares with the original notice before confirming a proposal. All values are
# the ones the server looked up when the proposal was made; the text of the AI is not part of it. One subclass per
# proposed command gives its own facts and tables; the subclasses share this template.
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
    [["제안자", proposer], ["경로", "AI (#{detail[:channel]})"], ["업무일", preview["business_day"]], *document_facts,
     ["창고", named(detail[:warehouse_id], detail[:warehouse_code])], ["화주", named(detail[:owner_id], detail[:owner_name])],
     *place_facts, ["제안 시각", time(detail[:created_at])], ["만료 시각", time(detail[:expires_at])]]
  end

  def line_count = preview["lines"].size
  def totals = preview["totals"].map { |t| "#{t['added']} #{unit(t['unit'])}" }.join(" · ")
  # One sentence about what the confirmation changes besides the document, or nil.
  def effect = nil

  def time(milliseconds) = Time.zone.at(0, milliseconds, :millisecond).strftime("%Y-%m-%d %H:%M:%S")

  private

  # [[label, value], ...] of the document itself, and of the supplier or dock.
  def document_facts = []
  def place_facts = []
  # [{ caption:, rows:, columns: }, ...]
  def tables = raise(NotImplementedError)

  def text(key, label) = { key: key, label: label }
  def number(key, label) = { key: key, label: label, numeric: true }
  def named(id, name) = [id, name].compact.join(" ")
  def unit(value) = value || "단위 없음"
  def lot(row) = row["lot_id"] ? (row["lot_no"] || row["lot_id"]) : "없음"
  def sku(row) = row["product_code"] || row["product_id"]
  # A proposal stored before LLM-02 has no document number.
  def document(row) = row["doc_no"] ? "#{row['doc_no']} #{row['doc_line_no']}행" : "기록 없음"
end
