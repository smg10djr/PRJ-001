module Wms
  module Auth
    # HTTP 503 (서비스 이용 불가).
    # 인증 검증기가 설정되지 않았거나 신원 제공자에 접근할 수 없어 인증 자체를 수행할 수 없는 경우.
    class Unavailable < StandardError; end
  end
end
