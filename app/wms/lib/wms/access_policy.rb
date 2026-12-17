module Wms
  # Builds the engine's `authorize:` callable on the server (E1). It never reads request data.
  # P09-01 placeholder: a configured list of warehouse:owner pairs, only for the receipt and the four P09-02 document commands.
  # The real role and evidence check replaces this later. Do not reuse it as a real service policy.
  module AccessPolicy
    ALLOWED_CODES = %w[RECEIPT_CONFIRM INBOUND_REGISTER ARRIVAL_REGISTER INSPECTION_REGISTER CUSTODY_RETURN].freeze

    def self.authorizer
      allowed = parse(Rails.configuration.x.wms.allowed_scopes)
      lambda do |code, scope|
        ALLOWED_CODES.include?(code) && allowed.include?([scope[:warehouse_id], scope[:owner_id]])
      end
    end

    # "1:1, 1:2" => [[1, 1], [1, 2]]. Anything malformed is dropped, so a typo allows less, not more.
    def self.parse(raw)
      raw.to_s.split(",").filter_map do |pair|
        match = /\A\s*(\d+):(\d+)\s*\z/.match(pair)
        [match[1].to_i, match[2].to_i] if match
      end
    end
  end
end
