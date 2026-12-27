module Wms
  # P09-04 API contract 3 and 4. Read-only stock queries shared by the JSON API and the screens (Q7). SELECT only,
  # every value bound, only the listed columns (SQL-02). No transaction is opened (E2).
  module StockQuery
    SLICE_FIELDS = %w[slice_id product_id location_id lot_id stock_status on_hand_qty allocated_qty].freeze
    DEFAULT_LIMIT = 50
    MAX_LIMIT = 200
    # A slice with something on hand, allocated or held. Rounded to three digits before comparing (ADR-DEV-005).
    NOT_EMPTY = "(ROUND(on_hand_qty, 3)<>0 OR ROUND(allocated_qty, 3)<>0 OR EXISTS (SELECT 1 FROM stock_hold h " \
                "WHERE h.slice_id=stock_slice.slice_id AND h.released_at IS NULL))".freeze

    module_function

    # One statement on v_availability (it reads every slice of the product, so the product key is required, SV-05 5.2).
    # Returns nil when stock_avail_ctrl has no row for the (warehouse, owner, product).
    def availability(warehouse_id:, owner_id:, product_id:)
      ReadRefusal.ensure_no_outer_transaction!
      value = Sql.one("SELECT raw_available FROM v_availability WHERE warehouse_id=? AND owner_id=? AND product_id=?",
                      warehouse_id, owner_id, product_id)
      return nil unless value

      { warehouse_id: warehouse_id, owner_id: owner_id, product_id: product_id, available_qty: Qty.text(value[:raw_available]) }
    end

    # Two statements whatever the page size: the page of slices, then the open holds of exactly those slices.
    # product_text (part of the code or the name) and location_type are conditions of the stock screen only (UI-DESIGN-07).
    # Returns { slices: [...], limit:, next_before_id: }.
    def slices(warehouse_id:, owner_id:, product_id: nil, location_id: nil, limit: DEFAULT_LIMIT, before_id: nil, include_empty: true, product_text: nil, location_type: nil)
      ReadRefusal.ensure_no_outer_transaction!
      where = ["warehouse_id=?", "owner_id=?"]
      binds = [warehouse_id, owner_id]
      { "product_id=?" => product_id, "location_id=?" => location_id, "slice_id<?" => before_id }.each do |fragment, value|
        next if value.nil?

        where << fragment
        binds << value
      end
      if product_text
        text_where, text_binds = BoardFilter.where({ "product" => product_text }, { "product" => %w[p.product_code p.name] })
        where << "product_id IN (SELECT p.product_id FROM product p WHERE 1=1#{text_where})"
        binds.concat(text_binds)
      end
      if location_type
        where << "location_id IN (SELECT l.location_id FROM location l WHERE l.warehouse_id=? AND l.location_type=?)"
        binds.push(warehouse_id, location_type)
      end
      where << NOT_EMPTY unless include_empty
      rows = Sql.all("SELECT #{SLICE_FIELDS.join(', ')} FROM stock_slice WHERE #{where.join(' AND ')} " \
                     "ORDER BY slice_id DESC LIMIT ?", *binds, limit + 1)
      more = rows.size > limit
      page = rows.first(limit)
      holds = open_holds(page.map { |row| row[:slice_id] })
      items = page.map do |row|
        { slice_id: row[:slice_id], product_id: row[:product_id], location_id: row[:location_id], lot_id: row[:lot_id],
          stock_status: row[:stock_status], on_hand_qty: Qty.text(row[:on_hand_qty]),
          allocated_qty: Qty.text(row[:allocated_qty]), hold_qty: Qty.text(holds.fetch(row[:slice_id], 0)) }
      end
      { slices: items, limit: limit, next_before_id: more ? page.last[:slice_id] : nil }
    end

    # slice_id => sum of the holds not yet released. Only the ids of the page; never a view over all holds (SQL-08, 12).
    def open_holds(slice_ids)
      return {} if slice_ids.empty?

      Sql.all("SELECT slice_id, ROUND(SUM(hold_qty), 3) AS hold_qty FROM stock_hold " \
              "WHERE released_at IS NULL AND slice_id IN (#{(['?'] * slice_ids.size).join(',')}) GROUP BY slice_id",
              *slice_ids).to_h { |row| [row[:slice_id], row[:hold_qty]] }
    end
  end
end
