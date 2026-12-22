module Wms
  # 제안 확정 전용 정책 (ADR-DEV-025 A6). 엔진 트랜잭션 안의 훅에서 제안을 다시 읽어 비교하고 소비하므로, 업무 등록과
  # 제안 완료와 감사가 함께 커밋되거나 함께 롤백된다. 권한과 감사는 상위 정책을 그대로 쓴다.
  # 시도마다 새로 만들며 (E6), 유일성 충돌 뒤 엔진이 begin_attempt! 를 다시 부르면 상태를 처음부터 다시 정한다.
  class ProposalExecutionPolicy < ExecutionPolicy
    # 제안을 만든 뒤 바뀔 수 없는 값. 호출자가 가진 행과 저장된 행이 모두 같아야 한다.
    FIXED = %i[proposal_id instance_id proposer_id warehouse_id owner_id action_code request_key input_version input_json
               preview_json business_day created_at expires_at].freeze

    # proposal: Wms::Proposals 가 읽은 행 / business_day: 이번 실행에서 엔진에 넘기는 업무일
    def initialize(principal:, action:, proposal:, business_day:)
      super(principal: principal, action: action, channel: principal.channel)
      @proposal = proposal
      @business_day = business_day
    end

    # call 은 상위의 권한 판정 그대로다. 제안을 읽거나 바꾸지 않는다.

    def begin_attempt!(code, resource, scopes)
      super
      @stored = Proposals.read(@proposal[:proposal_id])
      broken! unless intact?(code, scopes)
      @kind = ProposalKind.fetch(code)
      broken! unless @kind.resource == resource
      @result_id = @kind.result_id(@stored[:request_key])
      if @stored[:status] == "CONFIRMED" # 재현 후보. 새 업무가 생기지 않으므로 만료와 서버 실행을 묻지 않는다.
        broken! unless @result_id && @result_id == @stored[@kind.column]
        return
      end

      broken! if @stored[:status] == "PENDING" && @result_id
      status, = Proposals.effective(@stored)
      refuse_proposal!("PROPOSAL_#{status}") unless status == "PENDING"
      current = @kind.preview.build(JSON.parse(@stored[:input_json]), @business_day)
      refuse_proposal!("PROPOSAL_CHANGED") unless current == JSON.parse(@stored[:preview_json])
    end

    def authorize_replay!(resource, row, scopes)
      super
      broken! unless @stored[:status] == "CONFIRMED" && @stored[@kind.column] == row.id
    end

    # 제안을 정확히 1건 소비한 뒤에만 성공 감사를 남긴다. 어느 쪽이 실패해도 엔진 트랜잭션 전체가 롤백된다.
    def record_success!(resource, row, scopes)
      now = Clock.now_ms
      refuse_proposal!("PROPOSAL_EXPIRED") if now >= @stored[:expires_at]
      changed = Sql.run(<<~SQL, now, @principal.user_id, row.id, @stored[:proposal_id], @principal.user_id, @stored[:request_key], LlmPropose.instance_id, now)
        UPDATE llm_proposal SET status='CONFIRMED', processed_at=MAX(?,created_at), processed_by=?, #{@kind.column}=?
         WHERE proposal_id=? AND status='PENDING' AND proposer_id=? AND request_key=? AND instance_id=? AND expires_at>?
      SQL
      broken! unless changed == 1
      super
    end

    private

    def intact?(code, scopes)
      @stored && @stored.slice(*FIXED) == @proposal.slice(*FIXED) && @stored[:proposer_id] == @principal.user_id &&
        @stored[:action_code] == code && scopes.map { |s| pair_of(s) }.uniq == [@stored.values_at(:warehouse_id, :owner_id)]
    end

    def refuse_proposal!(code) = raise(ProposalError, code)
    def broken! = refuse_proposal!("PROPOSAL_BROKEN")
  end
end
