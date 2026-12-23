module Wms
  # LLM 제안의 발행, 조회, 확정, 취소 (ADR-DEV-025). llm_proposal 을 쓰는 곳은 이 모듈과 ProposalExecutionPolicy 뿐이다.
  # 제안은 업무 표를 바꾸지 않는다. 업무 등록은 confirm 이 게이트웨이로 부르는 엔진 명령 한 번이다.
  #
  # 유효 상태: PENDING 행이라도 만료 시각이 지났으면 EXPIRED, 다른 서버 실행이 만든 것이면 CANCELLED 로 본다 (A7).
  # 청소 작업은 없고 다음 쓰기 때 행에 반영한다.
  module Proposals
    TTL_MS = 30 * 60 * 1000
    LIMIT = 20
    SUBMISSION_ID = /\A[A-Za-z0-9_-]{1,100}\z/
    PROPOSAL_ID = /\Ap_\h{32}\z/
    LIVE_COUNT = "SELECT count(*) FROM llm_proposal WHERE proposer_id=? AND status='PENDING' AND instance_id=? AND expires_at>?".freeze
    ENDED = %w[PROPOSAL_CHANGED PROPOSAL_EXPIRED PROPOSAL_CANCELLED].freeze

    class << self
      # action: 경로가 정한 동작 코드 (ProposalKind). 요청에서 오지 않는다 (E1).
      # 제안 1건을 저장하고 [행, 새로 만들었는지] 를 반환한다. 같은 submission_id 와 같은 내용이면 기존 행이며
      # 만료 시각은 늘지 않는다.
      def publish(principal, action:, submission_id:, input:)
        open!
        broken!(action) unless principal.credential == "MCP" && user_mode?
        raise ProposalError, "KEY" unless submission_id.is_a?(String) && SUBMISSION_ID.match?(submission_id)
        data = ProposalInput.with_missing_units(ProposalInput.normalize(action, input), input)
        units = ProposalInput.units(input)
        pairs = pairs_of(data)
        write(principal, action, pairs) do
          raise ProposalError, "DOCUMENT_SCOPE" if pairs.size > 1

          store(principal, action, pairs.first, submission_id, data, units)
        end
      rescue BusinessEngine::Error => e
        HiddenTarget.conceal(e, action, data, principal)
        raise
      end

      # 본인 제안만 조회한다. 타인의 것은 없는 것과 같다 (404).
      def find(principal, id)
        row = own_row!(principal, id)
        authorized(principal, row[:action_code], [pair(row)], &:call)
        row
      end

      # 저장된 입력으로 엔진을 한 번 실행한다. 권한, 상태, 검토값, 소비는 모두 ProposalExecutionPolicy 가 엔진
      # 트랜잭션 안에서 판정한다. 끝난 제안이면 롤백 뒤에 별도로 그 상태를 남긴다.
      # rechecked: 사람이 확인란을 선택한 화면의 경고 (recheck_code). 지금 경고와 다르거나 없으면 엔진을 부르지 않는다.
      def confirm(principal, id, rechecked: nil)
        row = own_row!(principal, id)
        require_recheck!(principal, row, rechecked)
        EngineGateway.public_send(ProposalKind.fetch(row[:action_code]).gateway, engine_input(row), principal: principal, proposal: row)
      rescue ProposalError => e
        record_end(row, e.message) if ENDED.include?(e.message)
        raise
      end

      # 화면이 보여 준 경고의 지문. 화면을 연 뒤 새 경고가 생기면 달라진다. 기존 도착은 사유만 넣는다: 도착이 늘었으면
      # 확정이 PROPOSAL_CHANGED 로 거절된다.
      def recheck_code(rechecks)
        Digest::SHA256.hexdigest(JSON.generate(rechecks.map { |reason, facts| reason == :prior_arrival ? [reason] : [reason, facts] }))
      end

      # 엔진을 부르지 않는 조건부 갱신이다. 같은 취소를 다시 보내면 기존 결과를 돌려준다.
      def cancel(principal, id)
        row = own_row!(principal, id)
        broken!(row[:action_code]) unless principal.credential == "SESSION" && user_mode?
        status, reason = write(principal, row[:action_code], [pair(row)]) do
          at = Clock.now_ms
          settle(row[:proposer_id], at)
          Sql.run("UPDATE llm_proposal SET status='CANCELLED', reason_code='USER_CANCEL', processed_at=MAX(?,created_at), processed_by=proposer_id " \
                  "WHERE proposal_id=? AND proposer_id=? AND status='PENDING'", at, row[:proposal_id], principal.user_id)
          effective(read(row[:proposal_id]), at)
        end
        raise ProposalError, "PROPOSAL_#{status}" unless status == "CANCELLED" && reason == "USER_CANCEL"
      end

      # [상태, 사유]. 저장된 행과 서버 시각만으로 계산하고 쓰지 않는다.
      def effective(row, now = Clock.now_ms)
        return row.values_at(:status, :reason_code) unless row[:status] == "PENDING"
        return %w[EXPIRED TTL] if now >= row[:expires_at]
        return %w[CANCELLED INSTANCE_ENDED] unless row[:instance_id] == LlmPropose.instance_id

        ["PENDING", nil]
      end

      # 확정을 기다리는 본인 제안 수 (권한과 기준 변경은 보지 않는다). 발행 상한과 화면 메뉴가 같은 값을 쓴다.
      def live_count(user_id, now = Clock.now_ms) = Sql.value(LIVE_COUNT, user_id, LlmPropose.instance_id, now).to_i

      # 엔진에 넘기는 입력. 저장된 업무 내용에 서버가 발급한 요청키를 더한 것이 전부다.
      def engine_input(row) = JSON.parse(row[:input_json]).except(ProposalInput::NO_UNIT).merge("request_key" => row[:request_key])

      def read(id) = Sql.one("SELECT * FROM llm_proposal WHERE proposal_id=?", id)

      private

      def open! = LlmPropose.enabled? || raise(ActiveRecord::RecordNotFound)
      def user_mode? = EngineGateway.auth_mode == "user"

      # 호출 코드의 버그다. 외부에는 고정 코드로 500 을 응답한다.
      def broken!(action)
        Ops.system_fault(trace: nil, action: action, error: ArgumentError.new("proposal context"))
        raise ProposalError, "PROPOSAL_BROKEN"
      end

      def own_row!(principal, id)
        open!
        row = Sql.one("SELECT * FROM llm_proposal WHERE proposal_id=? AND proposer_id=?", id, principal.user_id) if PROPOSAL_ID.match?(id.to_s)
        row || raise(ActiveRecord::RecordNotFound)
      end

      def pair(row) = row.values_at(:warehouse_id, :owner_id)

      # 서버가 옳은지 판단할 수 없는 제안(PreviewSupport#rechecks)은 사람의 확인을 한 번 더 받는다. 엔진 트랜잭션 밖의 안내이며
      # 업무 규칙이 아니다: 이 확인과 엔진 트랜잭션 사이의 짧은 틈에 끼어든 등록은 놓칠 수 있다. 끝난 제안은 묻지 않는다.
      # 그 사이 같은 제안이 확정됐으면 자기가 만든 등록을 기존 등록으로 볼 수 있어, 멈추기 전에 상태를 다시 읽는다.
      def require_recheck!(principal, row, rechecked)
        action = row[:action_code]
        return unless effective(row).first == "PENDING"

        rechecks = ProposalKind.fetch(action).preview.rechecks(*row.values_at(:input_json, :preview_json).map { |json| JSON.parse(json) })
        return if rechecks.empty? || rechecked == recheck_code(rechecks)
        return unless ActiveRecord::Base.uncached { effective(read(row[:proposal_id])) }.first == "PENDING"

        authorized(principal, action, [pair(row)], &:call)
        Ops.business_rejection(trace: nil, action: action, code: "RECHECK_REQUIRED")
        raise ProposalError, "RECHECK_REQUIRED"
      end

      # 제안이 속한 [창고, 화주]. 입고 확정 입력에는 창고·화주가 없으므로 엔진처럼 도착행에서 읽는다. 둘 이상이면
      # 권한을 모두 확인한 뒤 거절한다.
      def pairs_of(data)
        return [data.values_at("warehouse_id", "owner_id")] if data.key?("warehouse_id")

        ids = data["lines"].map { |line| line["arrival_line_id"] }
        found = Sql.all("SELECT l.arrival_line_id, a.warehouse_id, l.owner_id FROM arrival_line l JOIN arrival a ON a.arrival_id=l.arrival_id " \
                        "WHERE l.arrival_line_id IN (?)", ids.uniq).index_by { |row| row[:arrival_line_id] }
        missing = ids.index { |id| !found.key?(id) }
        if missing
          Ops.business_rejection(trace: nil, action: "RECEIPT_CONFIRM", code: "NOT_FOUND")
          raise ProposalError.new("NOT_FOUND", line_no: missing + 1)
        end

        found.values.map { |row| pair(row) }.uniq
      end

      # 현재 권한을 확인하고 블록을 실행한다. 거절이면 트랜잭션이 끝난 뒤 기존 규칙대로 DENIED 감사 1건을 남긴다.
      def authorized(principal, action, pairs)
        policy = ExecutionPolicy.new(principal: principal, action: action, channel: principal.channel)
        yield(lambda do
          pairs.each { |warehouse, owner| policy.call(action, { warehouse_id: warehouse, owner_id: owner }) == true || raise(BusinessEngine::Error, "DENIED") }
        end)
      rescue BusinessEngine::Error => e
        policy.record_denied!(e)
        raise
      end

      # 제안 표만 쓰는 트랜잭션. 권한도 그 안에서 재시도마다 다시 확인한다. SQLite 는 BEGIN IMMEDIATE 이므로 안의 조회와 쓰기
      # 사이에 다른 연결이 끼어들지 못한다. uncached: 요청 안의 쿼리 캐시가 갱신 전 값을 돌려주지 않게 한다.
      def write(principal, action, pairs)
        trace = SecureRandom.uuid
        raise BusinessEngine::Error, "OUTER_TRANSACTION" if Sql.conn.transaction_open?

        EngineGateway.with_busy_retry(trace: trace, action: action) do
          ActiveRecord::Base.uncached do
            authorized(principal, action, pairs) do |check|
              ActiveRecord::Base.transaction do
                check.call
                yield
              end
            end
          end
        end
      rescue StandardError => e
        report(e, trace, action)
        raise
      end

      # 게이트웨이와 같은 구분 (D18): 업무 거절은 정보, BUSY 소진과 장애는 오류. 권한 거절은 감사 행이 대신한다.
      def report(error, trace, action)
        business = error.is_a?(BusinessEngine::Error) && !Busy.busy?(error) && !ErrorMapper.system_code?(error.message)
        return Ops.system_fault(trace: trace, action: action, error: error) unless business

        Ops.business_rejection(trace: trace, action: action, code: error.message) unless error.message == "DENIED"
      end

      def store(principal, action, pair, submission_id, data, units)
        json = JSON.generate(data)
        kind = ProposalKind.fetch(action)
        old = Sql.one("SELECT * FROM llm_proposal WHERE proposer_id=? AND submission_id=?", principal.user_id, submission_id)
        if old
          same = old.values_at(:action_code, :input_version, :input_json) == [action, ProposalInput::VERSION, json]
          raise ProposalError, "REQUEST_CONFLICT" unless same

          kind.preview.check_units!(units, JSON.parse(old[:preview_json])) # 단위는 저장하지 않아 위 비교에 없다
          return [old, false]
        end
        now = Clock.now_ms
        settle(principal.user_id, now)
        raise ProposalError, "PROPOSAL_LIMIT" if live_count(principal.user_id, now) >= LIMIT

        day = BusinessDay.current!
        preview = kind.preview.build(data, day)
        kind.preview.validate!(data, preview)
        kind.preview.check_units!(units, preview)
        id = "p_#{SecureRandom.hex(16)}"
        Sql.insert("llm_proposal", proposal_id: id, instance_id: LlmPropose.instance_id, proposer_id: principal.user_id,
                                   warehouse_id: pair[0], owner_id: pair[1], action_code: action, proposal_channel: "MCP",
                                   submission_id: submission_id, request_key: SecureRandom.uuid, input_version: ProposalInput::VERSION, input_json: json,
                                   preview_json: JSON.generate(preview), business_day: day, status: "PENDING", created_at: now, expires_at: now + TTL_MS)
        [read(id), true]
      end

      # 한 제안자의 끝난 대기 행을 표에 반영한다. 처리자가 없는 시스템 전이다.
      def settle(proposer_id, now)
        Sql.run("UPDATE llm_proposal SET status='EXPIRED', reason_code='TTL', processed_at=? WHERE proposer_id=? AND status='PENDING' AND expires_at<=?",
                now, proposer_id, now)
        Sql.run("UPDATE llm_proposal SET status='CANCELLED', reason_code='INSTANCE_ENDED', processed_at=MAX(?,created_at) " \
                "WHERE proposer_id=? AND status='PENDING' AND instance_id<>?", now, proposer_id, LlmPropose.instance_id)
      end

      # 확정이 거절되어 롤백된 뒤의 별도 트랜잭션. 기준이 바뀐 제안은 값이 우연히 되돌아와도 다시 쓸 수 없게 한다.
      # 여기서 실패해도 호출자는 원래 거절을 받아야 하며, 다음 확정은 다시 비교된다.
      def record_end(row, code)
        EngineGateway.with_busy_retry(action: row[:action_code]) do
          ActiveRecord::Base.transaction do
            now = Clock.now_ms
            settle(row[:proposer_id], now)
            next unless code == "PROPOSAL_CHANGED"

            Sql.run("UPDATE llm_proposal SET status='CANCELLED', reason_code='BASIS_CHANGED', processed_at=MAX(?,created_at) " \
                    "WHERE proposal_id=? AND status='PENDING'", now, row[:proposal_id])
          end
        end
      rescue StandardError => e
        Ops.alarm("PROPOSAL_END_WRITE_FAILED", error_class: e.class.name)
      end
    end
  end
end
