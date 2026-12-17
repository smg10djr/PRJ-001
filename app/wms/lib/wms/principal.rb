module Wms
  # The authenticated actor of one request. Immutable. Never holds the token.
  Principal = Data.define(:user_id, :issuer, :subject, :channel, :request_id)
end
