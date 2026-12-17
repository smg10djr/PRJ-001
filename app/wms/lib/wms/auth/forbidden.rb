module Wms
  module Auth
    # HTTP 403 (금지됨).
    # 인증은 되었으나 시스템 사용이 허용되지 않는 경우: 매핑된 사용자 없음(UNMAPPED), 비활성 사용자(DISABLED).
    class Forbidden < StandardError; end
  end
end
