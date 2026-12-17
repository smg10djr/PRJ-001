require "digest"
require "json"

module Wms
  # D2: the role table lives in code. A grant row stores only the role name.
  module Roles
    MAP = {
      "INBOUND" => %w[INBOUND_REGISTER ARRIVAL_REGISTER INSPECTION_REGISTER], "RECEIVER" => %w[RECEIPT_CONFIRM],
      "RETURNER" => %w[CUSTODY_RETURN], "COUNTER" => %w[EVIDENCE_REGISTER], "SUPERVISOR" => %w[EVIDENCE_APPROVE],
      "CANCELLER" => %w[EVIDENCE_CANCEL], "COUNT_EXECUTOR" => %w[SHORTAGE_COUNT],
      "LOSS_EXECUTOR" => %w[CHECK_DISPOSE:MISSING], "VIEWER" => %w[STOCK_READ],
      "AUDITOR" => %w[LEDGER_READ AUDIT_READ], "USER_ADMIN" => %w[USER_ADMIN]
    }.freeze
    POLICY_VERSION = ("auth-v1:" + Digest::SHA256.hexdigest(JSON.generate(MAP))[0, 12]).freeze

    def self.roles_for(action) = MAP.select { |_role, actions| actions.include?(action) }.keys

    def self.role?(name) = MAP.key?(name)
  end
end
