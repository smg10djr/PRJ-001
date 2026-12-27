require "bigdecimal"
require "yaml"

# ONT-02 실험: ontology.yml(지도)과 요청(주문서)을 읽어 SELECT 하나를 만들어 실행하는 조회 전용 프로그램.
# - 테이블과 컬럼 이름은 ontology.yml에서만 가져온다. 요청의 이름은 지도에서 찾는 데만 쓰고 값은 모두 바인딩한다.
# - 볼 수 있는 창고·화주(scope)는 요청이 아니라 호출하는 쪽이 정한다.
class OntologyQuery
  # 요청을 처리할 수 없을 때. 메시지를 읽고 요청을 고칠 수 있게 쓸 수 있는 이름을 함께 알려 준다.
  class Refused < StandardError; end

  Result = Struct.new(:rows, :more, :sql)
  KEYS = %w[찾을것 조건 보여줄것 묶기 집계 결과조건 정렬 개수].freeze
  COMPARE = { "같음" => "=", "다름" => "<>", "큼" => ">", "이상" => ">=", "작음" => "<", "이하" => "<=" }.freeze
  EMPTY = { "비어있음" => "IS NULL", "있음" => "IS NOT NULL" }.freeze
  DEFAULT_LIMIT = 20
  MAX_LIMIT = 100

  attr_reader :concepts

  def initialize(db, path = File.join(__dir__, "ontology.yml"))
    @db = db
    @concepts = YAML.safe_load_file(path).fetch("개념")
  end

  # scope: 볼 수 있는 [창고 번호, 화주 번호] 목록
  def run(request, scope:)
    raise Refused, "볼 수 있는 창고·화주가 없습니다." if scope.empty?

    raise Refused, "요청은 항목과 값으로 적어야 합니다." unless request.is_a?(Hash)

    refuse_unknown("요청 항목", request.keys, KEYS)
    @root = request["찾을것"]
    starts = concepts.select { |_, concept| concept["범위"] }.keys
    refuse_unknown("찾을것", [@root], starts)
    @joins = {}
    @binds = []

    where = [scope_sql(scope), *conditions(request.fetch("조건", []))]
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
    rows = @db.prepare(sql) { |statement| statement.execute(*@binds).to_a }
    rows = rows.map { |row| columns.keys.zip(row).to_h { |name, value| [name, quantity?(name) ? decimal(value) : value] } }
    Result.new(rows.first(limit), rows.size > limit, sql)
  end

  private

  def refuse_unknown(label, names, allowed)
    unknown = names - allowed
    raise Refused, "#{label}에 쓸 수 없는 이름: #{unknown.join(', ')}. 쓸 수 있는 이름: #{allowed.join(', ')}" if unknown.any?
  end

  def scope_sql(scope)
    range = concepts[@root]["범위"]
    table = "t0"
    if range.is_a?(String)
      table, target = follow([range])
      range = concepts[target]["범위"]
    end
    pairs = scope.map do |warehouse, owner|
      @binds.push(Integer(warehouse), Integer(owner))
      "(#{table}.#{range['창고']}=? AND #{table}.#{range['화주']}=?)"
    end
    "(#{pairs.join(' OR ')})"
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
    concept = concepts[concept]
    values, quantities = concept.fetch("값", {}), concept.fetch("수량", {})
    refuse_unknown(arrows.last || @root, [name], ["번호", *values.keys, *quantities.keys])
    return { sql: Array(concept["번호"]).map { |column| "#{table}.#{column}" }.join("||'-'||") } if name == "번호"
    return { sql: "ROUND(#{table}.#{quantities[name]},3)", quantity: true } if quantities.key?(name)

    { sql: "#{table}.#{values[name]}", codes: concept.dig("코드", name) }
  end

  def conditions(items)
    items.flat_map do |item|
      next [condition(*item)] if item.is_a?(Array)

      terms = concepts[@root].fetch("용어", {})
      refuse_unknown("#{@root}의 용어", [item], terms.keys)
      terms[item].map { |term| condition(*term) }
    end
  end

  def condition(path, operator = nil, value = nil)
    refuse_unknown("비교 방법", [operator], [*COMPARE.keys, "포함", *EMPTY.keys])
    target = field(path)
    return "#{target[:sql]} #{EMPTY[operator]}" if EMPTY.key?(operator)

    if operator == "포함"
      @binds << "%#{value.to_s.gsub(/[\\%_]/) { |char| "\\#{char}" }}%"
      return "#{target[:sql]} LIKE ? ESCAPE '\\'"
    end
    raise Refused, "#{path}에는 글자나 숫자 하나만 비교할 수 있습니다." unless value.is_a?(String) || value.is_a?(Numeric)
    raise Refused, "#{path}은(는) 숫자와 비교해야 합니다." if target[:quantity] && !value.is_a?(Numeric)

    refuse_unknown("#{path}의 코드", [value], target[:codes].keys) if target[:codes]
    @binds << value
    "#{target[:sql]} #{COMPARE[operator]} ?"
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

    sums = concepts[@root].fetch("수량", {}).to_h { |name, column| ["합계 #{name}", "ROUND(SUM(t0.#{column}),3)"] }
    totals = { "건수" => "COUNT(*)" }.merge(sums)
    refuse_unknown("#{@root}의 집계", request["집계"], totals.keys)
    groups = Array(request["묶기"]).to_h { |path| [path, field(path)] }
    groups = add_unit(groups) if (request["집계"] & sums.keys).any?
    groups = groups.transform_values { |column| column[:sql] }
    [groups.merge(totals.slice(*request["집계"])), groups.values]
  end

  # 단위가 다른 수량을 더하거나 비교하지 않도록 수량에는 늘 단위를 붙인다.
  def add_unit(columns)
    path = concepts[@root]["단위"]
    { path => field(path) }.merge(columns)
  end

  def result_conditions(items, columns)
    items.map do |name, operator, value|
      refuse_unknown("결과조건", [name], columns.keys.select { |column| column == "건수" || column.start_with?("합계 ") })
      refuse_unknown("비교 방법", [operator], COMPARE.keys)
      raise Refused, "결과조건은 숫자와 비교해야 합니다." unless value.is_a?(Numeric)

      @binds << value
      "#{columns[name]} #{COMPARE[operator]} ?"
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
    raise Refused, "개수는 1부터 #{MAX_LIMIT}까지입니다." unless limit.is_a?(Integer) && limit.between?(1, MAX_LIMIT)

    limit
  end

  def quantity?(name)
    return true if name.start_with?("합계 ")

    concepts.any? { |_, concept| concept.fetch("수량", {}).key?(name.split(".").last) }
  end

  def decimal(value) = value && BigDecimal(value.to_s).round(3)
end
