module Wms
  # 같은 request_key 로 다시 시도해도 안전한 잠금 충돌 실패(외부 응답 503 BUSY)를 식별한다.
  # SQLite: BUSY. PostgreSQL(ADR-DEV-018 Q8·Q9): SQLSTATE 55P03 lock_not_available(LockWaitTimeout),
  # 40P01 deadlock_detected(Deadlocked), 40001 serialization_failure(SerializationFailure).
  # 57014 statement_timeout(QueryCanceled)은 재시도하지 않는다(느린 질의는 결함 후보).
  # 연결 끊김(Q8, P07-D PG-13): 서버가 끊긴 세션의 트랜잭션을 롤백하므로 같은 request_key 재시도가 안전하다.
  # 커밋 뒤에 끊겼다면 재시도는 저장된 결과를 재현한다(영수증 유일키). Active Record 8.0.2 는 끊긴 백엔드를
  # ConnectionFailed 로, 다시 연결하지 못한 경우를 ConnectionNotEstablished 로 올리고 다음 사용 때 다시 연결한다.
  # 엔진은 데이터베이스 오류를 자체 오류로 다시 발생시키므로(예: 입고 라인 내부의 DB_ERROR),
  # 원인(cause) 체인을 따라가며 확인해야 한다.
  module Busy
    # 원인 체인을 따라갈 최대 깊이 (순환 참조나 과도한 체인 방지).
    MAX_DEPTH = 6
    # PostgreSQL 재시도 대상(Q8). QueryCanceled(57014)는 StatementTimeout 의 하위 클래스가 아니므로 여기에 들어오지 않는다.
    POSTGRESQL_RETRYABLE = [ActiveRecord::LockWaitTimeout, ActiveRecord::Deadlocked, ActiveRecord::SerializationFailure].freeze
    # 연결 끊김(Q8). SQLite 는 이 예외를 내지 않는다.
    CONNECTION_LOST = [ActiveRecord::ConnectionFailed, ActiveRecord::ConnectionNotEstablished].freeze

    # error 또는 그 원인 체인 중 하나라도 BUSY 계열이면 true.
    def self.busy?(error)
      depth = 0
      while error && depth < MAX_DEPTH
        # Rails 8.0.2 는 SQLite BUSY 를 StatementTimeout 으로 변환하고 원본을 cause 로 보관한다.
        return true if error.is_a?(SQLite3::BusyException) || error.is_a?(ActiveRecord::StatementTimeout)
        # Rails 8.0.2 PostgreSQL 어댑터가 SQLSTATE 로 번역한 예외(translate_exception).
        return true if POSTGRESQL_RETRYABLE.any? { |klass| error.is_a?(klass) }
        return true if CONNECTION_LOST.any? { |klass| error.is_a?(klass) }

        error = error.cause
        depth += 1
      end
      false
    end
  end
end
