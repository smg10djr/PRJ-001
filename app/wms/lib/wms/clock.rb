module Wms
  # D12: 서버 시간만 사용하며, 정수형 UTC 밀리초로 표현한다.
  # 요청에서 전달된 값이 시간으로 쓰이는 일은 없다 (클라이언트 시계 조작 방지).
  module Clock
    # 현재 시각을 UTC 기준 epoch 밀리초(정수)로 반환한다.
    def self.now_ms = (Time.now.utc.to_f * 1000).to_i
  end
end
