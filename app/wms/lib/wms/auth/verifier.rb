module Wms
  module Auth
    # D14 인터페이스. 구현체는 bearer 토큰을 {issuer:, subject:, expires_at:, credential:} 해시로 변환하거나,
    # Wms::Auth::Invalid / Wms::Auth::Unavailable 을 발생시켜야 한다.
    # 실제 신원 인증 기관은 아직 정해지지 않았다 (범위 밖).
    # credential 은 "API" 또는 "MCP" 다. 없거나 다른 값이면 Authenticator 가 401 로 거절한다 (ADR-DEV-025 A3).
    module Verifier
      # 토큰을 검증하여 클레임 해시를 반환한다. 구현체가 반드시 재정의해야 한다.
      def verify(_token) = raise(NotImplementedError)
    end
  end
end
