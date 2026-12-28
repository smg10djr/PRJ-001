require "bigdecimal"
require "yaml"

module Wms
  # 온톨로지 지도(YAML)와 요청(주문서)을 읽어 SELECT 하나를 만들어 실행하는 조회 전용 프로그램 (ONT-02, ONT-04, ONT-06).
  # - 테이블과 컬럼 이름은 지도에서만 가져온다. 요청의 이름은 지도에서 찾는 데만 쓰고 값은 모두 바인딩한다.
  # - 볼 수 있는 창고·화주(scope)는 요청이 아니라 호출하는 쪽이 정한다.
  # - DB 연결을 모른다. 만든 SQL(값 자리는 ?1, ?2)과 값 목록을 블록에 넘기고 줄 목록을 받는다.
  #
  # 지도 문법
  # - 화살표:   여러 건 → 한 건. JOIN한다.
  # - 딸린것:   화살표의 반대 방향(한 건 → 여러 건). JOIN하지 않고 있음/없음 확인과 모은수량에만 써서 줄이 늘지 않는다.
  # - 모은수량: 딸린 기록의 수량 합계. 없으면 0이다.
  # - 남은수량: 첫 수량에서 나머지 수량을 뺀 값.
  # - 한국날짜: UTC로 저장한 시각을 한국 날짜로 바꿔 비교한다.
  # - 하나이상: 조건 중 하나만 맞아도 된다.
  # - 늘적용:   그 개념을 찾을 때 요청과 상관없이 늘 붙는 조건.
  # - 범위이름: 접근 범위를 나누는 기준. 적지 않으면 창고와 화주다. 모든 개념의 범위가 이 이름을 다 가져야 한다 (ONT-07).
  # - 필수:     그 화살표의 번호, 코드, 이름 중 하나를 조건으로 적어야 한다.
  class OntologyQuery
    # 요청을 처리할 수 없을 때. 메시지를 읽고 요청을 고칠 수 있게 쓸 수 있는 이름을 함께 알려 준다.
    class Refused < StandardError; end

    Result = Struct.new(:rows, :more, :sql)
    KEYS = %w[찾을것 조건 보여줄것 묶기 집계 결과조건 정렬 개수].freeze
    SCOPE_NAMES = %w[창고 화주].freeze
    LISTS = %w[조건 보여줄것 묶기 집계 결과조건 정렬].freeze
    COMPARE = { "같음" => "=", "다름" => "<>", "큼" => ">", "이상" => ">=", "작음" => "<", "이하" => "<=" }.freeze
    CHILDREN = { "있음" => "EXISTS", "없음" => "NOT EXISTS" }.freeze
    EMPTY = { "비어있음" => "IS NULL", "있음" => "IS NOT NULL" }.freeze
    DEFAULT_LIMIT = 20
    MAX_LIMIT = 100

    attr_reader :concepts

    # max: 한 번에 돌려줄 최대 줄 수. postgres: PostgreSQL이면 true (날짜 함수가 다르다).
    def initialize(path, max: MAX_LIMIT, postgres: false, &execute)
      map = YAML.safe_load_file(path)
      @concepts = map.fetch("개념")
      @scope_names = map.fetch("범위이름", SCOPE_NAMES)
      @max = max
      @postgres = postgres
      @execute = execute
    end

    # scope: 볼 수 있는 범위의 목록. 값의 순서는 지도의 범위이름과 같다. 예: [[창고 번호, 화주 번호], ...]
    def run(request, scope:)
      raise Refused, "볼 수 있는 창고·화주가 없습니다." if scope.empty?

      raise Refused, "요청은 항목과 값으로 적어야 합니다." unless request.is_a?(Hash)

      refuse_unknown("요청 항목", request.keys, KEYS)
      (LISTS & request.keys).each { |key| raise Refused, "#{key}은(는) 목록으로 적어야 합니다." unless request[key].is_a?(Array) }
      request = request.reject { |_, value| value == [] } # 빈 목록은 적지 않은 것과 같다
      @root = request["찾을것"]
      starts = concepts.select { |_, concept| concept["범위"] }.keys
      refuse_unknown("찾을것", [@root], starts)
      @joins = {}
      @binds = []
      @children = 0

      asked = request.fetch("조건", [])
      require_condition(asked)
      where = [scope_sql(scope), *conditions(concepts[@root].fetch("늘적용", [])), *conditions(asked)]
      columns, group = request["집계"] ? summary(request) : list(request)
      having = result_conditions(request.fetch("결과조건", []), columns)
      order = order_sql(request["정렬"], columns, group)
      limit = limit_of(request)

      sql = +"SELECT #{columns.map { |name, expr| "#{expr} AS \"#{name}\"" }.join(', ')}\n" \
             "FROM #{concepts[@root]['테이블']} t0\n"
      @joins.each_value { |join| sql << join[:sql] << "\n" }
      sql << "WHERE #{where.join("\n  AND ")}\n"
      sql << "GROUP BY #{group.join(', ')}\n" if group&.any?
      sql << "HAVING #{having.join(' AND ')}\n" if having.any?
      sql << "ORDER BY #{order.join(', ')}\n" if order.any?
      sql << "LIMIT #{limit + 1}"
      rows = @execute.call(sql, @binds)
      rows = rows.map { |row| columns.keys.zip(row).to_h { |name, value| [name, quantity?(name) ? decimal(value) : value] } }
      Result.new(rows.first(limit), rows.size > limit, sql)
    end

    private

    def refuse_unknown(label, names, allowed)
      unknown = names - allowed
      raise Refused, "#{label}에 쓸 수 없는 이름: #{unknown.join(', ')}. 쓸 수 있는 이름: #{allowed.join(', ')}" unless unknown.empty?
    end

    # 필수 조건은 모두 맞아야 하는 자리에 있어야 한다. "하나이상" 안에 적은 것은 세지 않는다.
    def require_condition(items)
      arrow = concepts[@root]["필수"] or return
      names = %w[번호 코드 이름].map { |name| "#{arrow}.#{name}" }
      found = items.any? do |item|
        next false unless item.is_a?(Array) && names.include?(item[0])

        item[1] == "같음" || (item[1] == "포함" && item[2].to_s.gsub(/[[:space:]]/, "").length >= 2)
      end
      raise Refused, "#{@root}은(는) #{names.join(', ')} 중 하나를 같음이나 포함(두 글자 이상) 조건으로 적어야 합니다." unless found
    end

    # 값은 번호가 붙은 자리(?1, ?2)에 넣는다. 같은 식이 SELECT와 WHERE에 함께 나와도 순서가 어긋나지 않는다.
    def bind(value)
      @binds << value
      "?#{@binds.size}"
    end

    def scope_sql(scope)
      columns = scope_columns([])
      allowed = scope.map do |values|
        usable = values.size == columns.size && values.all? { |value| value.is_a?(Integer) || (value.is_a?(String) && !value.strip.empty?) }
        raise ArgumentError, "범위 값이 지도의 범위이름(#{@scope_names.join(', ')})과 맞지 않습니다." unless usable

        "(#{columns.zip(values).map { |column, value| "#{column}=#{bind(value)}" }.join(' AND ')})"
      end
      "(#{allowed.join(' OR ')})"
    end

    # 범위가 화살표 이름이면 그 개념의 범위를 쓴다. 컬럼 앞에 화살표를 붙이면(도착문서.warehouse_id) 그 화살표 건너편의 컬럼이다.
    def scope_columns(arrows)
      range = concepts[follow(arrows).last]["범위"]
      return scope_columns([*arrows, range]) if range.is_a?(String)

      range.fetch_values(*@scope_names).map do |path|
        *more, column = path.split(".")
        "#{follow([*arrows, *more]).first}.#{column}"
      end
    end

    # 화살표를 차례로 따라간다. 같은 길은 한 번만 JOIN한다. [테이블 별칭, 도착한 개념]을 돌려준다.
    def follow(arrows)
      arrows.each_with_index.reduce(["t0", @root]) do |(table, name), (arrow, index)|
        available = concepts[name].fetch("화살표", {})
        refuse_unknown("#{name}의 화살표", [arrow], available.keys)
        target = available[arrow]["대상"]
        join = @joins[arrows[0..index]] ||= begin
          to = "t#{@joins.size + 1}"
          { table: to, sql: "LEFT JOIN #{concepts[target]['테이블']} #{to} " \
                            "ON #{to}.#{concepts[target]['번호']}=#{table}.#{available[arrow]['연결']}" }
        end
        [join[:table], target]
      end
    end

    # "묶인재고.상품.이름" -> { sql:, quantity:, codes: }
    def field(path)
      *arrows, name = path.to_s.split(".")
      table, concept = follow(arrows)
      column_of(table, concept, name, arrows.last || @root)
    end

    def column_of(table, concept_name, name, label = concept_name)
      concept = concepts[concept_name]
      values = concept.fetch("값", {})
      refuse_unknown(label, [name], ["번호", *values.keys, *quantity_names(concept)])
      return { sql: Array(concept["번호"]).map { |column| "#{table}.#{column}" }.join("||'-'||") } if name == "번호"
      return { sql: "ROUND(#{quantity_sql(table, concept_name, name)},3)", quantity: true } if quantity_names(concept).include?(name)

      column = values[name]
      return { sql: korean_date("#{table}.#{column['한국날짜']}") } if column.is_a?(Hash)

      { sql: "#{table}.#{column}", codes: concept.dig("코드", name) }
    end

    def korean_date(column) = @postgres ? "CAST(#{column} AT TIME ZONE 'Asia/Seoul' AS date)" : "date(#{column},'+9 hours')"

    def quantity_names(concept) = %w[수량 모은수량 남은수량].flat_map { |kind| concept.fetch(kind, {}).keys }

    def quantity_sql(table, concept_name, name)
      concept = concepts[concept_name]
      if (column = concept.dig("수량", name))
        "#{table}.#{column}"
      elsif (parts = concept.dig("남은수량", name))
        "(#{parts.map { |part| quantity_sql(table, concept_name, part) }.join(' - ')})"
      else
        gathered = concept["모은수량"][name]
        children(table, concept_name, gathered["딸린것"], gathered.fetch("조건", [])) do |child, target|
          "COALESCE((SELECT SUM(#{quantity_sql(child, target, gathered['수량'])})"
        end + "),0)"
      end
    end

    # 딸린 기록을 읽는 하위 조회. 길이 여러 단계면(도착, 확정) 하위 조회 안에서만 잇는다. 마지막 기록이 한 번씩만 나온다.
    def children(table, concept_name, path, items)
      from = where = child = nil
      target = concept_name
      Array(path).each do |name|
        available = concepts[target].fetch("딸린것", {})
        refuse_unknown("#{target}의 딸린것", [name], available.keys)
        parent = child || table
        child = "c#{@children += 1}"
        link = "#{child}.#{available[name]['연결']}=#{parent}.#{concepts[target]['번호']}"
        target = available[name]["대상"]
        source = "#{concepts[target]['테이블']} #{child}"
        from ? from << " JOIN #{source} ON #{link}" : (from, where = +source, [link])
      end
      where += conditions(items, child, target)
      "#{yield(child, target)} FROM #{from} WHERE #{where.join(' AND ')}"
    end

    # table을 주면 딸린 기록 한 건의 조건이다. 그때는 그 기록의 값만 쓰고 화살표를 따라가지 않는다.
    def conditions(items, table = nil, concept_name = @root)
      raise Refused, "조건은 목록으로 적어야 합니다." unless items.is_a?(Array)

      items.flat_map do |item|
        next [any_of(item, table, concept_name)] if item.is_a?(Hash)

        terms = concepts[concept_name].fetch("용어", {})
        # 용어 하나만 든 목록 ["보류중"]도 용어로 읽는다. AI가 조건과 같은 모양으로 적는 일이 많다 (ONT-05).
        item = item[0] if item.is_a?(Array) && item.size == 1 && terms.key?(item[0])
        next [condition(item, table, concept_name)] if item.is_a?(Array)

        refuse_unknown("#{concept_name}의 용어", [item], terms.keys)
        conditions(terms[item], table, concept_name)
      end
    end

    def any_of(item, table, concept_name)
      refuse_unknown("조건 묶음", item.keys, ["하나이상"])
      parts = conditions(item["하나이상"], table, concept_name)
      raise Refused, "하나이상에는 조건을 적어야 합니다." if parts.empty?

      "(#{parts.join(' OR ')})"
    end

    def condition(item, table, concept_name)
      path, operator, value = item
      if CHILDREN.key?(operator) && concepts[concept_name].fetch("딸린것", {}).key?(path)
        return children(table || "t0", concept_name, path, value || []) { "#{CHILDREN[operator]} (SELECT 1" } + ")"
      end

      refuse_unknown("비교 방법", [operator], [*COMPARE.keys, "포함", *EMPTY.keys])
      target = table ? column_of(table, concept_name, path) : field(path)
      return "#{target[:sql]} #{EMPTY[operator]}" if EMPTY.key?(operator)
      return "#{target[:sql]} LIKE #{bind("%#{value.to_s.gsub(/[\\%_]/) { |char| "\\#{char}" }}%")} ESCAPE '\\'" if operator == "포함"

      raise Refused, "#{path}에는 글자나 숫자 하나만 비교할 수 있습니다." unless value.is_a?(String) || value.is_a?(Numeric)
      raise Refused, "#{path}은(는) 숫자와 비교해야 합니다." if target[:quantity] && !value.is_a?(Numeric)

      refuse_unknown("#{path}의 코드", [value], target[:codes].keys) if target[:codes]
      "#{target[:sql]} #{COMPARE[operator]} #{bind(value)}"
    end

    # 목록: 한 건이 한 줄이다. 같은 줄이 합쳐져 보이지 않게 번호를 늘 함께 보여 준다.
    def list(request)
      raise Refused, "묶기와 결과조건은 집계와 함께 씁니다." if request["묶기"] || request["결과조건"]
      raise Refused, "보여줄것이나 집계 중 하나를 적어야 합니다." if Array(request["보여줄것"]).empty?

      columns = ["번호", *request["보여줄것"]].uniq.to_h { |path| [path, field(path)] }
      columns = add_unit(columns) if columns.any? { |_, column| column[:quantity] }
      [columns.transform_values { |column| column[:sql] }, nil]
    end

    def summary(request)
      raise Refused, "집계에는 보여줄것 대신 묶기를 씁니다." if request["보여줄것"]

      sums = quantity_names(concepts[@root]).to_h { |name| ["합계 #{name}", name] }
      refuse_unknown("#{@root}의 집계", request["집계"], ["건수", *sums.keys])
      totals = request["집계"].to_h { |name| [name, name == "건수" ? "COUNT(*)" : "ROUND(SUM(#{quantity_sql('t0', @root, sums[name])}),3)"] }
      groups = Array(request["묶기"]).to_h { |path| [path, field(path)] }
      groups = add_unit(groups) if (request["집계"] & sums.keys).any?
      groups = groups.transform_values { |column| column[:sql] }
      [groups.merge(totals), groups.values]
    end

    # 단위가 다른 수량을 더하거나 비교하지 않도록 수량에는 늘 단위를 붙인다.
    def add_unit(columns)
      path = concepts[@root]["단위"]
      { path => field(path) }.merge(columns)
    end

    def result_conditions(items, columns)
      items.map do |item|
        raise Refused, "결과조건은 [이름, 비교, 값]의 목록으로 적어야 합니다." unless item.is_a?(Array)

        name, operator, value = item
        refuse_unknown("결과조건", [name], columns.keys.select { |column| column == "건수" || column.start_with?("합계 ") })
        refuse_unknown("비교 방법", [operator], COMPARE.keys)
        raise Refused, "결과조건은 숫자와 비교해야 합니다." unless value.is_a?(Numeric)

        "#{columns[name]} #{COMPARE[operator]} #{bind(value)}"
      end
    end

    # 요청한 정렬 뒤에 나머지 기준을 붙여 같은 요청이 늘 같은 순서로 나오게 한다.
    def order_sql(order, columns, group)
      rest = group || Array(concepts[@root]["번호"]).map { |column| "t0.#{column}" }
      return rest unless order

      name, direction = order
      refuse_unknown("정렬", [name], columns.keys)
      refuse_unknown("정렬 방향", [direction], %w[오름 내림])
      ["#{columns[name]} #{direction == '내림' ? 'DESC' : 'ASC'}", *rest]
    end

    def limit_of(request)
      limit = request.fetch("개수", DEFAULT_LIMIT)
      raise Refused, "개수는 1부터 #{@max}까지입니다." unless limit.is_a?(Integer) && limit.between?(1, @max)

      limit
    end

    def quantity?(name)
      return true if name.start_with?("합계 ")

      concepts.any? { |_, concept| quantity_names(concept).include?(name.split(".").last) }
    end

    def decimal(value) = value && BigDecimal(value.to_s).round(3)
  end
end
