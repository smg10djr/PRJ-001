module Wms
  # 제안할 수 있는 업무의 고정 목록 (작업서 8절). 요청은 경로로만 고르며 이름을 보낼 수 없다 (E1).
  # preview: 검토값 모듈 / gateway: 확정 때 부르는 EngineGateway 메서드 / resource: 엔진 정책 훅의 결과 종류
  # table, key: 결과 행의 표와 기본키 / column: llm_proposal 에서 결과를 가리키는 열
  ProposalKind = Struct.new(:action, :preview, :gateway, :resource, :table, :key, :column)

  class ProposalKind
    def self.fetch(action) = ALL.fetch(action)
    def self.actions = ALL.keys

    # 제안의 요청키로 이미 만들어진 결과의 번호. 없으면 nil.
    def result_id(request_key) = Sql.value("SELECT #{key} FROM #{table} WHERE source_system='WMS' AND request_key=?", request_key)

    # 확정된 제안의 엔진 결과.
    def result(row) = row[column] && JSON.parse(Sql.value("SELECT result_data FROM #{table} WHERE #{key}=?", row[column]))

    DOCUMENT = [:document, "be_doc_request", "request_id", :doc_request_id].freeze
    ALL = [
      new("INBOUND_REGISTER", InboundPreview, :inbound_register, *DOCUMENT),
      new("ARRIVAL_REGISTER", ArrivalPreview, :arrival_register, *DOCUMENT),
      new("INSPECTION_REGISTER", InspectionPreview, :inspection_register, *DOCUMENT),
      new("RECEIPT_CONFIRM", ReceiptPreview, :receipt_confirm, :command, "command_receipt", "command_id", :command_id)
    ].to_h { |kind| [kind.action, kind.freeze] }.freeze
  end
end
