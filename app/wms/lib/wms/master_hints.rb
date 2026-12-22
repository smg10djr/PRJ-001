module Wms
  # MVP S1 follow-up: "which numbers can I type" hints of the command forms, read from the master tables
  # (warehouse, party, product, location, lot). Read only, at most LIMIT rows per table (SQL-02). The lab masters are
  # a handful of rows; when a table has more, the hint ends with "…".
  module MasterHints
    LIMIT = 8
    QUERIES = {
      warehouse: "SELECT warehouse_id AS id, warehouse_code AS name FROM warehouse ORDER BY warehouse_id LIMIT ?",
      party: "SELECT party_id AS id, name FROM party ORDER BY party_id LIMIT ?",
      product: "SELECT product_id AS id, name || ' (' || product_code || ')' AS name FROM product ORDER BY product_id LIMIT ?",
      location: "SELECT location_id AS id, location_type AS name FROM location ORDER BY location_id LIMIT ?",
      lot: "SELECT lot_id AS id, lot_no || ', 상품 ' || product_id AS name FROM lot ORDER BY lot_id LIMIT ?"
    }.freeze
    LOCATION_NAMES = { "RECEIVING" => "입고장", "STORAGE" => "보관", "STAGING" => "출고 준비" }.freeze

    module_function

    # { warehouse: "1 W1", party: "1 A사(화주) · 2 고객 B", ... }
    def all
      QUERIES.to_h do |kind, sql|
        rows = Sql.all(sql, LIMIT + 1)
        text = rows.first(LIMIT).map { |r| "#{r[:id]} #{kind == :location ? LOCATION_NAMES.fetch(r[:name].to_s, r[:name]) : r[:name]}".strip }.join(" · ")
        [kind, rows.size > LIMIT ? "#{text} · …" : text]
      end
    end
  end
end
