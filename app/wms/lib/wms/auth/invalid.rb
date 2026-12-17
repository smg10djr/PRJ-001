module Wms
  module Auth
    # HTTP 401 (인증 실패).
    # 토큰이 없거나(MISSING) 서명/발급자/대상/만료/subject 검증에 실패한 경우.
    class Invalid < StandardError; end
  end
end
