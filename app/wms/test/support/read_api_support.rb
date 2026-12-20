# P09-04 IN04 helpers for the three read paths. Users and grants come from the real services, business rows from engine
# calls and the P09-03 API (never direct INSERTs). Expected values in the tests are written by hand from the contract.
require_relative "evidence_api_support"

module ReadApi
  include EvidenceApi

  AVAILABILITY = "/api/v1/stock-availability".freeze
  SLICES = "/api/v1/stock-slices".freeze
  # The six stock tables plus the evidence table: a read must leave them (and nothing else) as they were.
  READ_TABLES = %w[stock_slice stock_ledger stock_hold stock_commitment stock_avail_ctrl work_event command_receipt count_evidence].freeze

  # vera VIEWER on X, yvi VIEWER on Y, plus the evidence world (alice, bob, carl, dina AUDITOR, eve nobody, gus Y roles...).
  def setup_read_world!
    setup_evidence_world!
    make_user("vera", "VIEWER")
    make_user("yvi", "VIEWER", owner_id: 2)
    @audit_base = audit_rows.size
  end

  def read_get(path, query, as: "vera", token: nil)
    headers = {}
    headers["Authorization"] = "Bearer #{token || token_for(as)}" if as || token
    get "#{path}?#{query.is_a?(String) ? query : query.to_query}", headers: headers
    @responses << [response.status, response.body]
    response
  end

  def x(extra = {}) = { warehouse_id: 1, owner_id: 1 }.merge(extra)
  def read_state = table_snapshot.slice(*READ_TABLES)

  # Statements that touch the given tables while the block runs (schema and transaction control are not counted).
  def sql_touching(*tables)
    seen = []
    hook = lambda do |*, payload|
      sql = payload[:sql].to_s
      seen << sql if payload[:name] != "SCHEMA" && tables.any? { |t| sql.include?(t) }
    end
    ActiveSupport::Notifications.subscribed(hook, "sql.active_record") { yield }
    seen
  end
end
