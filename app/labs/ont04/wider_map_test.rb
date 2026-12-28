require "minitest/autorun"
require "active_record"
require_relative "../../prj001/lib/business_engine"
require_relative "../ont03/demo"
require_relative "../ont02/ontology_query"

# ONT-04 넓힌 지도. 실행: app/prj001에서 ruby -Eutf-8:utf-8 -rbundler/setup ../labs/ont04/wider_map_test.rb
class Ont04WiderMapTest < Minitest::Test
  MAP = File.join(__dir__, "ontology.yml")
  DEV = YAML.safe_load_file(File.join(__dir__, "../ont03/questions_dev.yml"))
  REQUESTS = YAML.safe_load_file(File.join(__dir__, "requests.yml"))
  OTHERS = { "오뚜기" => [[1, 20]], "평택" => [[2, 10]] }.freeze

  def setup
    @db = Ont03Demo.open
    @query = OntologyQuery.new(@db, MAP)
  end

  def ask(request, scope: Ont03Demo::SCOPE) = @query.run(request, scope: scope)
  def rows(...) = ask(...).rows
  def refused(request, pattern) = assert_match(pattern, assert_raises(OntologyQuery::Refused) { ask(request) }.message)

  # W01: 개발용 질문 15개. 답은 정답과 같은 줄 수, 같은 값이어야 한다.
  DEV.each do |item|
    define_method("test_W01_#{item['번호']}") do
      request = REQUESTS.fetch(item["번호"])["요청"] || item["처음요청"]
      if item["판정"] == "거절"
        begin
          assert_empty rows(request)
        rescue OntologyQuery::Refused
          pass
        end
        next
      end
      result = ask(request)
      refute result.more
      assert_equal item["정답"].size, result.rows.size, result.rows.inspect
      item["정답"].each { |answer| assert result.rows.any? { |row| answer.all? { |value| row.value?(value) } }, "#{answer} / #{result.rows}" }
    end
  end

  # W02: 지도의 테이블, 컬럼, 화살표, 딸린것, 범위, 단위, 용어, 수량이 실제 스키마에서 모두 실행된다.
  def test_W02_map_matches_the_schema
    @query.concepts.each do |name, concept|
      columns = @db.execute("SELECT name FROM pragma_table_info(?)", [concept["테이블"]]).flatten
      links = concept.fetch("화살표", {}).values
      values = concept.fetch("값", {}).values.map { |value| value.is_a?(Hash) ? value["한국날짜"] : value }
      assert_empty [*concept["번호"], *values, *concept.fetch("수량", {}).values, *links.map { |link| link["연결"] }] - columns, name
      links.each { |link| assert_kind_of String, @query.concepts.fetch(link["대상"])["번호"], name }
      concept.fetch("딸린것", {}).each_value do |link|
        target = @db.execute("SELECT name FROM pragma_table_info(?)", [@query.concepts.fetch(link["대상"])["테이블"]]).flatten
        assert_includes target, link["연결"], name
      end
      next unless concept["범위"]

      quantities = %w[수량 모은수량 남은수량].flat_map { |kind| concept.fetch(kind, {}).keys }
      fields = [*concept.fetch("값", {}).keys, *quantities, *concept.fetch("화살표", {}).keys.map { |arrow| "#{arrow}.번호" }]
      ask({ "찾을것" => name, "보여줄것" => fields })
      ask({ "찾을것" => name, "집계" => ["건수", *quantities.map { |quantity| "합계 #{quantity}" }] })
      concept.fetch("용어", {}).each_key { |term| ask({ "찾을것" => name, "조건" => [term], "집계" => ["건수"] }) }
      concept.fetch("딸린것", {}).each_key { |child| ask({ "찾을것" => name, "조건" => [[child, "없음"]], "집계" => ["건수"] }) }
    end
  end

  # W03: 모든 출발 개념에서, 볼 수 있는 범위를 바꾸면 줄이 겹치지 않고 전체를 정확히 나눈다.
  def test_W03_scope_splits_every_concept
    ranges = [Ont03Demo::SCOPE, *OTHERS.values]
    @query.concepts.select { |_, concept| concept["범위"] }.each_key do |name|
      parts = ranges.map { |scope| rows({ "찾을것" => name, "보여줄것" => ["번호"], "개수" => 100 }, scope: scope).map { |row| row["번호"] } }
      whole = rows({ "찾을것" => name, "보여줄것" => ["번호"], "개수" => 100 }, scope: ranges.flatten(1)).map { |row| row["번호"] }
      assert_equal whole.sort_by(&:to_s), parts.flatten.sort_by(&:to_s), name
      table = @query.concepts[name]["테이블"]
      assert_equal @db.get_first_value("SELECT COUNT(*) FROM #{table}"), whole.size, name
    end
    mine = rows({ "찾을것" => "출고주문행", "보여줄것" => ["주문.주문번호"] }).map { |row| row["주문.주문번호"] }
    assert_empty mine & %w[SO-2001 SO-3001]
    assert_equal ["SO-2001"], rows({ "찾을것" => "출고주문행", "보여줄것" => ["주문.주문번호"] }, scope: OTHERS["오뚜기"]).map { |row| row["주문.주문번호"] }
    assert_empty rows({ "찾을것" => "입고예정행", "조건" => [["예정.문서번호", "같음", "PO-9001"]], "보여줄것" => ["예정수량"] })
    # "또는"을 써도 범위 조건을 벗어나지 못한다.
    wide = { "하나이상" => [["요청수량", "큼", 0], ["취소수량", "이상", 0]] }
    assert_equal 7, rows({ "찾을것" => "출고주문행", "조건" => [wide], "집계" => ["건수"] })[0]["건수"]
  end

  # W04: 잔량 계산은 기존 업무 코드(WarehouseReports)와 같다.
  def test_W04_same_numbers_as_the_existing_reports
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
    raw = ActiveRecord::Base.connection.raw_connection
    copy_to(raw)
    [Ont03Demo::SCOPE, *OTHERS.values].each do |scope|
      report = BusinessEngine::WarehouseReports.new(warehouse_id: scope[0][0], owner_id: scope[0][1])
      assert_equal report.unshipped_by_order_line, by_id("출고주문행", "안나간것", "미출고수량", scope)
      assert_equal report.pending_inbound_by_line, by_id("입고예정행", "덜들어온것", "입고잔량", scope)
    end
  ensure
    ActiveRecord::Base.remove_connection
  end

  # W05: 딸린 기록이 여러 건이어도 부모의 수량이 불어나지 않는다. 재검수로 무효가 된 기록은 빼고, 합계와 줄별 값이 맞는다.
  def test_W05_children_do_not_multiply
    @db.execute("PRAGMA query_only=OFF")
    @db.execute_batch(<<~SQL)
      insert into inspection (inspection_id,arrival_line_id,pass_qty,fail_qty,status,portion_no) values (403,313,20,1,'ACTIVE',1),(404,313,30,2,'ACTIVE',2),(405,313,99,9,'VOID',3);
      insert into arrival (arrival_id,warehouse_id,dock_location_id,arrived_at,doc_no) values (303,1,5,'2026-12-27 16:00:00','AR-3003');
      insert into arrival_line (arrival_line_id,arrival_id,owner_id,actual_product_id,inbound_line_id,line_no,arrived_base_qty) values (314,303,10,7,212,1,10);
    SQL
    row = rows({ "찾을것" => "도착행", "조건" => [["번호", "같음", 313]], "보여줄것" => %w[도착수량 합격수량 불합격수량 미검수수량] })[0]
    assert_equal [120, 50, 3, 67], row.values_at("도착수량", "합격수량", "불합격수량", "미검수수량")
    assert_equal [{ "상품.단위" => "BOX", "합계 예정수량" => 100, "합계 입고확정수량" => 55, "합계 입고잔량" => 45 }],
                 rows({ "찾을것" => "입고예정행", "조건" => [["상품.이름", "같음", "신라면"]], "집계" => ["합계 예정수량", "합계 입고확정수량", "합계 입고잔량"] })
    # UTC 16시는 한국에서 다음 날 1시다.
    assert_equal ["AR-3002", "AR-3003"], rows({ "찾을것" => "도착행", "조건" => [["도착문서.도착일", "같음", "2026-12-28"]], "보여줄것" => ["도착문서.문서번호"] }).map { |r| r["도착문서.문서번호"] }
  end

  # W06: 새 문법도 지도에 없는 말과 잘못된 형식을 거절하고, 요청에 섞은 SQL을 실행하지 않는다.
  def test_W06_refusals
    refused({ "찾을것" => "재고", "조건" => [["부족", "없음", []]], "집계" => ["건수"] }, /비교 방법/)
    refused({ "찾을것" => "재고", "조건" => [["보류", "없음", ["조사"]]], "집계" => ["건수"] }, /보류의 용어.*보류중/)
    refused({ "찾을것" => "재고", "조건" => [["보류", "없음", [["묶인재고.번호", "같음", 1]]]], "집계" => ["건수"] }, /묶인재고.번호/)
    refused({ "찾을것" => "재고", "조건" => [["보류", "없음", "보류중"]], "집계" => ["건수"] }, /목록/)
    refused({ "찾을것" => "부족", "조건" => [{ "하나이상" => [] }], "집계" => ["건수"] }, /하나이상/)
    refused({ "찾을것" => "부족", "조건" => [{ "아무거나" => [] }], "집계" => ["건수"] }, /조건 묶음/)
    refused({ "찾을것" => "부족", "집계" => ["합계 요청수량"] }, /집계/)
    refused({ "찾을것" => "도착", "보여줄것" => ["문서번호"] }, /찾을것/)
    assert_empty rows({ "찾을것" => "재고", "조건" => [["보류", "있음", [["사유", "같음", "' OR 1=1 --"]]]], "보여줄것" => ["현재고"] })
  end

  private

  def by_id(concept, term, quantity, scope)
    rows({ "찾을것" => concept, "조건" => [term], "보여줄것" => [quantity], "개수" => 100 }, scope: scope).to_h { |row| [row["번호"], row[quantity]] }
  end

  def copy_to(target)
    backup = SQLite3::Backup.new(target, "main", @db, "main")
    backup.step(-1)
    backup.finish
  end
end
