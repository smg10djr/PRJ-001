module Wms
  module Auth
    # Test environment only. Tokens are ActiveSupport::MessageVerifier messages carrying iss, sub, aud, exp.
    # The secret is created by the test code; no secret is stored in the repository.
    class TestVerifier
      include Verifier

      def initialize(secret:, issuer:, audience:, clock: -> { Time.now.to_i })
        raise "TestVerifier is for the test environment only" unless Rails.env.test?
        raise ArgumentError, "secret" if secret.to_s.length < 16

        @signer = ActiveSupport::MessageVerifier.new(secret, digest: "SHA256", serializer: JSON, url_safe: true)
        @issuer = issuer
        @audience = audience
        @clock = clock
      end

      def issue(sub:, exp:, iss: @issuer, aud: @audience)
        @signer.generate({ "iss" => iss, "sub" => sub, "aud" => aud, "exp" => exp })
      end

      def verify(token)
        claims = @signer.verified(token.to_s)
        raise Invalid, "SIGNATURE" unless claims.is_a?(Hash)
        raise Invalid, "ISSUER" unless claims["iss"] == @issuer
        raise Invalid, "AUDIENCE" unless claims["aud"] == @audience
        exp = claims["exp"]
        raise Invalid, "EXPIRED" unless exp.is_a?(Integer) && exp > @clock.call
        raise Invalid, "SUBJECT" unless claims["sub"].is_a?(String) && !claims["sub"].strip.empty?

        { issuer: claims["iss"], subject: claims["sub"], expires_at: exp }
      rescue ActiveSupport::MessageVerifier::InvalidSignature, JSON::ParserError
        raise Invalid, "SIGNATURE"
      end
    end
  end
end
