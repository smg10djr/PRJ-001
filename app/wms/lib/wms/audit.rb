module Wms
  # AUTH_AUDIT 테이블에 기록하는 유일한 모듈(단일 기록자).
  # 항상 INSERT 만 수행하며 REPLACE 나 DELETE 는 하지 않는다 (D10, 정적 테스트로 검증됨).
  # 감사 로그는 추가 전용(append-only)이어야 사후 변조가 불가능하기 때문이다.
  module Audit
    # auth_audit 테이블에 기록 가능한 컬럼의 화이트리스트.
    # 이 목록에 없는 키가 넘어오면 기록 전에 예외로 막는다.
    COLUMNS = %i[attempt_id kind actor_id checked_user_id action_code warehouse_id owner_id grant_id evidence_id
                 command_id doc_request_id decision reason_code policy_version channel agent_id occurred_at].freeze

    # 감사 행 1건을 기록하고, 생성된 행의 id(SQLite last_insert_rowid, PostgreSQL RETURNING)를 반환한다.
    #
    # kind:        감사 종류 (예: GRANTED, DENIED, COMMAND_COMMITTED ...)
    # action_code: 대상 동작 코드 (예: USER_ADMIN, RECEIPT_CONFIRM)
    # attempt_id:  시도 식별자. 지정하지 않으면 새 UUID 를 생성한다.
    # decision:    판정 결과 (기본 "ALLOW", 거부는 "DENY")
    # reason_code: 판정 사유 코드 (기본 "OK")
    # channel:     요청 채널 (기본 "API", 운영 작업은 "OPS")
    # agent_id:    대행자 id (없으면 nil)
    # **ids:       actor_id, warehouse_id 등 나머지 컬럼 값
    def self.write!(kind:, action_code:, attempt_id: SecureRandom.uuid, decision: "ALLOW", reason_code: "OK",
                    channel: "API", agent_id: nil, **ids)
      # 정책 버전과 발생 시각은 항상 서버가 채운다 (요청 값은 신뢰하지 않음, D12).
      row = { attempt_id: attempt_id, kind: kind, action_code: action_code, decision: decision,
              reason_code: reason_code, policy_version: Roles::POLICY_VERSION, channel: channel,
              agent_id: agent_id, occurred_at: Clock.now_ms }.merge(ids)
      # 정의되지 않은 컬럼이 섞여 있으면 SQL 을 만들기 전에 거부한다.
      unknown = row.keys - COLUMNS
      raise ArgumentError, "unknown audit column #{unknown}" unless unknown.empty?

      # nil 값은 제외하여(compact) 테이블의 기본값/NULL 로 저장되게 한다.
      Sql.insert("auth_audit", row.compact)
    end
  end
end
