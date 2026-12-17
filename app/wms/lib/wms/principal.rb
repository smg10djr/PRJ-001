module Wms
  # 한 요청의 인증된 행위자. 불변(immutable) 객체이며 토큰은 절대 보관하지 않는다.
  #   user_id:    내부 사용자 번호 (wms_user.user_id)
  #   issuer:     외부 신원 발급자
  #   subject:    외부 신원 식별자
  #   channel:    요청 채널 (예: "API", "OPS")
  #   request_id: 요청 추적용 식별자
  Principal = Data.define(:user_id, :issuer, :subject, :channel, :request_id)
end
