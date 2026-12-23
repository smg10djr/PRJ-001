module Wms
  # 제안 입력의 정규화 (ADR-DEV-025). 데이터베이스를 읽지 않는다. 규칙과 코드는 엔진(Documents#normalize, ReceiptDocument#run)과
  # 같고, 도착의 예정행이 null 인 줄만 추가로 거절한다. 결과는 키 순서와 수량 표기가 고정되어 그대로 저장하고 비교할 수 있다.
  module ProposalInput
    VERSION = 1
    MAX_ID = 10**18 - 1
    MAX_PORTION = 10**10 - 1
    DOC_NO = /\A[A-Za-z0-9_-]{1,40}\z/
    SOURCE_ID = /\A[A-Za-z0-9_-]{1,100}\z/
    QUANTITY = /\A\d{1,12}(\.\d{1,3})?\z/
    UNIT = "source_unit" # 원문에 적힌 단위. 발행 때 기준단위와 비교만 하고 저장하지 않는다 (Proposals, PreviewSupport#check_units!)
    NO_UNIT = "no_unit" # 원문에 단위가 없다고 보낸(null) 줄의 번호. 그런 줄이 있을 때만 저장하며 엔진에는 넘기지 않는다
    PAIR = { "warehouse_id" => :id, "owner_id" => :id }.freeze

    # 동작 => 머리 필드, 생략할 수 있는 머리 필드, 줄 필드 (작업서 8절). 값은 아래 검사 메서드의 이름이다.
    FORMS = {
      "INBOUND_REGISTER" => { head: PAIR.merge("doc_no" => :doc_no), optional: { "source_party_id" => :id, "effective_date" => :date },
                              line: { "product_id" => :id, "plan_base_qty" => :quantity } },
      "ARRIVAL_REGISTER" => { head: PAIR.merge("doc_no" => :doc_no, "dock_location_id" => :id), optional: {},
                              line: { "inbound_line_id" => :plan, "actual_product_id" => :id, "lot_id" => :id_or_nil, "arrived_base_qty" => :quantity } },
      "INSPECTION_REGISTER" => { head: PAIR, optional: {},
                                 line: { "arrival_line_id" => :id, "portion_no" => :portion, "pass_qty" => :zero_quantity, "fail_qty" => :zero_quantity } },
      "RECEIPT_CONFIRM" => { head: { "source_id" => :source_id, "effective_date" => :date }, optional: {},
                             line: { "arrival_line_id" => :id, "inspection_id" => :id, "confirmed_qty" => :quantity } }
    }.freeze

    class << self
      def fields(action) = FORMS.fetch(action).then { |form| [*form[:head].keys, *form[:optional].keys, "lines"] }
      def line_fields(action) = [*FORMS.fetch(action)[:line].keys, UNIT]

      # 줄마다 원문 단위. 보내지 않았거나 원문에 없으면 nil. normalize 가 받아들인 입력에만 쓴다.
      def units(input) = input["lines"].each_with_index.map { |line, i| unit(line[UNIT], i + 1) }

      def normalize(action, input)
        form = FORMS.fetch(action)
        refuse!("FIELDS") unless input.is_a?(Hash) && (input.keys - fields(action)).empty? && ([*form[:head].keys, "lines"] - input.keys).empty?
        head = form[:head].merge(form[:optional]).each_with_object({}) do |(name, check), out|
          next if form[:optional].key?(name) && input[name].nil? # 엔진은 없는 키로 받는다

          out[name] = send(check, input[name], nil)
        end
        lines = input["lines"]
        refuse!("LINES") unless lines.is_a?(Array) && lines.size.between?(1, 100)
        head.merge("lines" => lines.each_with_index.map { |raw, i| line(form[:line], raw, i + 1) })
      end

      # 저장할 입력. source_unit 을 아예 보내지 않은 줄은 넣지 않는다: MCP 도구는 이 항목을 꼭 보낸다.
      def with_missing_units(data, input)
        missing = input["lines"].each_with_index.filter_map { |line, i| i + 1 if line.key?(UNIT) && line[UNIT].nil? }
        missing.empty? ? data : data.merge(NO_UNIT => missing)
      end

      private

      def line(checks, raw, no)
        refuse!("LINE_FIELDS", no) unless raw.is_a?(Hash) && (raw.keys - [UNIT]).sort == checks.keys.sort
        row = checks.to_h { |name, check| [name, send(check, raw[name], no)] }
        refuse!("QTY", no) if row.key?("pass_qty") && (row["pass_qty"].to_d + row["fail_qty"].to_d).zero?
        row
      end

      def id(value, no)
        refuse!("ID", no) unless value.is_a?(Integer) && value.between?(1, MAX_ID)
        value
      end

      def id_or_nil(value, no) = value.nil? ? nil : id(value, no)
      def plan(value, no) = value.nil? ? refuse!("PLAN_REQUIRED", no) : id(value, no)

      def portion(value, no)
        refuse!("RANGE", no) if id(value, no) > MAX_PORTION
        value
      end

      def unit(value, no)
        return if value.nil?

        refuse!("UNIT", no) unless value.is_a?(String) && value.valid_encoding? && value.strip.length.between?(1, 20)
        value
      end

      def doc_no(value, _no) = text(value, DOC_NO, "DOC_NO")
      def source_id(value, _no) = text(value, SOURCE_ID, "KEY")

      def text(value, pattern, code)
        refuse!(code) unless value.is_a?(String) && pattern.match?(value)
        value
      end

      def date(value, _no)
        text(value, /\A\d{4}-\d\d-\d\d\z/, "DATE")
        Date.iso8601(value)
        value
      rescue Date::Error
        refuse!("DATE")
      end

      def quantity(value, no)
        refuse!("QTY", no) unless zero_quantity(value, no).to_d.positive?
        Qty.text(value)
      end

      # 정수나 십진 문자열만 받는다 (Float 는 PRECISION). 30, "30", "30.000" 은 모두 "30.000" 이 된다.
      def zero_quantity(value, no)
        refuse!("PRECISION", no) unless (value.is_a?(Integer) || value.is_a?(String)) && QUANTITY.match?(value.to_s)
        Qty.text(value)
      end

      def refuse!(code, no = nil) = raise(ProposalError.new(code, line_no: no))
    end
  end
end
