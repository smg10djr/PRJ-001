module Wms
  # 엔진의 `authorize:` 콜러블(callable)을 서버 측에서 생성한다 (E1).
  # 요청 데이터는 절대 읽지 않으며, 서버 설정값만으로 허용 여부를 결정한다.
  #
  # P09-01 임시(placeholder) 구현: 설정에 등록된 "창고:화주(warehouse:owner)" 쌍의 목록만 확인하며,
  # 대상은 입고확정(RECEIPT_CONFIRM)과 P09-02의 문서 명령 4종으로 한정된다.
  # 실제 역할/증빙 검사가 구현되면 이 모듈은 대체된다. 실제 서비스 정책으로 재사용해서는 안 된다.
  module AccessPolicy
    # 이 임시 정책이 허용할 수 있는 명령 코드 목록 (그 외 코드는 항상 거부).
    ALLOWED_CODES = %w[RECEIPT_CONFIRM INBOUND_REGISTER ARRIVAL_REGISTER INSPECTION_REGISTER CUSTODY_RETURN].freeze

    # 엔진에 전달할 authorize 람다를 만들어 반환한다.
    # 람다는 (명령 코드, 범위) 를 받아 true/false 를 돌려준다.
    # - 명령 코드가 ALLOWED_CODES 에 포함되고
    # - 범위의 [warehouse_id, owner_id] 쌍이 설정된 허용 목록에 있을 때만 true.
    def self.authorizer
      allowed = parse(Rails.configuration.x.wms.allowed_scopes)
      lambda do |code, scope|
        ALLOWED_CODES.include?(code) && allowed.include?([scope[:warehouse_id], scope[:owner_id]])
      end
    end

    # 설정 문자열을 [[창고ID, 화주ID], ...] 형태의 정수 쌍 배열로 변환한다.
    # 예: "1:1, 1:2" => [[1, 1], [1, 2]]
    # 형식이 잘못된 항목은 버린다. 따라서 오타가 있으면 허용 범위가 넓어지는 것이 아니라 좁아진다(fail closed).
    def self.parse(raw)
      raw.to_s.split(",").filter_map do |pair|
        # 앞뒤 공백을 허용하는 "숫자:숫자" 형식만 인정한다.
        match = /\A\s*(\d+):(\d+)\s*\z/.match(pair)
        [match[1].to_i, match[2].to_i] if match
      end
    end
  end
end
