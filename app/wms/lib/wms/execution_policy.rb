module Wms
  # D9 implementation of the engine's per-request policy object (app/prj001/lib/execution_policy.rb).
  # One instance per engine attempt (a BUSY retry builds a new one). It never reads request data.
  # Hooks that run inside the engine transaction use the engine's connection, so audit rows commit or
  # roll back together with the business rows.
  class ExecutionPolicy
    attr_reader :attempt_id, :action

    def initialize(principal:, action:, channel: "API", agent_id: nil)
      @principal = principal
      @action = action
      @channel = channel
      @agent_id = agent_id
      @attempt_id = SecureRandom.uuid
      @grants = {}
      @pairs = []
      @reason = nil
    end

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
      return nil if approver == @principal.user_id || approver == evidence[:counted_by]

      grant = Sql.one("SELECT * FROM scope_grant WHERE grant_id=? AND revoked_at IS NULL", evidence[:approved_grant_id])
      return nil unless grant && grant[:user_id] == approver &&
                        [grant[:warehouse_id], grant[:owner_id]] == [evidence[:warehouse_id], evidence[:owner_id]] &&
                        Roles.roles_for("EVIDENCE_APPROVE").include?(grant[:role_code]) && Grants.active_user?(approver)

      Audit.write!(kind: "APPROVER_RECHECK", action_code: "EVIDENCE_APPROVE", attempt_id: @attempt_id,
                   actor_id: @principal.user_id, checked_user_id: approver, grant_id: grant[:grant_id],
                   warehouse_id: grant[:warehouse_id], owner_id: grant[:owner_id], evidence_id: evidence[:evidence_id],
                   command_id: facts["command_id"], reason_code: "APPROVER_VALID", channel: @channel, agent_id: @agent_id)
      approver
    end

    # Called by the gateway after the engine raised, in a NEW transaction. A failure here only alarms.
    def record_denied!(error)
      pair = @pairs.first || @pair
      warehouse, owner = pair if pair && Sql.value("SELECT 1 FROM warehouse WHERE warehouse_id=?", pair[0]) &&
                                 Sql.value("SELECT 1 FROM party WHERE party_id=?", pair[1])
      ActiveRecord::Base.transaction do
        Audit.write!(kind: "DENIED", action_code: @action, attempt_id: @attempt_id, decision: "DENY",
                     reason_code: (@reason || error.message).to_s[0, 60], actor_id: @principal.user_id,
                     warehouse_id: warehouse, owner_id: owner, channel: @channel, agent_id: @agent_id)
      end
    rescue StandardError => e
      Rails.logger.error("[wms] audit DENIED row not written: #{e.class}")
    end

    private

    def pair_of(scope) = [scope[:warehouse_id], scope[:owner_id]]

    def code_matches?(code) = @action.split(":").first == code

    def column(resource) = resource == :document ? "doc_request_id" : "command_id"

    def deny(reason)
      @reason = reason
      false
    end

    def refuse!(reason)
      @reason = reason
      raise BusinessEngine::Error, "DENIED"
    end

    def write(kind, resource, row)
      pair = @pairs.first
      Audit.write!(kind: kind, action_code: @action, attempt_id: @attempt_id, actor_id: @principal.user_id,
                   checked_user_id: @principal.user_id, grant_id: @grants.fetch(pair), warehouse_id: pair[0],
                   owner_id: pair[1], column(resource).to_sym => row.id, channel: @channel, agent_id: @agent_id)
    end
  end
end
