module Api
  module V1
    # P09-04 shared handling of the three read paths (API contract 2). The query string is read by Wms::ReadParams (the
    # same rules as the screens), the permission by Wms::ReadAccess. Reads never open a transaction (E2). A refusal
    # writes one DENIED row; a successful read writes nothing (AU-07).
    module ReadRequest
      extend ActiveSupport::Concern

      included do
        include StrictRequest
      end

      private

      # A bad query becomes 400 with the code (and the names of unknown parameters only).
      def parse_read
        yield
      rescue Wms::ReadParams::Invalid => e
        reject!(e.code, 400, e.params)
      end

      def allowed!(warehouse_id, owner_id, actions:, refusal:)
        return true if Wms::ReadAccess.allowed?(principal, warehouse_id, owner_id, actions: actions, refusal: refusal)

        render_error(403, "DENIED")
        false
      end
    end
  end
end
