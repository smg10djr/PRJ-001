module Wms
  # ONT-06: 업무 용어 지도(config/ontology.yml)로 WMS를 조회한다. 읽기만 하며 SELECT 하나를 실행한다.
  # 볼 수 있는 창고·화주는 사용자의 재고 조회(STOCK_READ) 권한에서 매번 새로 읽는다. 요청으로는 정할 수 없다.
  module Ontology
    MAP = Rails.root.join("config", "ontology.yml").to_s.freeze
    QUERY_BYTES = 3000 # 주소에 담기는 길이. 한글은 주소에서 세 배로 늘어난다.
    # MCP 인수 이름에는 한글을 쓸 수 없어 영문으로 받고 지도의 요청 항목으로 바꾼다.
    KEYS = { "find" => "찾을것", "conditions" => "조건", "show" => "보여줄것", "group_by" => "묶기", "totals" => "집계",
             "having" => "결과조건", "order" => "정렬", "limit" => "개수" }.freeze
    EMPTY = "볼 수 있는 창고와 화주에서 조건에 맞는 기록이 없습니다. 수량이 0이라는 뜻이 아니며, 이름이 틀렸거나 볼 수 없는 자료일 수 있습니다.".freeze
    # PostgreSQL에서 글자와 숫자처럼 종류가 다른 값을 비교했을 때. SQLite는 맞는 줄이 없다고 답한다.
    WRONG_TYPE = %w[PG::InvalidTextRepresentation PG::UndefinedFunction PG::InvalidDatetimeFormat PG::DatetimeFieldOverflow PG::NumericValueOutOfRange].freeze

    Refused = OntologyQuery::Refused

    module_function

    # 사용자가 볼 수 있는 [창고 번호, 화주 번호]와 이름. 비어 있으면 호출하는 쪽이 거절한다.
    def scope(user_id) = MasterQuery.pairs(user_id)

    # text: 요청 한 건의 JSON. pairs: scope(user_id)의 결과.
    def call(text, pairs:, limit:)
      ReadRefusal.ensure_no_outer_transaction!
      request = parse(text)
      request["개수"] ||= limit
      result = program(limit).run(request, scope: pairs.map { |pair| pair.values_at(:warehouse_id, :owner_id) })
      concept = concepts.fetch(request["찾을것"])
      { scope: pairs.map { |pair| { warehouse: pair[:warehouse_code], owner: pair[:owner_name] } },
        rows: result.rows.map { |row| row.transform_values { |value| value.is_a?(BigDecimal) ? Qty.text(value) : value } },
        more: result.more, notes: [(EMPTY if result.rows.empty?), concept["알림"]].compact, view_path: concept["화면"] }
    rescue ActiveRecord::StatementInvalid => e
      raise unless WRONG_TYPE.include?(e.cause.class.name)

      raise Refused, "비교하는 값의 종류가 맞지 않습니다. 번호는 숫자로, 날짜는 \"2026-12-15\"처럼 적으세요."
    end

    # AI에게 보여 주는 지도. 테이블, 컬럼, 연결 정보는 넣지 않는다.
    def describe
      concepts.map do |name, concept|
        lines = ["## #{name}#{' (find로 쓸 수 없음)' unless concept['범위']}", concept["뜻"]]
        lines << "같은말: #{concept['같은말'].join(', ')}" if concept["같은말"]
        lines << "꼭 필요한 조건: #{concept['필수']}.번호, #{concept['필수']}.코드, #{concept['필수']}.이름 중 하나" if concept["필수"]
        values = concept.fetch("값", {}).keys.map { |key| (codes = concept.dig("코드", key)) ? "#{key}(#{codes.map { |code, label| "#{code}=#{label}" }.join(', ')})" : key }
        lines << "값: #{values.join(', ')}" if values.any?
        quantities = concept.fetch("수량", {}).keys + concept.fetch("모은수량", {}).keys
        quantities += concept.fetch("남은수량", {}).map { |key, parts| "#{key}(=#{parts.join(' - ')})" }
        lines << "수량: #{quantities.join(', ')}" if quantities.any?
        lines << "용어: #{concept['용어'].map { |key, terms| "#{key}=#{JSON.generate(terms)}" }.join(', ')}" if concept["용어"]
        %w[화살표 딸린것].each { |kind| lines << "#{kind}: #{concept[kind].map { |key, link| "#{key}→#{link['대상']}" }.join(', ')}" if concept[kind] }
        lines.join("\n")
      end.join("\n\n")
    end

    def concepts = program(1).concepts

    # 값은 연결의 quote로 안전하게 바꿔 넣는다. 지도에서 만든 SQL에는 요청의 값이 없으므로 자리 표시(?1)만 바뀐다.
    def program(max)
      postgres = Sql.conn.adapter_name == "PostgreSQL"
      OntologyQuery.new(MAP, max: max, postgres: postgres) do |sql, binds|
        Sql.conn.select_rows(sql.gsub(/\?(\d+)/) { Sql.conn.quote(binds[Regexp.last_match(1).to_i - 1]) })
      end
    end
    private_class_method :program

    def parse(text)
      raise Refused, "요청이 너무 깁니다. 조건과 보여줄 값을 줄이세요." if text.bytesize > QUERY_BYTES

      body = JSON.parse(text)
      raise Refused, "요청은 항목과 값으로 적어야 합니다." unless body.is_a?(Hash)

      unknown = body.keys - KEYS.keys
      raise Refused, "쓸 수 없는 항목: #{unknown.join(', ')}. 쓸 수 있는 항목: #{KEYS.keys.join(', ')}" if unknown.any?

      body.transform_keys(KEYS)
    rescue JSON::ParserError
      raise Refused, "요청을 읽을 수 없습니다."
    end
    private_class_method :parse
  end
end
