require "minitest/autorun"
require_relative "erp_demo"
require_relative "../../wms/lib/wms/ontology_query"

# ONT-07 같은 조회 프로그램으로 두 시스템에 묻는다. 실행: app/prj001에서 ruby -Eutf-8:utf-8 -rbundler/setup ../labs/ont07/port_test.rb
class Ont07PortTest < Minitest::Test
  WMS_MAP = File.join(__dir__, "../../wms/config/ontology.yml") # ONT-06에서 제품에 넣은 지도
  ERP_MAP = File.join(__dir__, "ontology_erpnext.yml")
  QUESTIONS = YAML.safe_load_file(File.join(__dir__, "questions.yml"))

  def program(map, db) = Wms::OntologyQuery.new(map) { |sql, binds| db.prepare(sql) { |statement| statement.execute(*binds).to_a } }

  def setup
    @erp_db = ErpDemo.open
    @wms = program(WMS_MAP, Ont03Demo.open)
    @erp = program(ERP_MAP, @erp_db)
    @scope = ErpDemo.scope("이천", 10)
  end

  def erp(request, scope: @scope) = @erp.run(request, scope: scope).rows

  # 결과에서 비교할 값만 꺼낸다. 값의 이름이 없으면 줄 수를 센다.
  def answer(item, rows)
    names = Array(item["값"])
    return [rows.size] if names.empty?

    rows.map { |row| row.values_at(*names).compact.first }.map { |value| value.is_a?(BigDecimal) ? value.to_i : value }
  end

  # P01: 질문 10개. 뜻이 같으면 답이 같고, 자료가 없으면 거절하고, 뜻이 다르면 값도 다르다.
  QUESTIONS.each do |item|
    define_method("test_P01_#{item['번호']}") do
      assert_equal item["답"], answer(item, @wms.run(item["요청"] || item["PRJ-001"], scope: Ont03Demo::SCOPE).rows), "PRJ-001"
      request = item["요청"] || item["ERPNext"]
      case item["비교"]
      when "같음" then assert_equal item["답"], answer(item, erp(request)), "ERPNext"
      when "없음" then assert_match(/쓸 수 없는 이름: 보류/, assert_raises(Wms::OntologyQuery::Refused) { erp(request) }.message)
      else
        assert_equal item["ERPNext답"], answer(item, erp(request)), "ERPNext"
        refute_equal item["답"], item["ERPNext답"]
      end
    end
  end

  # P02: 지도의 모든 이름이 조사한 ERPNext 필드로 만든 테이블에서 실행된다.
  def test_P02_map_matches_the_fields
    @erp.concepts.each do |name, concept|
      next unless concept["범위"]

      quantities = %w[수량 남은수량].flat_map { |kind| concept.fetch(kind, {}).keys }
      arrows = concept.fetch("화살표", {}).flat_map { |arrow, link| ["번호", *@erp.concepts.fetch(link["대상"]).fetch("값", {}).keys].map { |field| "#{arrow}.#{field}" } }
      refute_empty erp({ "찾을것" => name, "보여줄것" => [*concept.fetch("값", {}).keys, *quantities, *arrows] }), name
      refute_empty erp({ "찾을것" => name, "집계" => ["건수", *quantities.map { |quantity| "합계 #{quantity}" }] }), name
    end
  end

  # P03: 다른 창고와 다른 회사가 섞이지 않는다. 창고와 회사가 짝이 맞지 않으면 아무것도 나오지 않는다.
  def test_P03_scope
    total = ->(scope) { erp({ "찾을것" => "재고", "조건" => [%w[상품.이름 같음 신라면]], "집계" => ["합계 현재고"] }, scope: scope).sum { |row| row["합계 현재고"] || 0 } }
    assert_equal [130, 50, 90], [@scope, ErpDemo.scope("평택", 10), ErpDemo.scope("이천", 20)].map { |scope| total.(scope).to_i }
    assert_equal 0, total.(@scope.map { |warehouse, _| [warehouse, "오뚜기"] }).to_i
    assert_equal 0, total.([["' OR 1=1 --", "농심"]]).to_i
    [[[nil, "농심"]], [["위치1 - NS"]], [["위치1 - NS", ""]], [["위치1 - NS", "농심", 1]]].each { |scope| assert_raises(ArgumentError, scope.inspect) { total.(scope) } }
  end

  # P04: 초안과 취소한 문서는 요청에 적지 않아도 빠진다.
  def test_P04_only_submitted_documents
    assert_equal 5, @erp_db.get_first_value("SELECT count(*) FROM `tabDelivery Note`")
    numbers = erp({ "찾을것" => "출고행", "묶기" => ["문서.번호"], "집계" => ["건수"] }).map { |row| row["문서.번호"] }
    assert_equal %w[SH-701 SH-702 SH-703], numbers.sort
    assert_empty erp({ "찾을것" => "출고행", "조건" => [["문서상태", "같음", 0]], "보여줄것" => ["출고수량"] })
  end

  # P05: 조회 프로그램에는 어느 시스템의 테이블이나 컬럼 이름도 없다.
  def test_P05_the_program_names_no_table
    source = File.read(File.join(__dir__, "../../wms/lib/wms/ontology_query.rb"), encoding: "UTF-8")
    [WMS_MAP, ERP_MAP].each do |map|
      tables = YAML.safe_load_file(map)["개념"].values.map { |concept| concept["테이블"].delete("`") }
      assert_empty tables.select { |table| source.match?(/\b#{Regexp.escape(table)}\b/) }
    end
  end
end
