module Wms
  # SQLite BUSY(잠금 충돌) 실패를 식별한다.
  # 엔진은 데이터베이스 오류를 자체 오류로 다시 발생시키므로(예: 입고 라인 내부의 DB_ERROR),
  # 원인(cause) 체인을 따라가며 확인해야 한다.
  module Busy
    # 원인 체인을 따라갈 최대 깊이 (순환 참조나 과도한 체인 방지).
    MAX_DEPTH = 6

    # error 또는 그 원인 체인 중 하나라도 BUSY 계열이면 true.
    def self.busy?(error)
      depth = 0
      while error && depth < MAX_DEPTH
        # Rails 8.0.2 는 SQLite BUSY 를 StatementTimeout 으로 변환하고 원본을 cause 로 보관한다.
        return true if error.is_a?(SQLite3::BusyException) || error.is_a?(ActiveRecord::StatementTimeout)

        error = error.cause
        depth += 1
      end
      false
    end
  end
end
