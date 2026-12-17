module Wms
  module Auth
    # D14 interface. An implementation turns a bearer token into {issuer:, subject:, expires_at:} or raises
    # Wms::Auth::Invalid / Wms::Auth::Unavailable. The real identity authority is not decided (out of scope).
    module Verifier
      def verify(_token) = raise(NotImplementedError)
    end
  end
end
