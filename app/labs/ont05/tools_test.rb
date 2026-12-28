require "minitest/autorun"
require_relative "ontology_tools"

# ONT-05 온톨로지 도구. AI를 부르지 않는다. 실행: app/prj001에서 ruby -Eutf-8:utf-8 -rbundler/setup ../labs/ont05/tools_test.rb
class Ont05ToolsTest < Minitest::Test
  def setup
    @tools = {}
    OntologyTools.build(->(name, _description, _properties = {}, _required = [], &call) { @tools[name] = call })
  end

  # V01: AI에게 주는 지도에 테이블과 컬럼 이름이 없다.
  def test_V01_map_hides_the_schema
    text = @tools["wms_map"].call({})
    concepts = YAML.safe_load_file(OntologyTools::MAP)["개념"]
    assert_empty concepts.keys.reject { |name| text.include?("## #{name}") }
    refute_match(/[a-z]+_[a-z]+/, text)
  end

  # V02: 영문 인수와 기호 이름의 해시가 지도 요청으로 바뀌고, 수량은 글자로 정확히 나온다.
  def test_V02_query
    found = @tools["wms_query"].call({ find: "부족", conditions: [{ "하나이상": [["미해결수량", "큼", 0], ["조사중", "같음", 1]] }], show: ["미해결수량"] })
    assert_equal %w[0 20 50], found[:rows].map { |row| row["미해결수량"] }.sort
    refute found.key?(:note)
  end

  # V03: 빈 결과를 0으로 읽지 않게 알리고, 범위는 인수로 바꿀 수 없다.
  def test_V03_empty_and_scope
    other = @tools["wms_query"].call({ find: "재고", conditions: [["소유자.이름", "같음", "오뚜기"]], totals: ["합계 현재고"] })
    assert_empty other[:rows]
    assert_equal OntologyTools::EMPTY, other[:note]
    assert_raises(KeyError) { @tools["wms_query"].call({ find: "재고", scope: [[1, 20]], totals: ["건수"] }) }
    assert_raises(OntologyQuery::Refused) { @tools["wms_query"].call({ find: "유통기한", totals: ["건수"] }) }
  end
end
