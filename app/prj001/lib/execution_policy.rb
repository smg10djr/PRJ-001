module BusinessEngine
  # ADR-DEV-014 D9. `authorize:` 자리로 들어오는 객체는 요청마다 만든 정책(policy)이다.
  # 엔진은 역할 이름도 신원 기관도 모른다. resource 는 :command(COMMAND_RECEIPT) 또는 :document(BE_DOC_REQUEST).
  module ExecutionPolicy
    # 정책 객체가 반드시 가져야 하는 훅 5개.
    HOOKS = %i[call begin_attempt! authorize_replay! record_replay! record_success!].freeze

    # Executor.call 진입 때 한 번 부른다. 훅을 모두 가진 객체는 그대로 쓰고, 단순 람다는 Legacy 로 감싸며, 그 외는 POLICY 오류다.
    def self.wrap(authorize)
      return authorize if HOOKS.all? { |m| authorize.respond_to?(m) }
      raise Error, "POLICY" unless authorize.is_a?(Proc)
      Legacy.new(authorize)
    end

    # 기존 람다 시험과 legacy(공용 토큰) 모드 전용. 추가 검사도 감사 기록도 하지 않는다.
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
