module Api
  module V1
    # P09-04 shared handling of the three read paths (API contract 2). Query strings are read strictly: a fixed list of
    # names, string values only, ids of 1 to 18 digits. Reads never open a transaction (E2). A refusal writes one
    # DENIED row through Wms::ReadRefusal; a successful read writes nothing (AU-07).
    module ReadRequest
      extend ActiveSupport::Concern

      included do
        include StrictRequest
      end

      private

      def id_param!(value)
        reject!("ID") unless value.is_a?(String) && StrictRequest::PATH_ID.match?(value)
        Integer(value, 10)
      end

      def limit_param!(value, max)
        reject!("LIMIT") unless value.is_a?(String) && /\A\d{1,3}\z/.match?(value)
        limit = Integer(value, 10)
        reject!("LIMIT") unless limit.between?(1, max)
        limit
      end

      # The raw query hash after the name check. Pair keys are required.
      def read_query!(allowed)
        raw = request.query_parameters
        reject_unknown!(raw.keys, allowed)
        reject!("FIELDS") unless raw.key?("warehouse_id") && raw.key?("owner_id")
        raw
      end

      def optional_id(raw, name) = raw.key?(name) ? id_param!(raw[name]) : nil

      # true when one of `actions` is open for this user on the pair; otherwise records the refusal and answers 403.
      def allowed!(warehouse_id, owner_id, actions:, refusal:)
        return true if actions.any? { |action| Wms::Grants.open_for(principal.user_id, warehouse_id, owner_id, action).any? }

        Wms::ReadRefusal.record!(principal, warehouse_id, owner_id, action: refusal)
        render_error(403, "DENIED")
        false
      end
    end
  end
end
