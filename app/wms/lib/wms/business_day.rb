module Wms
  # 엔진이 기간(period) 테이블과 대조하는 영업일(business day) (E1). 열린 날 중 가장 이른 날이며 마감하면 넘어간다 (ADR-DEV-026).
  # 값은 항상 서버 측에서 결정하며, 요청에서 받은 값은 사용하지 않는다.
  module BusinessDay
    # 현재 영업일 문자열을 반환한다.
    # 설정된 business_day_provider(호출 가능한 객체)를 실행하여 얻은 값을 문자열로 변환한다.
    def self.current
      Rails.configuration.x.wms.business_day_provider.call.to_s
    end
  end
end
