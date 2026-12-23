module Ui
  # S1: stock and availability of one (warehouse, owner) pair. Needs STOCK_READ (VIEWER) on the pair.
  class StockController < BaseController
    include ReadScreen

    def show
      result = read_screen(parser: method(:screen_slices), actions: ["STOCK_READ"], refusal: "STOCK_READ") do |query|
        @availability = availability_for(query)
        Wms::StockQuery.slices(**query)
      end
      @slices = result&.fetch(:slices)
      @next_path = result && next_page_path(:ui_stock_path, result[:next_before_id])
      @screen_state = @slices.empty? ? :empty : :list if result
    end

    private

    # show_empty is a choice of this screen only, so it is taken off before the query rules shared with the API.
    def screen_slices(raw)
      Wms::ReadParams.slices(raw.except("show_empty")).merge(include_empty: raw["show_empty"] == "1")
    end

    # The availability panel needs the product key (SV-05 5.2: the view reads every slice of the product).
    def availability_for(query)
      return nil unless query[:product_id]

      Wms::StockQuery.availability(warehouse_id: query[:warehouse_id], owner_id: query[:owner_id], product_id: query[:product_id])
    end
  end
end
