module Wms
  # 시연용 MCP 토큰 검증기 (ADR-DEV-025 A5). 서버에는 토큰의 SHA-256 만 있고 원문은 없다.
  # 개발 로그인 발급자(urn:wms:dev)의 MCP 자격만 만들므로 다른 API 경로나 확정에는 쓸 수 없다.
  # 폐기는 WMS_LLM_TOKENS 에서 지우고 재기동하는 것이다. 사용자 비활성과 권한 회수는 요청마다 DB 에서 확인한다.
  class DemoTokenVerifier
    include Auth::Verifier

    # subjects: {토큰 SHA-256 16진수 => subject}
    def initialize(subjects)
      @subjects = subjects
    end

    def verify(token)
      given = Digest::SHA256.hexdigest(token.to_s)
      # 항상 전체를 비교해 어느 항목에서 일치했는지 응답 시간으로 드러나지 않게 한다.
      found = @subjects.select { |hash, _| ActiveSupport::SecurityUtils.secure_compare(hash, given) }.values.first
      raise Auth::Invalid, "TOKEN" unless found

      { issuer: DevLogin::ISSUER, subject: found, credential: "MCP" }
    end
  end
end
