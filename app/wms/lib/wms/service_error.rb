module Wms
  # WMS 서비스(사용자 관리, 증빙 서비스)가 내는 거부(refusal) 오류.
  # 메시지는 항상 고정된 코드 문자열이다 (예: "FIELDS", "DENIED", "USER_EXISTS").
  # 사용자 입력이나 내부 정보가 메시지에 섞이지 않는다.
  class ServiceError < StandardError; end
end
