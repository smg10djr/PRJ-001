module BusinessEngine
  # ADR-DEV-014 D9. The object that arrives in the `authorize:` slot is a per-request policy. The engine knows
  # neither role names nor identity authorities. resource is :command (COMMAND_RECEIPT) or :document (BE_DOC_REQUEST).
  module ExecutionPolicy
    HOOKS = %i[call begin_attempt! authorize_replay! record_replay! record_success!].freeze

    # Called once at the entry of Executor.call. A bare lambda becomes Legacy; anything else must be a full policy.
    def self.wrap(authorize)
      return authorize if HOOKS.all? { |m| authorize.respond_to?(m) }
      raise Error, "POLICY" unless authorize.is_a?(Proc)
      Legacy.new(authorize)
    end

    # Existing lambda tests and legacy (shared token) mode only. No extra checks and no audit.
    class Legacy
      def initialize(fn) = @fn = fn
      def call(code, scope) = @fn.call(code, scope)
      def begin_attempt!(_code, _resource, _scopes) = nil
      def authorize_replay!(_resource, _row, _scopes) = nil
      def record_replay!(_resource, _row) = nil
      def record_success!(_resource, _row, _scopes) = nil
      def legacy? = true
    end
  end
end
