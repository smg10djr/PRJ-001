module Wms
  # 실사 증빙(count evidence)의 등록(register) / 승인(approve) / 취소(cancel) 트랜잭션 담당 모듈.
  # CountEvidenceStore 를 호출하고, 같은 트랜잭션 안에서 감사 행을 기록한다.
  # 사용한 권한(grant)은 고정되어 함께 기록된다 (D8).
  #
  # D19: 모든 메서드는 `guarded` 를 거친다. `guarded` 는 한 요청의 단일 경계이다.
  # 권한/의무 거절은 트랜잭션 안에서 Denied 를 발생시켜 (아무것도 저장되지 않게 하고),
  # 트랜잭션이 끝난 뒤에야 `guarded` 가 새 트랜잭션에서 DENIED 행 하나를 기록하고 원래 오류를 다시 발생시킨다.
  # 거절 행에는 롤백된 증빙 번호나 명령 번호가 나타나지 않으며, 실제 창고/화주가 아닌 쌍도 기록되지 않는다.
  # 이 기록이 실패하면 원래의 거절은 유지되고 알람이 발생한다 (Wms::Ops).
  # 업무 실패와 시스템 장애는 운영 로그로 가며 DENIED 행이 되지 않는다 (D18).
  module EvidenceService
    # 취소 사유 코드 형식: 대문자로 시작하고 대문자/숫자/밑줄만, 최대 40자.
    REASON = /\A[A-Z][A-Z0-9_]{0,39}\z/

    # 권한/의무 거절 하나를 트랜잭션 밖으로 운반하는 예외. `original` 은 호출자가 최종적으로 받는 오류이다.
    #   reason:      감사 행에 기록할 거절 사유 코드
    #   pair:        [창고ID, 화주ID] (알 수 없으면 nil)
    #   evidence_id: 관련 증빙 id (없으면 nil)
    class Denied < StandardError
      attr_reader :reason, :pair, :evidence_id, :original

      def initialize(reason, original, pair: nil, evidence_id: nil)
        super(reason)
        @reason = reason
        @original = original
        @pair = pair
        @evidence_id = evidence_id
      end
    end

    class << self
      # 실사 증빙을 등록하고 evidence_id 를 반환한다.
      # purpose:    용도 (SHORTAGE_COUNT 또는 MISSING)
      # issuer, source_ref: 증빙의 출처 식별 쌍. 같은 쌍으로 다시 등록하면 기존 증빙을 돌려준다 (멱등).
      # counted_qty: 실사 수량 / hold_id, check_id: 용도에 따른 대상 참조
      def register(principal, purpose:, issuer:, source_ref:, counted_qty:, hold_id: nil, check_id: nil)
        guarded(principal, "EVIDENCE_REGISTER") do
          # store 는 "5" 를 5 로 변환해 주지만 아래의 범위 검사는 Integer 만 읽는다.
          # 그 외 값은 먼저 거부하여, 잘못된 타입의 id 가 쌍 검사를 건너뛰고 출처 조회까지 도달하지 못하게 한다.
          raise BusinessEngine::Error, "ID" unless [hold_id, check_id].compact.all?(Integer)

          # store 가 출처를 살펴보기 전에 실제 범위로 권한을 먼저 판정한다.
          # 그래서 권한이 없는 호출자는 (issuer, source_ref) 가 이미 존재하는지, 어느 쌍에 속하는지 알 수 없다.
          pair = scope_of(purpose, hold_id, check_id)
          allowed = pair ? Grants.open_for(principal.user_id, *pair, "EVIDENCE_REGISTER").any? : Grants.any_open?(principal.user_id, "EVIDENCE_REGISTER")
          raise denied("NO_GRANT", pair: pair) unless allowed

          # 이미 등록된 출처라면 감사 행을 중복으로 남기지 않기 위해 사전 존재 여부를 기억한다.
          existed = Sql.value("SELECT evidence_id FROM count_evidence WHERE issuer=? AND source_ref=?", issuer, source_ref)
          id = BusinessEngine::CountEvidenceStore.register(purpose: purpose, issuer: issuer, source_ref: source_ref,
                 counted_qty: counted_qty, counted_by: principal.user_id, hold_id: hold_id, check_id: check_id)
          row = BusinessEngine::CountEvidenceStore.fetch(id)
          grant = pick_grant!(principal, row, "EVIDENCE_REGISTER")
          audit!("REGISTERED", principal, grant, row) unless existed
          id
        end
      end

      # 증빙을 승인하고 evidence_id 를 반환한다. 등록자 본인의 승인은 SELF_APPROVAL 로 거절한다.
      def approve(principal, evidence_id)
        guarded(principal, "EVIDENCE_APPROVE") do
          row = BusinessEngine::CountEvidenceStore.fetch(evidence_id)
          raise BusinessEngine::Error, "EVIDENCE_REQUIRED" unless row
          grant = pick_grant!(principal, row, "EVIDENCE_APPROVE")
          raise denied("SELF_APPROVAL", ServiceError.new("SELF_APPROVAL"), row: row) if row[:counted_by] == principal.user_id

          # 권한 판정은 위에서 이미 끝났으므로 store 에는 항상 true 를 돌려주는 permission 람다를 전달한다.
          BusinessEngine::CountEvidenceStore.approve(evidence_id, approver_id: principal.user_id,
            grant_id: grant[:grant_id], permission: ->(_action, _actor, _scope) { true })
          audit!("APPROVAL_COMMITTED", principal, grant, row)
          evidence_id
        end
      end

      # 증빙을 취소하고 evidence_id 를 반환한다. reason 은 REASON 형식의 코드여야 한다 (ServiceError "REASON").
      def cancel(principal, evidence_id, reason:)
        raise ServiceError, "REASON" unless reason.is_a?(String) && REASON.match?(reason)

        guarded(principal, "EVIDENCE_CANCEL") do
          row = BusinessEngine::CountEvidenceStore.fetch(evidence_id)
          raise BusinessEngine::Error, "EVIDENCE_REQUIRED" unless row
          grant = pick_grant!(principal, row, "EVIDENCE_CANCEL")
          BusinessEngine::CountEvidenceStore.cancel(evidence_id, actor_id: principal.user_id,
            permission: ->(_action, _actor, _scope) { true })
          audit!("CANCELLED", principal, grant, row, reason: reason)
          evidence_id
        end
      end

      private

      # 서비스 요청의 단일 기록 경계.
      # 블록을 트랜잭션으로 실행하고, 결과에 따라 거절 행 / 업무 거절 로그 / 시스템 장애 로그를 기록한다.
      def guarded(principal, action)
        # 엔진(E2)과 마찬가지로, 다른 곳의 트랜잭션 안에서는 거절 행이 그 트랜잭션과 함께 롤백되고
        # "트랜잭션이 끝난 뒤" 라는 기록 시점이 존재하지 않으므로 OUTER_TRANSACTION 으로 거부한다.
        raise BusinessEngine::Error, "OUTER_TRANSACTION" if ActiveRecord::Base.connection.transaction_open?

        trace = SecureRandom.uuid
        refusal = nil
        begin
          return ActiveRecord::Base.transaction { yield }
        rescue Denied => e
          refusal = e # 여기서는 트랜잭션이 이미 롤백된 상태이다
        rescue BusinessEngine::Error, ServiceError => e
          ErrorMapper.system_code?(e.message) ? Ops.system_fault(trace: trace, action: action, error: e) : Ops.business_rejection(trace: trace, action: action, code: e.message)
          raise
        rescue StandardError => e
          Ops.system_fault(trace: trace, action: action, error: e)
          raise
        end
        # 거절이었다면 트랜잭션 밖에서 DENIED 행을 기록하고 호출자에게는 원래 오류를 전달한다.
        record_refusal(principal, action, refusal, trace)
        raise refusal.original
      end

      # 거절을 새 트랜잭션에서 DENIED 감사 행으로 기록한다. 기록이 실패하면 알람만 남기고 원래 거절은 유지된다.
      def record_refusal(principal, action, refusal, trace)
        # 실제로 존재하는 창고/화주 쌍일 때만 기록한다 (존재하지 않는 값으로 인한 외래키 오류 방지).
        pair = refusal.pair if refusal.pair && Sql.value("SELECT 1 FROM warehouse WHERE warehouse_id=?", refusal.pair[0]) &&
                               Sql.value("SELECT 1 FROM party WHERE party_id=?", refusal.pair[1])
        # 롤백되어 사라졌을 수 있는 증빙 번호는 실제로 남아 있을 때만 기록한다.
        ids = refusal.evidence_id && Sql.value("SELECT 1 FROM count_evidence WHERE evidence_id=?", refusal.evidence_id) ? { evidence_id: refusal.evidence_id } : {}
        ActiveRecord::Base.transaction do
          Audit.write!(kind: "DENIED", action_code: action, decision: "DENY", reason_code: refusal.reason,
                       actor_id: principal.user_id, warehouse_id: pair&.first, owner_id: pair&.last,
                       channel: principal.channel, **ids)
        end
      rescue StandardError => e
        Ops.alarm("DENIED_AUDIT_WRITE_FAILED", trace: trace, error_class: e.class.name)
      end

      # Denied 예외를 만든다. original 의 기본값은 엔진의 DENIED 오류이다.
      # pair 가 없으면 증빙 행(row)의 창고/화주 쌍을 사용한다.
      def denied(reason, original = BusinessEngine::Error.new("DENIED"), pair: nil, row: nil)
        Denied.new(reason, original, pair: pair || (row && [row[:warehouse_id], row[:owner_id]]), evidence_id: row&.dig(:evidence_id))
      end

      # 등록 요청이 건드리게 될 창고/화주 쌍을, 아무것도 등록하지 않고 hold 또는 check 에서 읽어 온다.
      # 판단할 수 없으면 nil (그러면 store 가 자체 업무 오류로 응답한다).
      def scope_of(purpose, hold_id, check_id)
        row = case purpose
              when "SHORTAGE_COUNT"
                Sql.one("SELECT s.warehouse_id, s.owner_id FROM stock_hold h JOIN stock_slice s ON s.slice_id=h.slice_id WHERE h.hold_id=?", hold_id) if hold_id.is_a?(Integer)
              when "MISSING"
                Sql.one("SELECT k.warehouse_id, k.owner_id FROM outbound_check c JOIN stock_commitment k ON k.commitment_id=c.commitment_id WHERE c.check_id=?", check_id) if check_id.is_a?(Integer)
              end
        row && [row[:warehouse_id], row[:owner_id]]
      end

      # 증빙의 창고/화주 쌍에서 행위자가 가진 해당 동작의 유효 권한 중 하나를 고른다.
      # 여러 역할이 해당되면 grant_id 가 가장 작은 것을 고른다. 없으면 NO_GRANT 로 거절한다.
      def pick_grant!(principal, row, action)
        grant = Grants.open_for(principal.user_id, row[:warehouse_id], row[:owner_id], action).first
        raise denied("NO_GRANT", row: row) unless grant

        grant
      end

      # 증빙 작업의 감사 행을 기록한다. 사용한 권한(grant_id)과 증빙 id 를 함께 남긴다.
      def audit!(kind, principal, grant, row, reason: "OK")
        Audit.write!(kind: kind, action_code: kind == "APPROVAL_COMMITTED" ? "EVIDENCE_APPROVE" : action_for(kind),
                     actor_id: principal.user_id, checked_user_id: principal.user_id, grant_id: grant[:grant_id],
                     warehouse_id: row[:warehouse_id], owner_id: row[:owner_id], evidence_id: row[:evidence_id],
                     reason_code: reason, channel: principal.channel)
      end

      # 감사 종류(kind)에 대응하는 동작 코드를 반환한다.
      def action_for(kind) = { "REGISTERED" => "EVIDENCE_REGISTER", "CANCELLED" => "EVIDENCE_CANCEL" }.fetch(kind)
    end
  end
end
