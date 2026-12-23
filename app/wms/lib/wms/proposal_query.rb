module Wms
  # LLM-02 화면이 읽는 제안 목록과 상세. 쓰지 않는다. 요청키와 저장 입력 원문은 결과에 넣지 않는다.
  module ProposalQuery
    LIMIT = 50
    # 본인 제안만, 대기 먼저, 최신순 (SQL-01, SQL-02).
    LIST = <<~SQL.freeze
      SELECT proposal_id, instance_id, warehouse_id, owner_id, action_code, input_json, preview_json, status, reason_code, created_at, expires_at
        FROM llm_proposal WHERE proposer_id=?
       ORDER BY CASE status WHEN 'PENDING' THEN 0 ELSE 1 END, created_at DESC, proposal_id
       LIMIT ?
    SQL

    class << self
      # 현재 권한이 없는 창고·화주의 제안은 문서와 줄 수를 비운다 (permitted: false).
      def list(user_id, now: Clock.now_ms)
        rows = Sql.all(LIST, user_id, LIMIT)
        open = rows.map { |r| need(r) }.uniq.to_h { |n| [n, Grants.open_for(user_id, *n).any?] }
        rows.map do |row|
          status, reason = Proposals.effective(row, now)
          input = open[need(row)] ? JSON.parse(row[:input_json]) : nil
          { proposal_id: row[:proposal_id], status: status, reason: reason, action: row[:action_code], created_at: row[:created_at],
            expires_at: row[:expires_at], permitted: !input.nil?, warehouse_id: input && row[:warehouse_id], owner_id: input && row[:owner_id],
            doc_no: input && doc_no(input, row), line_count: input && input["lines"].size }
        end
      end

      # row: Proposals.find 이 권한까지 확인한 행. 확정할 수 있는 제안과 기준 변경으로 끝난 제안은 지금 값과 비교해 보인다.
      # 확정 때의 판정은 엔진 트랜잭션에서 다시 하므로 여기서의 비교는 안내일 뿐이다.
      def detail(row, now: Clock.now_ms)
        status, reason = Proposals.effective(row, now)
        input = JSON.parse(row[:input_json])
        preview = JSON.parse(row[:preview_json])
        view = ProposalKind.fetch(row[:action_code]).preview
        compare = status == "PENDING" || reason == "BASIS_CHANGED"
        changes = compare ? view.changes(preview, view.build(input, BusinessDay.current)) : []
        blocked = status == "PENDING" && changes.empty? ? blocker(view, input, preview) : nil
        confirmable = status == "PENDING" && changes.empty? && blocked.nil?
        rechecks = confirmable ? view.rechecks(input, preview) : {}
        { proposal_id: row[:proposal_id], status: status, reason: reason, action: row[:action_code], channel: row[:proposal_channel],
          created_at: row[:created_at], expires_at: row[:expires_at], processed_at: row[:processed_at], doc_no: doc_no(input, row),
          warehouse_id: row[:warehouse_id], warehouse_code: Sql.value("SELECT warehouse_code FROM warehouse WHERE warehouse_id=?", row[:warehouse_id]),
          owner_id: row[:owner_id], owner_name: Sql.value("SELECT name FROM party WHERE party_id=?", row[:owner_id]),
          preview: preview, changes: changes, blocked: blocked, confirmable: confirmable,
          rechecks: rechecks, recheck_code: Proposals.recheck_code(rechecks), result: result_of(row) }
      end

      private

      def need(row) = row.values_at(:warehouse_id, :owner_id, :action_code)
      # 입고 확정은 문서 번호 대신 전표 번호를 쓴다. 검수에는 번호가 없어 검수한 도착 문서로 구분한다.
      def doc_no(input, row)
        return input["doc_no"] || input["source_id"] unless row[:action_code] == "INSPECTION_REGISTER"

        first, *more = JSON.parse(row[:preview_json])["arrivals"].map { |a| a["doc_no"] }.uniq
        more.empty? ? first : "#{first} 외 #{more.size}건"
      end

      # 값은 그대로인데 지금 확정하면 거절될 사유 코드 (업무일 마감, 문서 번호 중복). 발행 때와 같은 검사다.
      def blocker(view, input, preview)
        view.validate!(input, preview)
        nil
      rescue ProposalError => e
        ErrorMapper.call(e).code
      end

      # 확정이 만든 문서나 전표의 번호. 다른 상태에는 없다. 도착에는 도착 문서만 있다.
      def result_of(row)
        ProposalKind.fetch(row[:action_code]).result(row)&.slice("inbound_id", "arrival_id", "receipt_id", "line_ids", "lines", "business_day")
      end
    end
  end
end
