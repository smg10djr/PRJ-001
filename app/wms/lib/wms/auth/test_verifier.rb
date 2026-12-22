module Wms
  module Auth
    # 테스트 환경 전용 검증기. 토큰은 iss, sub, aud, exp 를 담은 ActiveSupport::MessageVerifier 메시지다.
    # 비밀키(secret)는 테스트 코드가 생성하며, 저장소에는 어떤 비밀도 저장되지 않는다.
    class TestVerifier
      include Verifier

      # secret:   서명 비밀키 (16자 이상)
      # issuer:   기대하는 발급자(iss)
      # audience: 기대하는 대상(aud)
      # clock:    현재 시각(초)을 돌려주는 람다. 테스트에서 만료 시나리오를 만들기 위해 교체 가능.
      def initialize(secret:, issuer:, audience:, clock: -> { Time.now.to_i })
        raise "TestVerifier is for the test environment only" unless Rails.env.test?
        raise ArgumentError, "secret" if secret.to_s.length < 16

        @signer = ActiveSupport::MessageVerifier.new(secret, digest: "SHA256", serializer: JSON, url_safe: true)
        @issuer = issuer
        @audience = audience
        @clock = clock
      end

      # 테스트용 토큰을 발급한다. iss/aud 는 기본값을 쓰되, 잘못된 값 시나리오를 위해 덮어쓸 수 있다.
      # credential 은 자격 종류(ADR-DEV-025 A3)이며 허용 여부는 Authenticator 가 판정한다.
      def issue(sub:, exp:, iss: @issuer, aud: @audience, credential: "API")
        @signer.generate({ "iss" => iss, "sub" => sub, "aud" => aud, "exp" => exp, "cred" => credential })
      end

      # 토큰을 검증하고 {issuer:, subject:, expires_at:, credential:} 을 반환한다.
      # 실패 사유별로 Invalid 를 발생시킨다: SIGNATURE / ISSUER / AUDIENCE / EXPIRED / SUBJECT.
      def verify(token)
        claims = @signer.verified(token.to_s)
        # 서명이 틀리거나 형식이 다르면 verified 는 nil 을 돌려준다.
        raise Invalid, "SIGNATURE" unless claims.is_a?(Hash)
        raise Invalid, "ISSUER" unless claims["iss"] == @issuer
        raise Invalid, "AUDIENCE" unless claims["aud"] == @audience
        exp = claims["exp"]
        # exp 는 정수여야 하며 현재 시각보다 미래여야 한다.
        raise Invalid, "EXPIRED" unless exp.is_a?(Integer) && exp > @clock.call
        raise Invalid, "SUBJECT" unless claims["sub"].is_a?(String) && !claims["sub"].strip.empty?

        { issuer: claims["iss"], subject: claims["sub"], expires_at: exp, credential: claims["cred"] }
      rescue ActiveSupport::MessageVerifier::InvalidSignature, JSON::ParserError
        # 서명 위조나 JSON 손상은 모두 SIGNATURE 로 통일하여 상세 원인을 노출하지 않는다.
        raise Invalid, "SIGNATURE"
      end
    end
  end
end
