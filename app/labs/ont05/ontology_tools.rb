require "json"
require_relative "../ont03/demo"
require_relative "../ont02/ontology_query"

# ONT-05 B 방식. AI에게 주는 온톨로지 도구 두 개.
# 테이블과 컬럼 이름은 보여 주지 않는다. AI는 업무 용어로만 묻고, 볼 수 있는 창고·화주는 서버가 정한다.
module OntologyTools
  MAP = File.expand_path("../ont04/ontology.yml", __dir__)
  # MCP 인수 이름에는 한글을 쓸 수 없어 영문으로 받고 지도의 요청 항목으로 바꾼다.
  KEYS = { find: "찾을것", conditions: "조건", show: "보여줄것", group_by: "묶기", totals: "집계",
           having: "결과조건", order: "정렬", limit: "개수" }.freeze
  EMPTY = "볼 수 있는 범위에서 조건에 맞는 기록이 없습니다. 수량이 0이라는 뜻이 아니며, 이름이 틀렸거나 볼 수 없는 자료일 수 있습니다.".freeze
  INSTRUCTIONS = "WMS의 업무 용어 지도(온톨로지)와 조회 도구입니다. 먼저 wms_map으로 용어의 뜻과 쓸 수 있는 이름을 확인한 뒤 wms_query로 조회하세요. " \
                 "사용자가 볼 수 있는 창고와 화주는 조회할 때 자동으로 적용되니 조건에 넣지 않아도 됩니다. 지도에 없는 것은 WMS에 기록하지 않는 것이니 짐작하지 말고 없다고 답하세요.".freeze
  QUERY = <<~TEXT.freeze
    지도의 업무 용어로 WMS를 조회합니다. 한 번에 찾을 개념 하나(find)를 정합니다.
    - 이름은 화살표를 따라 점으로 잇습니다. 예: 재고에서 "상품.이름", "보관위치.종류". 모든 개념에 "번호"가 있습니다.
    - conditions: [이름, 비교, 값]의 목록. 모두 맞아야 합니다. 비교는 같음, 다름, 큼, 이상, 작음, 이하, 포함, 비어있음, 있음.
      용어는 이름만 적습니다. 예: ["보류중"]. 하나만 맞아도 되면 {"하나이상": [조건, ...]}.
      딸린것은 ["보류", "없음", ["보류중"]]처럼 있음/없음과 그 기록의 조건을 적습니다. 코드 값은 영문 코드로 적습니다. 날짜는 "2026-12-15".
    - 목록을 보려면 show, 세거나 더하려면 totals와 group_by. totals는 "건수" 또는 "합계 수량이름". 합계는 find로 정한 개념의 수량만 됩니다.
    - having: totals 결과의 조건. order: [이름, "내림"] 또는 [이름, "오름"]. limit: 기본 20, 최대 100.
    예: {"find":"재고","conditions":[["상품.이름","같음","라면"]],"group_by":["보관위치.번호"],"totals":["합계 현재고"],"order":["합계 현재고","내림"]}
  TEXT

  module_function

  def build(tool)
    query = OntologyQuery.new(Ont03Demo.open, MAP)
    list = { type: "array", items: {} }
    [
      tool.call("wms_map", "WMS 업무 용어의 뜻, 값, 수량, 관계를 보여 줍니다. 조회하기 전에 한 번 확인하세요.") { describe(query.concepts) },
      tool.call("wms_query", QUERY, { find: { type: "string" }, conditions: list, show: list, group_by: list, totals: list, having: list, order: list,
                                      limit: { type: "integer", minimum: 1, maximum: 100 } }, ["find"]) do |arguments|
        result = query.run(arguments.to_h { |key, value| [KEYS.fetch(key), plain(value)] }, scope: Ont03Demo::SCOPE)
        { rows: result.rows.map { |row| row.transform_values { |value| value.is_a?(BigDecimal) ? value.to_s("F").delete_suffix(".0") : value } },
          more: (true if result.more), note: (EMPTY if result.rows.empty?) }.compact
      end
    ]
  end

  # 지도에서 테이블, 컬럼, 연결 정보를 뺀 설명.
  def describe(concepts)
    concepts.map do |name, concept|
      lines = ["## #{name}#{' (find로 쓸 수 없음)' unless concept['범위']}", concept["뜻"]]
      lines << "같은말: #{concept['같은말'].join(', ')}" if concept["같은말"]
      values = concept.fetch("값", {}).keys.map { |key| (codes = concept.dig("코드", key)) ? "#{key}(#{codes.map { |code, text| "#{code}=#{text}" }.join(', ')})" : key }
      lines << "값: #{values.join(', ')}" if values.any?
      quantities = concept.fetch("수량", {}).keys + concept.fetch("모은수량", {}).keys
      quantities += concept.fetch("남은수량", {}).map { |key, parts| "#{key}(=#{parts.join(' - ')})" }
      lines << "수량: #{quantities.join(', ')}" if quantities.any?
      lines << "용어: #{concept['용어'].map { |key, terms| "#{key}=#{JSON.generate(terms)}" }.join(', ')}" if concept["용어"]
      %w[화살표 딸린것].each { |kind| lines << "#{kind}: #{concept[kind].map { |key, link| "#{key}→#{link['대상']}" }.join(', ')}" if concept[kind] }
      lines.join("\n")
    end.join("\n\n")
  end

  # MCP가 기호 이름으로 바꾼 해시({하나이상: ...})를 글자 이름으로 되돌린다.
  def plain(value)
    case value
    when Hash then value.to_h { |key, item| [key.to_s, plain(item)] }
    when Array then value.map { |item| plain(item) }
    else value
    end
  end
end
