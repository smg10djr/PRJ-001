module Wms
  # D12: server time only, integer UTC milliseconds. Nothing from a request ever supplies a time.
  module Clock
    def self.now_ms = (Time.now.utc.to_f * 1000).to_i
  end
end
