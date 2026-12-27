module Ui
  # S1, UI-DESIGN-07: stock and availability of one (warehouse, owner) pair as a list with a detail panel. Needs STOCK_READ
  # (VIEWER) on the pair; a refusal is recorded. Without a pair in the query the pair of the MVP is read, if the user may.
  # The query rules and the slices are those of the JSON API; the names in SCREEN_NAMES are choices of this screen only.
  #
  # The panel of a slice holds a part of it (STOCK_HOLD, the same command and fields as the hold screen, E1~E4). It posts
  # to one fixed path, and the query string of that path brings the same screen back.
  class StockController < BaseController
    include ReadScreen

    MODES = { "slice" => "구획별", "product" => "상품별" }.freeze
    SCREEN_NAMES = %w[show_empty zone mode line].freeze
    ZONE_TONES = Wms::DashboardQuery::ZONES.values.zip(%w[info ok staging]).to_h.freeze
    HOLD = HoldsController::STEPS.fetch("hold")

    helper_method :mode, :search_chips, :stock_page, :stock_columns, :stock_row, :hold_form

    def show = load_stock

    def hold
      result = Wms::EngineGateway.stock_hold(hold_input, principal: principal)
      flash[:stock_notice] = "재고 보류 완료 · 보류 번호 #{result.to_h.stringify_keys["hold_id"]}"
      redirect_to stock_page, status: :see_other
    rescue BusinessEngine::Error, ActiveRecord::ActiveRecordError, Wms::ServiceError => e
      hold_failed(e)
    end

    private

    def mode = MODES.key?(params[:mode]) ? params[:mode] : "slice"
    def zone = Wms::DashboardQuery::ZONES.key?(params[:zone]) ? params[:zone] : nil

    # Neither key given: the pair of the MVP, when the user may read it.
    def screen_query
      @screen_query ||= super.then do |query|
        given = query.key?("warehouse_id") || query.key?("owner_id")
        given || Wms::Grants.open_for(principal.user_id, *STATUS_PAIR.values, "STOCK_READ").none? ? query : STATUS_PAIR.to_h { |key, id| [key.to_s, id.to_s] }.merge(query)
      end
    end

    def no_query? = screen_query.empty?

    # This screen with some conditions changed; a nil value takes one out.
    def stock_page(**extra) = ui_stock_path(screen_query.symbolize_keys.merge(extra).compact)

    # Conditions that narrow the list, as [text, path without it]. The pair has its own place.
    def search_chips
      [(["상품 #{lookup_text(:products, screen_query["product_id"], @pair)}", { product_id: nil }] if screen_query["product_id"].present?),
       (["구역 #{Wms::DashboardQuery::ZONES[zone]}", { zone: nil }] if zone && mode == "slice"),
       (["위치 #{Wms::PlaceNames.new.code(screen_query["location_id"].to_i)}", { location_id: nil }] if screen_query["location_id"].present? && mode == "slice"),
       (["수량 0 구획 포함", { show_empty: nil }] if screen_query["show_empty"] == "1" && mode == "slice")]
        .compact.map { |name, without| [name, stock_page(**without, before_id: nil, line: nil)] }
    end

    def load_stock
      page = read_screen(parser: ->(raw) { Wms::ReadParams.slices(raw.except(*SCREEN_NAMES)) }, actions: ["STOCK_READ"], refusal: "STOCK_READ") do |query|
        @pair = query.slice(:warehouse_id, :owner_id)
        @availability = Wms::StockQuery.availability(**@pair, product_id: query[:product_id]) if query[:product_id]
        load_detail
        mode == "product" ? product_page(query) : slice_page(query)
      end
      return unless page

      @rows = page[:rows]
      @next_path = next_page_path(:ui_stock_path, page[:next_before_id])
      @screen_state = @rows.empty? ? :empty : :list
    end

    def slice_page(query)
      @tree = Wms::StockBoardQuery.tree(**@pair)
      page = Wms::StockQuery.slices(limit: Wms::StockQuery::MAX_LIMIT, **query, include_empty: screen_query["show_empty"] == "1", location_type: zone)
      { rows: Wms::StockBoardQuery.describe(page[:slices]), next_before_id: page[:next_before_id] }
    end

    def product_page(query) = Wms::StockBoardQuery.products(**query.except(:location_id))

    # @detail is the selected row, @product the totals of its product, @stock the slices of the product.
    def load_detail
      id = params[:line].to_s[/\A[1-9]\d{0,11}\z/]&.to_i
      return unless id

      @slice = Wms::StockBoardQuery.find_slice(**@pair, slice_id: id) if mode == "slice"
      product_id = mode == "slice" ? @slice&.fetch(:product_id) : id
      @product = product_id && Wms::StockBoardQuery.products(**@pair, product_id: product_id, limit: 1)[:rows].first
      return unless @product

      @detail = @slice || @product
      found = Wms::StockBoardQuery.slices_of(**@pair, product_id: product_id)
      @stock = found[:rows]
      @stock_truncated = found[:truncated]
    end

    # --- list ---
    def stock_columns
      quantities = [{ field: :on, header: "보유", type: "qty", width: 76 }, { field: :allocated, header: "할당", type: "qty", width: 72, fold: true },
                    { field: :held, header: "보류", type: "qty", width: 72, fold: true }]
      goods = [{ field: :code, header: "상품 코드", type: "text", width: 92, fold: true }, { field: :name, header: "상품", type: "flex" }]
      if mode == "product"
        [{ **goods[1], width: 160 }, goods[0], *quantities, { field: :pool, header: "미할당 예약", type: "qty", width: 104, fold: true },
         { field: :wait, header: "가용 제외", type: "qty", width: 92, fold: true }, { field: :available, header: "가용", type: "avail", width: 80 },
         { field: :mix, header: "구성", type: "mix", width: 150, fold: true, grow: true }]
      else
        [{ field: :location, header: "위치", type: "text", width: 70, pinned: true }, { field: :zone, header: "구역", type: "zone", tones: ZONE_TONES, width: 100, fold: true }, *goods,
         { field: :lot, header: "로트", type: "text", width: 88, fold: true }, *quantities, { field: :free, header: "빈 수량", type: "qty", width: 80 },
         { field: :mix, header: "구성", type: "mix", width: 170, fold: true, grow: true }, { field: :status, header: "상태", type: "status", width: 84 }]
      end
    end

    def stock_row(row)
      { location: row[:location], zone: row[:zone], code: row[:product_code], name: row[:product_name], lot: row[:lot], on: row[:on_hand],
        allocated: row[:allocated], held: row[:held], free: row[:free], pool: row[:pool], wait: row[:wait], available: row[:available],
        mix: row.values_at(:free, :allocated, :held, :wait).map { |qty| qty.to_s("F") }, status: row[:status][:text] }
    end

    # --- hold of the selected slice ---
    # Only the fields of the hold command are read from the form; blank means "not given" (E1).
    def hold_input
      input = { "request_key" => params[:request_key].to_s }
      HOLD[:fields].each do |field|
        value = params[field[:name]].to_s.strip
        next if value.empty?

        input[field[:name]] = field[:slice] && value.match?(/\A\d{1,12}\z/) ? value.to_i : value
      end
      input
    end

    def hold_failed(error)
      failure = Wms::ErrorMapper.call(error)
      Rails.logger.error("[wms] #{error.class} (cause: #{error.cause.class})") if failure.status >= 500
      message = failure.status >= 500 && failure.code != "BUSY" ? ScreenStateComponent::FAULT : HoldsController::MESSAGES.fetch(failure.code, "업무 규칙에 맞지 않아 거절됐습니다.")
      @hold_error = { code: failure.code, message: message }
      load_stock
      render :show, status: failure.status
    end

    # The form of the panel, or nil. After a refusal it stays with what was posted and the same key (E3).
    def hold_form
      return unless @slice
      return unless @hold_error || (@slice[:holdable] && Wms::Grants.open_for(principal.user_id, *@pair.values, "STOCK_HOLD").any?)

      values = { "effective_date" => Wms::BusinessDay.current, "slice_id" => @slice[:slice_id], "hold_reason" => Wms::HoldReasons.all.keys.first }
      fields = HOLD[:fields].map do |f|
        value = @hold_error ? params[f[:name]] : values[f[:name]]&.to_s
        reason = f[:name] == "hold_reason"
        { name: f[:name], label: f[:label], hidden: f[:slice], value: value, options: (Wms::HoldReasons.options(value) if reason) }
      end
      { id: "stock_hold", title: "위치 #{@slice[:location]} 보류", action: ui_stock_hold_path(screen_query), request_key: @hold_error ? params[:request_key].to_s : SecureRandom.uuid,
        fields: fields, error: @hold_error, submit: "보류", compact: true, note: "빈 수량 #{Wms::Qty.short(@slice[:free])}" }
    end
  end
end
