# ONT-06: checks of the ontology map that run on SQLite (mcp_ontology_test) and on PostgreSQL (pg_rails_run).
module OntologyChecks
  OWN = [{ warehouse_id: 1, owner_id: 1, warehouse_code: "W", owner_name: "O" }].freeze
  OTHER = [{ warehouse_id: 1, owner_id: 2, warehouse_code: "W", owner_name: "P" }].freeze

  def ontology(request, pairs: OWN) = Wms::Ontology.call(JSON.generate(request), pairs: pairs, limit: 20)
  def ontology_rows(...) = ontology(...)[:rows]
  def ontology_refusal(request) = assert_raises(Wms::Ontology::Refused, request.inspect) { ontology(request) }.message

  # What a query of this concept must have besides the scope.
  def needed(concept) = concept["필수"] ? [["#{concept['필수']}.번호", "같음", 1]] : []

  # Every table, column, arrow, child, term and quantity of the map runs on the real schema.
  def assert_ontology_matches_schema
    Wms::Ontology.concepts.each do |name, concept|
      concept.fetch("화살표", {}).merge(concept.fetch("딸린것", {})).each_value { |link| assert Wms::Ontology.concepts.key?(link["대상"]), name }
      next unless concept["범위"]

      quantities = %w[수량 모은수량 남은수량].flat_map { |kind| concept.fetch(kind, {}).keys }
      arrows = concept.fetch("화살표", {}).flat_map { |arrow, link| ["번호", *Wms::Ontology.concepts[link["대상"]].fetch("값", {}).keys].map { |field| "#{arrow}.#{field}" } }
      ontology({ find: name, conditions: needed(concept), show: [*concept.fetch("값", {}).keys, *quantities, *arrows] })
      ontology({ find: name, conditions: needed(concept), group_by: concept.fetch("값", {}).keys, totals: ["건수", *quantities.map { |q| "합계 #{q}" }],
                 having: [["건수", "이상", 1]], order: %w[건수 내림] })
      concept.fetch("용어", {}).each_key { |term| ontology({ find: name, conditions: [*needed(concept), term], totals: ["건수"] }) }
      concept.fetch("딸린것", {}).each_key { |child| %w[있음 없음].each { |has| ontology({ find: name, conditions: [*needed(concept), [child, has]], totals: ["건수"] }) } }
    end
  end

  # The same numbers as the queries behind the screens. Needs stock, an order and a plan of (1, 1).
  def assert_ontology_agrees_with_screens
    pair = { warehouse_id: 1, owner_id: 1 }
    slices = Wms::StockQuery.slices(**pair)[:slices]
    assert_operator slices.size, :>, 0
    assert_equal slices.to_h { |s| [s[:slice_id], s.values_at(:on_hand_qty, :allocated_qty)] },
                 ontology_rows({ find: "재고", show: %w[현재고 할당수량] }).to_h { |r| [r["번호"], r.values_at("현재고", "할당수량")] }
    assert_equal [Wms::StockQuery.availability(**pair, product_id: 1)[:available_qty]],
                 ontology_rows({ find: "가용재고", conditions: [["상품.번호", "같음", 1]], show: ["가용수량"] }).pluck("가용수량")
    reports = BusinessEngine::WarehouseReports.new(**pair)
    { %w[출고주문행 안나간것 미출고수량] => reports.unshipped_by_order_line, %w[입고예정행 덜들어온것 입고잔량] => reports.pending_inbound_by_line }.each do |(find, term, quantity), expected|
      assert_operator expected.size, :>, 0, find
      assert_equal expected.transform_values { |value| Wms::Qty.text(value) }, ontology_rows({ find: find, conditions: [term], show: [quantity] }).to_h { |r| [r["번호"], r[quantity]] }
    end
  end
end
