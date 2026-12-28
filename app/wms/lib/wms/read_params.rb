module Wms
  # P09-04 Q7: one reading of the query string for the JSON API and the screens. A bad query raises Invalid(code); the
  # caller turns the code into 400 JSON or into a screen message. Names are checked first, then required keys, then
  # values. Values must be strings (an array or hash value is an ID error). Nothing here reads the database.
  module ReadParams
    class Invalid < StandardError
      attr_reader :code, :params

      def initialize(code, params = nil)
        super(code)
        @code = code
        @params = params
      end
    end

    ID_TEXT = /\A[1-9]\d{0,17}\z/
    INSTANT = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?Z\z/
    AVAILABILITY_NAMES = %w[warehouse_id owner_id product_id].freeze
    SLICES_NAMES = %w[warehouse_id owner_id product_id location_id limit before_id].freeze
    MASTERS_NAMES = %w[warehouse_id owner_id limit before_id q id new].freeze # id: the open row, new: the register dialog
    EVIDENCES_NAMES = %w[warehouse_id owner_id status purpose_code product_id limit before_id].freeze
    AUDIT_NAMES = %w[warehouse_id owner_id kind evidence_id from to limit before_id].freeze

    CANDIDATE_NAMES = %w[warehouse_id owner_id doc_no product_code lot_no after_line_no].freeze
    INBOUND_NAMES = %w[warehouse_id owner_id product_code source_party_name].freeze
    TEXT_MAX = 120

    module_function

    def invalid!(code, params = nil) = raise(Invalid.new(code, params))

    def names!(raw, allowed)
      unknown = (raw.keys - allowed).map(&:to_s).uniq.first(20)
      invalid!("UNKNOWN_PARAM", unknown) if unknown.any?
    end

    def pair_present!(raw)
      invalid!("FIELDS") unless raw.key?("warehouse_id") && raw.key?("owner_id")
    end

    def id!(value)
      invalid!("ID") unless value.is_a?(String) && ID_TEXT.match?(value)
      Integer(value, 10)
    end

    def optional_id(raw, name) = raw.key?(name) ? id!(raw[name]) : nil

    def limit!(value, max)
      invalid!("LIMIT") unless value.is_a?(String) && /\A\d{1,3}\z/.match?(value)
      limit = Integer(value, 10)
      invalid!("LIMIT") unless limit.between?(1, max)
      limit
    end

    def availability(raw)
      names!(raw, AVAILABILITY_NAMES)
      pair_present!(raw)
      invalid!("FIELDS") unless raw.key?("product_id")
      { warehouse_id: id!(raw["warehouse_id"]), owner_id: id!(raw["owner_id"]), product_id: id!(raw["product_id"]) }
    end

    def slices(raw, max: StockQuery::MAX_LIMIT)
      names!(raw, SLICES_NAMES)
      pair_present!(raw)
      query = { warehouse_id: id!(raw["warehouse_id"]), owner_id: id!(raw["owner_id"]),
                product_id: optional_id(raw, "product_id"), location_id: optional_id(raw, "location_id"),
                before_id: optional_id(raw, "before_id") }
      query[:limit] = limit!(raw["limit"], max) if raw.key?("limit")
      query
    end

    def masters(raw)
      names!(raw, MASTERS_NAMES)
      pair_present!(raw)
      query = { warehouse_id: id!(raw["warehouse_id"]), owner_id: id!(raw["owner_id"]), before_id: optional_id(raw, "before_id") }
      query[:limit] = limit!(raw["limit"], MasterQuery::MAX_LIMIT) if raw.key?("limit")
      query[:q] = optional_text(raw, "q")
      query[:id] = optional_id(raw, "id")
      query
    end

    def evidences(raw)
      names!(raw, EVIDENCES_NAMES)
      pair_present!(raw)
      query = { warehouse_id: id!(raw["warehouse_id"]), owner_id: id!(raw["owner_id"]),
                product_id: optional_id(raw, "product_id"), before_id: optional_id(raw, "before_id") }
      if raw.key?("status")
        invalid!("STATUS") unless EvidenceListQuery::STATUSES.include?(raw["status"])
        query[:status] = raw["status"]
      end
      if raw.key?("purpose_code")
        invalid!("PURPOSE") unless EvidenceListQuery::PURPOSES.include?(raw["purpose_code"])
        query[:purpose_code] = raw["purpose_code"]
      end
      query[:limit] = limit!(raw["limit"], EvidenceListQuery::MAX_LIMIT) if raw.key?("limit")
      query
    end

    def audit(raw, max: AuditQuery::MAX_LIMIT)
      names!(raw, AUDIT_NAMES)
      pair_present!(raw)
      query = { warehouse_id: id!(raw["warehouse_id"]), owner_id: id!(raw["owner_id"]) }
      if raw.key?("kind")
        invalid!("KIND") unless raw["kind"].is_a?(String) && AuditQuery::KINDS.include?(raw["kind"])
        query[:kind] = raw["kind"]
      end
      query[:evidence_id] = id!(raw["evidence_id"]) if raw.key?("evidence_id")
      query[:before_id] = id!(raw["before_id"]) if raw.key?("before_id")
      query[:limit] = limit!(raw["limit"], max) if raw.key?("limit")
      query.merge!(period(raw))
    end

    # LLM-03. The plan document comes first; the product code and the LOT number are exact matches that narrow it.
    def arrival_candidates(raw)
      names!(raw, CANDIDATE_NAMES)
      pair_present!(raw)
      invalid!("DOC_NO") unless raw["doc_no"].is_a?(String) && ProposalInput::DOC_NO.match?(raw["doc_no"])
      { warehouse_id: id!(raw["warehouse_id"]), owner_id: id!(raw["owner_id"]), doc_no: raw["doc_no"],
        product_code: optional_text(raw, "product_code"), lot_no: optional_text(raw, "lot_no"),
        after_line_no: optional_id(raw, "after_line_no") || 0 }
    end

    # LLM-04. At least one of the two exact values, so the master tables cannot be listed.
    def inbound_candidates(raw)
      names!(raw, INBOUND_NAMES)
      pair_present!(raw)
      invalid!("FIELDS") unless raw.key?("product_code") || raw.key?("source_party_name")
      { warehouse_id: id!(raw["warehouse_id"]), owner_id: id!(raw["owner_id"]), product_code: optional_text(raw, "product_code"),
        source_party_name: optional_text(raw, "source_party_name") }
    end

    # LLM-04. The arrival document of the inspection and receipt candidates; after: the name of its page parameter.
    def arrival_document(raw, after:)
      names!(raw, %w[warehouse_id owner_id doc_no] + [after])
      pair_present!(raw)
      invalid!("DOC_NO") unless raw["doc_no"].is_a?(String) && ProposalInput::DOC_NO.match?(raw["doc_no"])
      { warehouse_id: id!(raw["warehouse_id"]), owner_id: id!(raw["owner_id"]), doc_no: raw["doc_no"], after: optional_id(raw, after) || 0 }
    end

    # ONT-06. One JSON text; Wms::Ontology reads it. A warehouse or owner parameter is unknown here on purpose.
    def ontology(raw)
      names!(raw, %w[query])
      invalid!("FIELDS") unless raw["query"].is_a?(String) && raw["query"].valid_encoding?
      raw["query"]
    end

    def menus(raw)
      names!(raw, %w[name])
      { name: optional_text(raw, "name") }
    end

    def optional_text(raw, name)
      return nil unless raw.key?(name)

      value = raw[name]
      invalid!("TEXT", [name]) unless value.is_a?(String) && value.valid_encoding? && !value.match?(/[[:cntrl:]]/) && value.strip.length.between?(1, TEXT_MAX)
      value.strip
    end

    # from is inclusive, to is exclusive. With both, from < to and the width is at most 31 days. With only one the
    # other end is 31 days away from it, so no request reads an unbounded period.
    def period(raw)
      from = raw.key?("from") ? instant!(raw["from"]) : nil
      to = raw.key?("to") ? instant!(raw["to"]) : nil
      span = AuditQuery::MAX_SPAN_MS
      to = from + span if from && !to
      from = to - span if to && !from
      return {} unless from

      invalid!("RANGE") unless from < to && to - from <= span
      { from_ms: from, to_ms: to }
    end

    def instant!(value)
      invalid!("DATE") unless value.is_a?(String) && INSTANT.match?(value)
      (Time.iso8601(value).to_r * 1000).to_i
    rescue ArgumentError
      invalid!("DATE")
    end
  end
end
