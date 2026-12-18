module Wms
  # P09-03 계약 6절. AUTH_AUDIT 를 창고·화주 쌍 한 개 범위로 읽는 읽기 전용 조회. SELECT 만 한다.
  # Wms::Audit 를 부르지 않고 wms_user 를 조인하지 않는다(신원 원문 비노출). 응답 필드는 허용 목록 16개뿐이다.
  # 쌍별 인덱스는 없다(P08 미결): 쌍 조건 조회는 현재 auth_audit 를 훑는다.
  module AuditQuery
    # 응답에 나가는 열(허용 목록). attempt_id, agent_id 와 그 밖의 열은 SELECT 하지 않는다.
    FIELDS = %w[audit_id occurred_at kind action_code decision reason_code actor_id checked_user_id warehouse_id owner_id
                grant_id evidence_id command_id doc_request_id policy_version channel].freeze
    # 이 API 에서 조회할 수 있는 종류. 쌍 없는 계정 종류(BOOTSTRAP, USER_*)는 제외한다(Q10).
    KINDS = %w[REGISTERED APPROVAL_COMMITTED CANCELLED COMMAND_COMMITTED REPLAY_ALLOWED DENIED GRANTED REVOKED
               APPROVER_RECHECK].freeze
    DEFAULT_LIMIT = 50
    MAX_LIMIT = 200
    MAX_SPAN_MS = 31 * 24 * 3600 * 1000

    module_function

    # 조건은 모두 바인딩이다. 쌍 조건은 항상 붙으며 NULL 쌍 행은 `=` 비교에서 제외된다.
    # 반환: { events: [...], limit:, next_before_id: }
    def call(warehouse_id:, owner_id:, kind: nil, evidence_id: nil, from_ms: nil, to_ms: nil, limit: DEFAULT_LIMIT, before_id: nil)
      where = ["warehouse_id=?", "owner_id=?"]
      binds = [warehouse_id, owner_id]
      { "kind=?" => kind, "evidence_id=?" => evidence_id, "occurred_at>=?" => from_ms, "occurred_at<?" => to_ms,
        "audit_id<?" => before_id }.each do |fragment, value|
        next if value.nil?

        where << fragment
        binds << value
      end
      rows = Sql.all("SELECT #{FIELDS.join(', ')} FROM auth_audit WHERE #{where.join(' AND ')} ORDER BY audit_id DESC LIMIT ?",
                     *binds, limit + 1)
      more = rows.size > limit
      page = rows.first(limit).map { |row| row.merge(occurred_at: iso(row[:occurred_at])) }
      { events: page, limit: limit, next_before_id: more ? page.last[:audit_id] : nil }
    end

    # UTC 밀리초 -> "2026-12-18T01:23:45.678Z"
    def iso(ms) = Time.at(ms / 1000, ms % 1000, :millisecond).utc.strftime("%Y-%m-%dT%H:%M:%S.%LZ")
  end
end
