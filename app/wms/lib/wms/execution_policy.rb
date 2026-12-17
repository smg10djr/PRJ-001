module Wms
  # D9 implementation of the engine's per-request policy object (app/prj001/lib/execution_policy.rb).
  # One instance per engine attempt (a BUSY retry builds a new one). It never reads request data.
  # Hooks that run inside the engine transaction use the engine's connection, so audit rows commit or
  # roll back together with the business rows.
  class ExecutionPolicy
    # D18: only these internal reasons are permission or duty refusals and may become a DENIED row. Anything else
    # (quantity, state, evidence data, duplicates, faults) is not a refusal and is logged elsewhere (Wms::Ops).
    DENIAL_REASONS = %w[ACTION_MISMATCH USER_INACTIVE NO_GRANT GRANT_REVOKED NOT_ORIGIN NOT_OWNER SCOPE_CHANGED
                        APPROVER_REVOKED SELF_APPROVAL].freeze
    # The engine errors a refusal surfaces as (the engine raises DENIED from the hooks, MANAGER_REQUIRED when
    # verify_approval! answers nil).
    DENIAL_ERRORS = %w[DENIED MANAGER_REQUIRED].freeze

    attr_reader :attempt_id, :action
    attr_accessor :trace_id

    def initialize(principal:, action:, channel: "API", agent_id: nil, trace_id: nil)
      @trace_id = trace_id
      @principal = principal
      @action = action
      @channel = channel
      @agent_id = agent_id
      @attempt_id = SecureRandom.uuid
      @grants = {}
      @pairs = []
      @denial = nil
    end

    # True only when a permission or duty check of this attempt refused (D18).
    def denied? = !@denial.nil?

    def legacy? = false

    # Before the transaction: a cheap yes/no. The decisive check is begin_attempt!.
    def call(code, scope)
      @pair = pair_of(scope)
      return deny("ACTION_MISMATCH") unless code_matches?(code)
      return deny("USER_INACTIVE") unless Grants.active_user?(@principal.user_id)
      return deny("NO_GRANT") if Grants.open_for(@principal.user_id, *@pair, @action).empty?

      true
    end

    # Inside the transaction. Re-reads user and grants (no cache) and pins one grant per pair.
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

    # D13: user mode replays only for the executor who made the original request.
    def authorize_replay!(resource, row, scopes)
      origin = Sql.one("SELECT actor_id, warehouse_id, owner_id FROM auth_audit WHERE kind='COMMAND_COMMITTED' AND #{column(resource)}=?", row.id)
      refuse!("NOT_ORIGIN") unless origin
      refuse!("NOT_OWNER") unless origin[:actor_id] == @principal.user_id
      refuse!("SCOPE_CHANGED") unless scopes.map { |s| pair_of(s) }.uniq == [[origin[:warehouse_id], origin[:owner_id]]]
    end

    def record_replay!(resource, row) = write("REPLAY_ALLOWED", resource, row)

    def record_success!(resource, row, _scopes) = write("COMMAND_COMMITTED", resource, row)

    # Passed to the engine as approval:. Returns the approver's user_id or nil (the engine then refuses).
    def verify_approval!(_code, _scope, facts)
      evidence = BusinessEngine::CountEvidenceStore.fetch(facts["evidence_id"])
      return nil unless evidence && evidence[:approved_grant_id] && evidence[:approved_by]

      approver = evidence[:approved_by]
      return note_denial("SELF_APPROVAL") if approver == @principal.user_id || approver == evidence[:counted_by]

      grant = Sql.one("SELECT * FROM scope_grant WHERE grant_id=? AND revoked_at IS NULL", evidence[:approved_grant_id])
      valid = grant && grant[:user_id] == approver &&
              [grant[:warehouse_id], grant[:owner_id]] == [evidence[:warehouse_id], evidence[:owner_id]] &&
              Roles.roles_for("EVIDENCE_APPROVE").include?(grant[:role_code]) && Grants.active_user?(approver)
      return note_denial("APPROVER_REVOKED") unless valid

      Audit.write!(kind: "APPROVER_RECHECK", action_code: "EVIDENCE_APPROVE", attempt_id: @attempt_id,
                   actor_id: @principal.user_id, checked_user_id: approver, grant_id: grant[:grant_id],
                   warehouse_id: grant[:warehouse_id], owner_id: grant[:owner_id], evidence_id: evidence[:evidence_id],
                   command_id: facts["command_id"], reason_code: "APPROVER_VALID", channel: @channel, agent_id: @agent_id)
      approver
    end

    # Called once by the gateway after the engine raised and its transaction ended, in a NEW transaction. It writes a
    # DENIED row only when this attempt recorded a permission/duty reason and the engine error is the refusal one.
    # A write failure keeps the original refusal and raises an alarm instead (D19).
    def record_denied!(error)
      return false unless @denial && error.is_a?(BusinessEngine::Error) && DENIAL_ERRORS.include?(error.message)

      pair = @pairs.first || @pair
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

    def pair_of(scope) = [scope[:warehouse_id], scope[:owner_id]]

    def code_matches?(code) = @action.split(":").first == code

    def column(resource) = resource == :document ? "doc_request_id" : "command_id"

    def deny(reason)
      note_denial(reason)
      false
    end

    def refuse!(reason)
      note_denial(reason)
      raise BusinessEngine::Error, "DENIED"
    end

    # Only a listed reason counts; nil is returned so a caller can `return note_denial(...)`.
    def note_denial(reason)
      @denial = reason if DENIAL_REASONS.include?(reason)
      nil
    end

    def write(kind, resource, row)
      pair = @pairs.first
      Audit.write!(kind: kind, action_code: @action, attempt_id: @attempt_id, actor_id: @principal.user_id,
                   checked_user_id: @principal.user_id, grant_id: @grants.fetch(pair), warehouse_id: pair[0],
                   owner_id: pair[1], column(resource).to_sym => row.id, channel: @channel, agent_id: @agent_id)
    end
  end
end
