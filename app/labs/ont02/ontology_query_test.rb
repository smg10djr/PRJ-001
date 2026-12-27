require "minitest/autorun"
require_relative "demo"
require_relative "ontology_query"

# ONT-02. 실행: app/prj001에서 ruby -Eutf-8:utf-8 -rbundler/setup ../labs/ont02/ontology_query_test.rb
class OntologyQueryTest < Minitest::Test
  def setup
    @db = Ont02Demo.open
    @query = OntologyQuery.new(@db)
  end

  def ask(request, scope: Ont02Demo::SCOPE) = @query.run(request, scope: scope)

  def refused(request, pattern, scope: Ont02Demo::SCOPE)
    assert_match pattern, assert_raises(OntologyQuery::Refused) { ask(request, scope: scope) }.message
  end

  YAML.safe_load_file(File.join(__dir__, "questions.yml")).each_with_index do |item, index|
    define_method(format("test_T01_%02d", index + 1)) do
      assert_equal item["기대"], ask(item["요청"], scope: item["범위"] || Ont02Demo::SCOPE).rows, item["질문"]
    end
  end

  # T02: 지도에 적은 테이블·컬럼·화살표·범위·단위·용어가 실제 스키마와 맞는다.
  def test_T02_ontology_matches_the_schema
    @query.concepts.each do |name, concept|
      columns = @db.execute("SELECT name FROM pragma_table_info(?)", [concept["테이블"]]).flatten
      arrows = concept.fetch("화살표", {}).values
      range = concept["범위"].is_a?(Hash) ? concept["범위"].values : []
      used = [*concept["번호"], *concept.fetch("값", {}).values, *concept.fetch("수량", {}).values, *arrows.map { |a| a["연결"] }, *range]
      assert_empty used - columns, name
      arrows.each { |arrow| assert_kind_of String, @query.concepts.fetch(arrow["대상"])["번호"], name }
      concept.fetch("용어", {}).each_key { |term| ask({ "찾을것" => name, "조건" => [term], "집계" => ["건수"] }) }
      next unless concept["범위"]

      sums = concept["수량"].keys.map { |quantity| "합계 #{quantity}" }
      ask({ "찾을것" => name, "집계" => sums })
    end
  end

  # T03: 범위 밖 화주의 재고는 어떤 요청으로도 나오지 않는다.
  def test_T03_scope
    assert_empty ask({ "찾을것" => "재고", "조건" => [["소유자.이름", "같음", "오뚜기"]], "보여줄것" => ["현재고"] }).rows
    assert_empty ask({ "찾을것" => "보류", "조건" => [["보류수량", "같음", 7]], "보여줄것" => ["보류수량"] }).rows
    assert_equal [{ "번호" => 5, "묶인재고.상품.단위" => "BOX", "보류수량" => 7 }],
                 ask({ "찾을것" => "보류", "보여줄것" => ["보류수량"] }, scope: [[1, 20]]).rows
    refused({ "찾을것" => "재고", "범위" => [[1, 20]], "집계" => ["건수"] }, /요청 항목/)
    refused({ "찾을것" => "화주", "보여줄것" => ["이름"] }, /찾을것/)
    refused({ "찾을것" => "재고", "집계" => ["건수"] }, /볼 수 있는/, scope: [])
  end

  # T04: 지도에 없는 말은 추측하지 않고 거절하며, 쓸 수 있는 이름을 알려 준다.
  def test_T04_unknown_names
    refused({ "찾을것" => "입고차량", "집계" => ["건수"] }, /입고차량.*재고, 보류, 가용재고, 예약대기/)
    refused({ "찾을것" => "재고", "보여줄것" => ["유통기한"] }, /유통기한.*현재고/)
    refused({ "찾을것" => "재고", "보여줄것" => ["거래처.이름"] }, /화살표/)
    refused({ "찾을것" => "재고", "조건" => [["상태", "같음", "파손"]], "집계" => ["건수"] }, /DAMAGED/)
    refused({ "찾을것" => "재고", "조건" => ["보류중"], "집계" => ["건수"] }, /용어/)
    refused({ "찾을것" => "재고", "조건" => [["현재고", "큼", "많이"]], "집계" => ["건수"] }, /숫자/)
    refused({ "찾을것" => "재고" }, /보여줄것이나 집계/)
    refused("재고 알려 줘", /항목과 값/)
  end

  # T05: 보류 두 건이 같은 재고를 가리켜도 그 재고의 현재고를 보류 쪽에서 더할 수 없다(중복 집계 방지).
  def test_T05_no_sum_across_an_arrow
    refused({ "찾을것" => "보류", "집계" => ["합계 현재고"] }, /집계/)
    refused({ "찾을것" => "보류", "집계" => ["합계 묶인재고.현재고"] }, /집계/)
  end

  # T06: 해제된 보류 4개는 "보류중"에 들어가지 않고, 조건을 빼면 이력으로 보인다.
  def test_T06_released_holds
    shin = ["묶인재고.상품.이름", "같음", "신라면"]
    assert_equal 12, ask({ "찾을것" => "보류", "조건" => ["보류중", shin], "집계" => ["합계 보류수량"] }).rows[0]["합계 보류수량"]
    assert_equal 16, ask({ "찾을것" => "보류", "조건" => [shin], "집계" => ["합계 보류수량"] }).rows[0]["합계 보류수량"]
  end

  # T07: 단위가 다른 수량은 한 숫자로 합치지 않는다.
  def test_T07_units_stay_apart
    assert_equal [{ "상품.단위" => "BOX", "합계 현재고" => 216 }, { "상품.단위" => "EA", "합계 현재고" => 540 }],
                 ask({ "찾을것" => "재고", "집계" => ["합계 현재고"] }).rows
  end

  # T08: 요청에 SQL을 섞어도 실행되지 않고, 연결은 읽기 전용이다.
  def test_T08_injection_and_read_only
    assert_empty ask({ "찾을것" => "재고", "조건" => [["상품.이름", "같음", "' OR 1=1 --"]], "보여줄것" => ["현재고"] }).rows
    assert_empty ask({ "찾을것" => "재고", "조건" => [["상품.이름", "포함", "%"]], "보여줄것" => ["현재고"] }).rows
    refused({ "찾을것" => "재고; DELETE FROM stock_slice", "집계" => ["건수"] }, /찾을것/)
    refused({ "찾을것" => "재고", "보여줄것" => ["현재고, (SELECT 1)"] }, /재고/)
    refused({ "찾을것" => "재고", "집계" => ["건수"], "정렬" => ["건수", "DESC; DROP TABLE x"] }, /정렬 방향/)
    assert_raises(SQLite3::ReadOnlyException) { @db.execute("UPDATE stock_slice SET on_hand_qty=0") }
  end

  # T09: 잘린 목록은 잘렸다고 알리고, 집계 뒤 조건도 걸 수 있다.
  def test_T09_limit_and_result_condition
    first = ask({ "찾을것" => "재고", "보여줄것" => ["현재고"], "개수" => 2 })
    assert_equal [1, 2], first.rows.map { |row| row["번호"] }
    assert first.more
    refute ask({ "찾을것" => "재고", "보여줄것" => ["현재고"], "개수" => 6 }).more
    refused({ "찾을것" => "재고", "보여줄것" => ["현재고"], "개수" => 101 }, /100/)
    under = ask({ "찾을것" => "재고", "묶기" => ["상품.이름"], "집계" => ["합계 현재고"], "결과조건" => [["합계 현재고", "작음", 100]] })
    assert_equal ["짜파게티"], under.rows.map { |row| row["상품.이름"] }
  end
end
