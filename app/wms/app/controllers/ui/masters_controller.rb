module Ui
  # 기준정보 조회: 내 창고·화주 → 그 상품과 위치. 재고 조회(STOCK_READ) 권한을 그대로 쓴다. 읽기 전용.
  class MastersController < BaseController
    include ReadScreen

    def index
      @pairs = Wms::MasterQuery.pairs(principal.user_id).map do |row|
        pair = row.slice(:warehouse_id, :owner_id)
        row.merge(products: "상품 보기", products_path: ui_masters_products_path(pair),
                  locations: "위치 보기", locations_path: ui_masters_locations_path(pair))
      end
    end

    def products = list(:products, :ui_masters_products_path)
    def locations = list(:locations, :ui_masters_locations_path)

    private

    def list(name, path)
      result = read_screen(parser: Wms::ReadParams.method(:masters), actions: ["STOCK_READ"], refusal: "STOCK_READ") do |query|
        Wms::MasterQuery.public_send(name, **query)
      end
      return unless result

      @rows = result[:rows]
      @next_path = next_page_path(path, result[:next_before_id])
      @screen_state = @rows.empty? ? :empty : :list
    end
  end
end
