module Wms
  # 도착 제안 입력의 정규화 (ADR-DEV-025). 데이터베이스를 읽지 않는다. 규칙과 코드는 엔진 Documents#normalize 와 같고,
  # 예정행이 null 인 줄만 추가로 거절한다. 결과는 키 순서와 수량 표기가 고정되어 그대로 저장하고 비교할 수 있다.
  module ArrivalInput
    VERSION = 1
    FIELDS = %w[warehouse_id owner_id doc_no dock_location_id lines].freeze
    LINE_FIELDS = %w[inbound_line_id actual_product_id lot_id arrived_base_qty].freeze
    MAX_ID = 10**18 - 1
    DOC_NO = /\A[A-Za-z0-9_-]{1,40}\z/
    QUANTITY = /\A\d{1,12}(\.\d{1,3})?\z/

    class << self
      def normalize(input)
        refuse!("FIELDS") unless input.is_a?(Hash) && input.keys.sort == FIELDS.sort
        refuse!("DOC_NO") unless input["doc_no"].is_a?(String) && DOC_NO.match?(input["doc_no"])
        lines = input["lines"]
        refuse!("LINES") unless lines.is_a?(Array) && lines.size.between?(1, 100)
        { "warehouse_id" => id!(input["warehouse_id"]), "owner_id" => id!(input["owner_id"]), "doc_no" => input["doc_no"],
          "dock_location_id" => id!(input["dock_location_id"]), "lines" => lines.each_with_index.map { |line, i| line(line, i + 1) } }
      end

      private

      def line(raw, no)
        refuse!("LINE_FIELDS", no) unless raw.is_a?(Hash) && raw.keys.sort == LINE_FIELDS.sort
        refuse!("PLAN_REQUIRED", no) if raw["inbound_line_id"].nil?
        { "inbound_line_id" => id!(raw["inbound_line_id"], no), "actual_product_id" => id!(raw["actual_product_id"], no),
          "lot_id" => raw["lot_id"].nil? ? nil : id!(raw["lot_id"], no), "arrived_base_qty" => quantity!(raw["arrived_base_qty"], no) }
      end

      def id!(value, no = nil)
        refuse!("ID", no) unless value.is_a?(Integer) && value.between?(1, MAX_ID)
        value
      end

      # 정수나 십진 문자열만 받는다 (Float 는 PRECISION). 30, "30", "30.000" 은 모두 "30.000" 이 된다.
      def quantity!(value, no)
        refuse!("PRECISION", no) unless (value.is_a?(Integer) || value.is_a?(String)) && QUANTITY.match?(value.to_s)
        refuse!("QTY", no) unless BigDecimal(value.to_s).positive?
        Qty.text(value)
      end

      def refuse!(code, no = nil) = raise(ProposalError.new(code, line_no: no))
    end
  end
end
