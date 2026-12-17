module Wms
  # D14. user mode only: Bearer -> verifier -> (issuer, subject) -> ACTIVE wms_user -> Principal.
  # There is no auto sign-up and no fallback to the shared API token.
  module Authenticator
    def self.call(request)
      verifier = Rails.configuration.x.wms.verifier
      raise Auth::Unavailable, "AUTH_NOT_CONFIGURED" unless verifier.respond_to?(:verify)

      token = request.authorization.to_s[/\ABearer (.+)\z/, 1]
      raise Auth::Invalid, "MISSING" if token.nil? || token.strip.empty?

      claims = verifier.verify(token)
      user = Sql.one("SELECT user_id, status FROM wms_user WHERE issuer=? AND subject=?",
                     claims.fetch(:issuer), claims.fetch(:subject))
      raise Auth::Forbidden, "UNMAPPED" unless user
      raise Auth::Forbidden, "DISABLED" unless user[:status] == "ACTIVE"

      Principal.new(user_id: user[:user_id], issuer: claims[:issuer], subject: claims[:subject],
                    channel: "API", request_id: request.request_id.to_s)
    end
  end
end
