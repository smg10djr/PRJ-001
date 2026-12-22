module Wms
  # LLM 제안 기능의 스위치와 기동 조건 (ADR-DEV-025). 시연 전용이며 운영 인증이 아니다.
  module LlmPropose
    # 조건이 하나라도 어긋나면 서버가 뜨지 않는다.
    class BootRefused < StandardError; end

    ENVIRONMENTS = %w[development test].freeze
    TOKEN_HASH = /\A[0-9a-f]{64}\z/

    class << self
      def enabled? = Rails.configuration.x.wms.llm_propose == true
      def instance_id = Rails.configuration.x.wms.llm_instance_id

      # 꺼져 있으면 nil, 켜져 있으면 {토큰 SHA-256 => subject} 를 반환한다. 값은 서버 설정이며 요청에서 오지 않는다 (E1).
      def boot(flag:, tokens:, env:, auth_mode:, dev_login:, adapter:)
        on = flag == "1"
        refuse!("WMS_LLM_PROPOSE and WMS_LLM_TOKENS must not be set in production") if env.to_s == "production" && (on || tokens.present?)
        return nil unless on

        refuse!("WMS_LLM_PROPOSE works only in development") unless ENVIRONMENTS.include?(env.to_s)
        refuse!("WMS_LLM_PROPOSE needs WMS_AUTH_MODE=user") unless auth_mode == "user"
        refuse!("WMS_LLM_PROPOSE needs WMS_DEV_LOGIN=1") unless dev_login == true
        refuse!("WMS_LLM_PROPOSE needs SQLite") unless adapter == "sqlite3"
        token_map(tokens)
      end

      private

      def token_map(text)
        map = StrictJson.parse(text.to_s)
        ok = map.is_a?(Hash) && map.any? && map.all? { |subject, hash| subject.present? && hash.is_a?(String) && TOKEN_HASH.match?(hash) }
        refuse!('WMS_LLM_TOKENS must be {"subject": "SHA-256 hex of the token"}') unless ok
        refuse!("WMS_LLM_TOKENS has the same token for two users") unless map.values.uniq.size == map.size
        map.invert.freeze
      rescue JSON::ParserError
        # 파서의 메시지에는 설정값이 들어 있다. 원인 예외로도 출력되지 않게 끊는다.
        raise BootRefused, "WMS_LLM_TOKENS is not valid JSON or names a user twice", cause: nil
      end

      def refuse!(message) = raise(BootRefused, message)
    end
  end
end
