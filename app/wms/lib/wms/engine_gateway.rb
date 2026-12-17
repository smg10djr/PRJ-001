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

    # P09-02: one fixed entry per document command. The command name is never taken from a request.
    def self.inbound_register(input, principal: nil) = execute("INBOUND_REGISTER", input, principal: principal)
    def self.arrival_register(input, principal: nil) = execute("ARRIVAL_REGISTER", input, principal: principal)
    def self.inspection_register(input, principal: nil) = execute("INSPECTION_REGISTER", input, principal: principal)
    def self.custody_return(input, principal: nil) = execute("CUSTODY_RETURN", input, principal: principal)

    # One engine call. `principal` is the authenticated actor (user mode); legacy mode ignores it. Evidence-backed
    # codes get the stored-evidence source (ADR-DEV-011) and, in user mode, the policy's approver re-check.
    def self.execute(code, input, principal: nil)
      business_day = BusinessDay.current
      trace = SecureRandom.uuid # ties the first attempt and its BUSY retries; each attempt has its own attempt_id (D18)
      attempts = 0
      begin
        with_busy_retry(trace: trace, action: code) do
          attempts += 1
          policy = authorize_for(principal, action_for(code, input))
          policy.trace_id = trace if policy.respond_to?(:trace_id=)
          begin
            plan_required!(code, input, policy)
            BusinessEngine::Executor.call(code, input, authorize: policy, business_day: business_day,
                                          **approval_for(policy), **evidence_for(code))
          rescue BusinessEngine::Error => e
            begin
              classify!(policy, e, trace, code)
            rescue StandardError
              nil # recording is best effort here: the caller must still get the first refusal
            end
            raise e
          end
        end
      rescue StandardError => e
        # A BusinessEngine::Error was already classified per attempt. An unknown reference the engine looked up
        # (RecordNotFound, answered 404 by ErrorMapper) is the caller's input, a business answer. Everything else
        # (BUSY exhausted, database or storage faults) is an ops fault and alarm, never a DENIED row (D18).
        if e.is_a?(BusinessEngine::Error) && !Busy.busy?(e)
          nil
        elsif e.is_a?(ActiveRecord::RecordNotFound)
          Ops.business_rejection(trace: trace, action: code, code: "NOT_FOUND")
        elsif ErrorMapper.document_conflict?(e)
          Ops.business_rejection(trace: trace, action: code, code: "DOCUMENT_CONFLICT") # a known business uniqueness rule
        else
          Ops.system_fault(trace: trace, action: code, error: e, attempts: attempts)
        end
        raise
      end
    end

    # P09-02 (proposal in the API contract): an arrival line must name its inbound plan line. The engine itself
    # accepts a null link (unplanned arrival); that approval procedure is out of scope, so the API refuses it before
    # the engine runs. Only for a caller the policy already lets through, so a refused caller still gets the
    # engine's DENIED. Malformed shapes are left to the engine's own validation.
    def self.plan_required!(code, input, policy)
      return unless code == "ARRIVAL_REGISTER" && input.is_a?(Hash)

      data = input.stringify_keys
      lines = data["lines"]
      return unless lines.is_a?(Array) && lines.any? { |l| l.is_a?(Hash) && l.stringify_keys.key?("inbound_line_id") && l.stringify_keys["inbound_line_id"].nil? }
      return unless data["warehouse_id"].is_a?(Integer) && data["owner_id"].is_a?(Integer)
      return unless policy.call(code, { warehouse_id: data["warehouse_id"], owner_id: data["owner_id"] }) == true

      raise BusinessEngine::Error, "PLAN_REQUIRED"
    end

    # The single recording boundary of one attempt, after the engine transaction ended. A permission or duty
    # refusal becomes one DENIED row; a business failure goes to the business log; BUSY is retried and not recorded.
    def self.classify!(policy, error, trace, code)
      return if Busy.busy?(error)

      if policy.respond_to?(:denied?) && policy.denied? && ExecutionPolicy::DENIAL_ERRORS.include?(error.message)
        policy.record_denied!(error)
      elsif ErrorMapper.system_code?(error.message)
        Ops.system_fault(trace: trace, action: code, error: error)
      else
        Ops.business_rejection(trace: trace, action: code, code: error.message)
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
      unless principal.is_a?(Principal)
        Ops.system_fault(trace: nil, action: action, error: ArgumentError.new("no principal")) # a caller bug, not a refusal
        raise BusinessEngine::Error, "DENIED"
      end

      ExecutionPolicy.new(principal: principal, action: action, channel: principal.channel)
    end

    def self.approval_for(policy)
      policy.respond_to?(:verify_approval!) ? { approval: policy.method(:verify_approval!) } : {}
    end

    def self.with_busy_retry(trace: nil, action: nil)
      attempts = 0
      begin
        attempts += 1
        yield
      rescue StandardError => e
        raise unless Busy.busy?(e) && attempts < MAX_ATTEMPTS

        Rails.logger.warn("[wms] BUSY retry trace=#{trace} action=#{Ops.safe(action)} attempt=#{attempts}")
        sleep(BACKOFF_SECONDS * attempts)
        retry
      end
    end
  end
end
