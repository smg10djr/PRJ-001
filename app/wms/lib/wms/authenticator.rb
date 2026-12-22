module Wms
  # D14. 사용자(user) 모드 전용 인증기.
  # 처리 순서: Bearer 토큰 -> 검증기(verifier) -> (issuer, subject) -> ACTIVE 상태의 wms_user -> Principal.
  # 자동 가입은 없으며, 공유 API 토큰으로의 대체(fallback)도 없다.
  module Authenticator
    # Bearer 토큰으로 얻을 수 있는 자격 종류. SESSION 은 토큰으로 만들 수 없다 (ADR-DEV-025 A3).
    CREDENTIALS = %w[API MCP].freeze

    # 요청(request)에서 Bearer 토큰을 꺼내 검증하고, 인증된 행위자(Principal)를 반환한다.
    #
    # 예외:
    #   Auth::Unavailable("AUTH_NOT_CONFIGURED") - 검증기가 설정되지 않음 (HTTP 503)
    #   Auth::Invalid("MISSING")                 - Authorization 헤더에 토큰이 없음 (HTTP 401)
    #   Auth::Invalid("CREDENTIAL")              - 자격 종류가 없거나 모르는 값임 (HTTP 401)
    #   Auth::Forbidden("UNMAPPED")              - 토큰은 유효하나 매핑된 wms_user 가 없음 (HTTP 403)
    #   Auth::Forbidden("DISABLED")              - 사용자가 비활성(DISABLED) 상태 (HTTP 403)
    def self.call(request)
      verifier = Rails.configuration.x.wms.verifier
      raise Auth::Unavailable, "AUTH_NOT_CONFIGURED" unless verifier.respond_to?(:verify)

      # "Bearer <토큰>" 형식에서 토큰 부분만 추출한다. 형식이 다르거나 공백뿐이면 누락으로 본다.
      token = request.authorization.to_s[/\ABearer (.+)\z/, 1]
      raise Auth::Invalid, "MISSING" if token.nil? || token.strip.empty?

      # 서명/발급자/대상/만료를 검증하고 클레임({issuer:, subject:, ...})을 얻는다.
      claims = verifier.verify(token)
      raise Auth::Invalid, "CREDENTIAL" unless CREDENTIALS.include?(claims[:credential])

      # 외부 신원 (issuer, subject) 를 내부 사용자(wms_user)로 매핑한다.
      user = Sql.one("SELECT user_id, status FROM wms_user WHERE issuer=? AND subject=?",
                     claims.fetch(:issuer), claims.fetch(:subject))
      raise Auth::Forbidden, "UNMAPPED" unless user
      raise Auth::Forbidden, "DISABLED" unless user[:status] == "ACTIVE"

      # 토큰 자체는 Principal 에 담지 않는다 (불변 객체, 토큰 비보관).
      Principal.new(user_id: user[:user_id], issuer: claims[:issuer], subject: claims[:subject],
                    channel: "API", request_id: request.request_id.to_s, credential: claims[:credential])
    end
  end
end
