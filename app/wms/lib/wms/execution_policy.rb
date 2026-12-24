module Wms
  # 엔진의 요청별 정책 객체(app/prj001/lib/execution_policy.rb)의 D9 구현.
  # 엔진 시도(attempt) 하나당 인스턴스 하나이다 (BUSY 재시도 시 새로 만든다). 요청 데이터는 읽지 않는다.
  # 엔진 트랜잭션 안에서 실행되는 훅은 엔진과 같은 연결을 사용하므로,
  # 감사 행이 업무 행과 함께 커밋되거나 함께 롤백된다.
  class ExecutionPolicy
    # D18: 권한/의무(duty) 거절에 해당하는 내부 사유만 DENIED 행이 될 수 있다.
    # 그 외(수량, 상태, 증빙 데이터, 중복, 장애)는 거절이 아니며 다른 곳(Wms::Ops)에 기록된다.
    DENIAL_REASONS = %w[ACTION_MISMATCH USER_INACTIVE NO_GRANT GRANT_REVOKED NOT_ORIGIN NOT_OWNER SCOPE_CHANGED
                        APPROVER_REVOKED SELF_APPROVAL].freeze
    # 거절이 외부로 드러나는 엔진 오류 메시지.
    # 훅에서 엔진이 DENIED 를 발생시키며, verify_approval! 이 nil 을 돌려주면 MANAGER_REQUIRED 가 된다.
    DENIAL_ERRORS = %w[DENIED MANAGER_REQUIRED].freeze

    attr_reader :attempt_id, :action
    attr_accessor :trace_id

    # principal: 인증된 행위자 / action: 검사할 동작 코드 (예: "CHECK_DISPOSE:MISSING")
    # channel: 요청 채널 / agent_id: 대행자 id / trace_id: BUSY 재시도를 묶는 추적 id
    def initialize(principal:, action:, channel: "API", agent_id: nil, trace_id: nil)
      @trace_id = trace_id
      @principal = principal
      @action = action
      @channel = channel
      @agent_id = agent_id
      @attempt_id = SecureRandom.uuid
      @grants = {}      # [창고, 화주] 쌍 => 이 시도에서 고정(pin)한 grant_id
      @pairs = []       # 이 시도가 다루는 정렬된 [창고, 화주] 쌍 목록
      @denial = nil     # 이 시도에서 기록된 거절 사유 (없으면 nil)
    end

    # 이 시도의 권한/의무 검사가 거절한 경우에만 true (D18).
    def denied? = !@denial.nil?

    # 이 객체는 legacy 모드용이 아님을 엔진에 알린다.
    def legacy? = false

    # 트랜잭션 이전에 호출되는 가벼운 예/아니오 검사. 결정적인 검사는 begin_attempt! 이다.
    # 동작 일치, 사용자 활성, 해당 쌍에 대한 유효 권한 보유를 차례로 확인한다.
    def call(code, scope)
      @pair = pair_of(scope)
      return deny("ACTION_MISMATCH") unless code_matches?(code)
      return deny("USER_INACTIVE") unless Grants.active_user?(@principal.user_id)
      return deny("NO_GRANT") if Grants.open_for(@principal.user_id, *@pair, @action).empty?

      true
    end

    # 트랜잭션 안에서 호출된다. 사용자와 권한을 캐시 없이 다시 읽고, 쌍마다 권한 하나를 고정(pin)한다.
    # 실패하면 사유를 기록하고 엔진에 DENIED 를 발생시킨다.
    def begin_attempt!(code, _resource, scopes)
      @attempt_id = SecureRandom.uuid
      @grants = {}
      @pairs = scopes.map { |s| pair_of(s) }.uniq.sort
      refuse!("ACTION_MISMATCH") unless code_matches?(code)
      refuse!("USER_INACTIVE") unless Grants.active_user?(@principal.user_id)
      @pairs.each do |pair|
        grant = Grants.open_for(@principal.user_id, *pair, @action).first
        refuse!("GRANT_REVOKED") unless grant
        @grants[pair] = grant[:grant_id]
      end
    end

    # D13: user 모드에서 재실행(replay)은 원래 요청을 만든 실행자에게만 허용된다.
    # 최초 커밋 감사 행(COMMAND_COMMITTED)을 찾아 실행자와 범위가 같은지 확인한다.
    def authorize_replay!(resource, row, scopes)
      origin = Sql.one("SELECT actor_id, warehouse_id, owner_id FROM auth_audit WHERE kind='COMMAND_COMMITTED' AND #{column(resource)}=?", row.id)
      refuse!("NOT_ORIGIN") unless origin
      refuse!("NOT_OWNER") unless origin[:actor_id] == @principal.user_id
      refuse!("SCOPE_CHANGED") unless scopes.map { |s| pair_of(s) }.uniq == [[origin[:warehouse_id], origin[:owner_id]]]
    end

    # 허용된 재실행을 감사 행(REPLAY_ALLOWED)으로 기록한다.
    def record_replay!(resource, row) = write("REPLAY_ALLOWED", resource, row)

    # 성공적으로 커밋된 명령을 감사 행(COMMAND_COMMITTED)으로 기록한다.
    def record_success!(resource, row, _scopes) = write("COMMAND_COMMITTED", resource, row)

    # 엔진에 approval: 로 전달된다. 승인자의 user_id 를 반환하거나 nil 을 반환한다 (nil 이면 엔진이 거절).
    # ADR-DEV-030: 처분을 실행한 관리자가 곧 승인자인 처분. 장부 총량이 줄지 않는다. 분실(MISSING)은 아래의 증빙 승인을 거친다.
    MANAGER_DISPOSALS = %w[PASS DAMAGE WRONG_PICK].freeze

    # 저장된 증빙의 승인 정보를 다시 검증한다: 승인 존재 여부, 자기 승인 금지, 승인 당시 권한의 유효성.
    def verify_approval!(_code, _scope, facts)
      # 이 처분의 권한은 begin_attempt! 이 같은 트랜잭션에서 이미 확인하고 고정했다.
      return @principal.user_id if MANAGER_DISPOSALS.include?(facts["disposition"]) && @action == "CHECK_DISPOSE:#{facts['disposition']}"

      evidence = BusinessEngine::CountEvidenceStore.fetch(facts["evidence_id"])
      return nil unless evidence && evidence[:approved_grant_id] && evidence[:approved_by]

      approver = evidence[:approved_by]
      # 승인자가 현재 실행자이거나 실사자(counted_by)와 같으면 자기 승인이므로 거절한다.
      return note_denial("SELF_APPROVAL") if approver == @principal.user_id || approver == evidence[:counted_by]

      # ADR-DEV-018 Q19 (AT18): PostgreSQL 에서는 승인 권한 행을 FOR SHARE 로 읽어, 회수(UPDATE)가 이 소비의 커밋까지 기다리게 한다.
      # 회수가 먼저 커밋됐으면 이 읽기가 그 결과를 보고 거절한다. SQLite 는 쓰기가 직렬이라 잠금 절이 없다.
      grant = Sql.one("SELECT * FROM scope_grant WHERE grant_id=? AND revoked_at IS NULL#{share_lock}", evidence[:approved_grant_id])
      # 승인 권한이 (1) 회수되지 않았고 (2) 승인자 본인의 것이며 (3) 증빙과 같은 창고/화주 쌍이고
      # (4) 승인 역할이며 (5) 승인자가 지금도 ACTIVE 여야 유효하다.
      valid = grant && grant[:user_id] == approver &&
              [grant[:warehouse_id], grant[:owner_id]] == [evidence[:warehouse_id], evidence[:owner_id]] &&
              Roles.roles_for("EVIDENCE_APPROVE").include?(grant[:role_code]) && Grants.active_user?(approver)
      return note_denial("APPROVER_REVOKED") unless valid

      # 재검증에 통과했음을 감사 행(APPROVER_RECHECK)으로 남긴다.
      Audit.write!(kind: "APPROVER_RECHECK", action_code: "EVIDENCE_APPROVE", attempt_id: @attempt_id,
                   actor_id: @principal.user_id, checked_user_id: approver, grant_id: grant[:grant_id],
                   warehouse_id: grant[:warehouse_id], owner_id: grant[:owner_id], evidence_id: evidence[:evidence_id],
                   command_id: facts["command_id"], reason_code: "APPROVER_VALID", channel: @channel, agent_id: @agent_id)
      approver
    end

    # 엔진이 예외를 던지고 그 트랜잭션이 끝난 뒤, 게이트웨이가 새 트랜잭션에서 한 번 호출한다.
    # 이 시도가 권한/의무 사유를 기록했고 엔진 오류가 거절 오류일 때만 DENIED 행을 기록한다.
    # 기록에 실패해도 원래의 거절은 그대로 유지하고 대신 알람을 발생시킨다 (D19).
    # 반환값: 기록했으면 true, 아니면 false.
    def record_denied!(error)
      return false unless @denial && error.is_a?(BusinessEngine::Error) && DENIAL_ERRORS.include?(error.message)

      pair = @pairs.first || @pair
      # 실제로 존재하는 창고/화주일 때만 감사 행에 id 를 남긴다 (존재하지 않는 값이 외래키 오류를 일으키지 않도록).
      warehouse, owner = pair if pair && Sql.value("SELECT 1 FROM warehouse WHERE warehouse_id=?", pair[0]) &&
                                 Sql.value("SELECT 1 FROM party WHERE party_id=?", pair[1])
      ActiveRecord::Base.transaction do
        Audit.write!(kind: "DENIED", action_code: @action, attempt_id: @attempt_id, decision: "DENY",
                     reason_code: @denial, actor_id: @principal.user_id,
                     warehouse_id: warehouse, owner_id: owner, channel: @channel, agent_id: @agent_id)
      end
      true
    rescue StandardError => e
      Ops.alarm("DENIED_AUDIT_WRITE_FAILED", trace: @trace_id, attempt: @attempt_id, error_class: e.class.name)
      false
    end

    private

    # Q19: PostgreSQL 에서만 붙이는 공유 잠금 절.
    def share_lock = ActiveRecord::Base.connection.adapter_name == "PostgreSQL" ? " FOR SHARE" : ""

    # scope 해시에서 [창고ID, 화주ID] 쌍을 꺼낸다.
    def pair_of(scope) = [scope[:warehouse_id], scope[:owner_id]]

    # 엔진이 전달한 명령 코드가 이 정책의 동작과 일치하는지 확인한다.
    # 동작이 "CHECK_DISPOSE:MISSING" 이면 ":" 앞의 "CHECK_DISPOSE" 와 비교한다.
    def code_matches?(code) = @action.split(":").first == code

    # 리소스 종류에 따라 감사 테이블에서 조회/기록할 컬럼 이름을 고른다.
    def column(resource) = resource == :document ? "doc_request_id" : "command_id"

    # 사유를 기록하고 false 를 반환한다 (call 의 거절 응답용).
    def deny(reason)
      note_denial(reason)
      false
    end

    # 사유를 기록하고 엔진에 DENIED 를 발생시켜 트랜잭션을 중단한다 (트랜잭션 내부 훅용).
    def refuse!(reason)
      note_denial(reason)
      raise BusinessEngine::Error, "DENIED"
    end

    # DENIAL_REASONS 에 있는 사유만 기록한다. nil 을 반환하므로 호출자는 `return note_denial(...)` 처럼 쓸 수 있다.
    def note_denial(reason)
      @denial = reason if DENIAL_REASONS.include?(reason)
      nil
    end

    # 이 시도에서 고정한 권한 정보로 감사 행을 기록한다.
    # 리소스에 따라 command_id 또는 doc_request_id 컬럼에 행 id 를 넣는다.
    def write(kind, resource, row)
      pair = @pairs.first
      Audit.write!(kind: kind, action_code: @action, attempt_id: @attempt_id, actor_id: @principal.user_id,
                   checked_user_id: @principal.user_id, grant_id: @grants.fetch(pair), warehouse_id: pair[0],
                   owner_id: pair[1], column(resource).to_sym => row.id, channel: @channel, agent_id: @agent_id)
    end
  end
end
