module Wms
  # 한 요청의 인증된 행위자. 불변(immutable) 객체이며 토큰은 절대 보관하지 않는다.
  #   user_id:    내부 사용자 번호 (wms_user.user_id)
  #   issuer:     외부 신원 발급자
  #   subject:    외부 신원 식별자
  #   channel:    요청 채널 (예: "API", "OPS")
  #   request_id: 요청 추적용 식별자
  #   credential: 신원을 증명한 자격 종류 (ADR-DEV-025 A3). 기본값이 없으므로 만드는 쪽이 반드시 밝힌다.
  #     SESSION: 브라우저 로그인 세션 (DevLogin 만 만든다) / API: 일반 Bearer / MCP: 제안 전용 Bearer
  Principal = Data.define(:user_id, :issuer, :subject, :channel, :request_id, :credential) do
    def initialize(credential:, **rest)
      raise ArgumentError, "credential" unless Principal::CREDENTIALS.include?(credential)

      super
    end
  end
  Principal::CREDENTIALS = %w[SESSION API MCP].freeze
end
