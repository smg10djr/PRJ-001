module Wms
  # The only code that calls the engine. It does not open a transaction (E2: the engine rejects an
  # outer one with OUTER_TRANSACTION) and it builds authorize and business_day itself (E1).
  # BUSY is retried a few times with the same input, hence the same request_key (E4). Business
  # rule failures are never retried.
  #
  # AUTH-04 (E6): in user mode every attempt, including a BUSY retry, gets a NEW Wms::ExecutionPolicy built from
  # the authenticated principal. No Proc ever reaches the engine in user mode. legacy mode is unchanged.
  module EngineGateway
    MAX_ATTEMPTS = 3
    BACKOFF_SECONDS = 0.05

    def self.receipt_confirm(input, principal: nil) = execute("RECEIPT_CONFIRM", input, principal: principal)

    # One engine call. `principal` is the authenticated actor (user mode); legacy mode ignores it. Evidence-backed
    # codes get the stored-evidence source (ADR-DEV-011) and, in user mode, the policy's approver re-check.
    def self.execute(code, input, principal: nil)
      business_day = BusinessDay.current
      with_busy_retry do
        policy = authorize_for(principal, action_for(code, input))
        begin
          BusinessEngine::Executor.call(code, input, authorize: policy, business_day: business_day,
                                        **approval_for(policy), **evidence_for(code))
        rescue BusinessEngine::Error => e
          policy.record_denied!(e) if policy.respond_to?(:record_denied!) && !Busy.busy?(e)
          raise
        end
      end
    end

    # CHECK_DISPOSE is granted per disposition; only MISSING exists in the role table (an unknown value is refused).
    def self.action_for(code, input)
      return code unless code == "CHECK_DISPOSE"

      # A string key and a symbol key with the same name could differ between this check and the engine's
      # stringify_keys (last wins). Refuse such input instead of guessing.
      raise BusinessEngine::Error, "FIELDS" if input.is_a?(Hash) && input.key?("disposition") && input.key?(:disposition)

      disposition = input.is_a?(Hash) ? (input["disposition"] || input[:disposition]) : nil
      "CHECK_DISPOSE:#{disposition}"
    end

    def self.evidence_for(code)
      %w[SHORTAGE_COUNT CHECK_DISPOSE].include?(code) ? { evidence: BusinessEngine::CountEvidenceStore.source } : {}
    end

    def self.auth_mode = Rails.configuration.x.wms.auth_mode

    # legacy: the existing lambda. user: a fresh policy object; a missing principal is a programming error.
    def self.authorize_for(principal, action)
      return AccessPolicy.authorizer if auth_mode == "legacy"
      raise BusinessEngine::Error, "DENIED" unless principal.is_a?(Principal)

      ExecutionPolicy.new(principal: principal, action: action, channel: principal.channel)
    end

    def self.approval_for(policy)
      policy.respond_to?(:verify_approval!) ? { approval: policy.method(:verify_approval!) } : {}
    end

    def self.with_busy_retry
      attempts = 0
      begin
        attempts += 1
        yield
      rescue StandardError => e
        raise unless Busy.busy?(e) && attempts < MAX_ATTEMPTS

        sleep(BACKOFF_SECONDS * attempts)
        retry
      end
    end
  end
end
