module Ui
  # 기준정보 화면: 내 창고·화주 → 상품·거래처·위치. 조회는 재고 조회(STOCK_READ) 권한을 그대로 쓴다.
  # 등록·수정·사용중지는 MASTER_WRITE 이고 Wms::MasterAdmin 이 저장한다 (MST-01, ADR-DEV-034). 엔진 명령은 부르지 않는다.
  # 저장 경로의 주소에도 창고·화주와 열린 줄이 있어, 거절되면 같은 화면을 다시 그린다.
  class MastersController < BaseController
    include ReadScreen
    helper Ui::SystemHelper
    helper_method :kind, :pairs, :pair_name, :current_pair, :masters_path, :can_write?, :new_form, :edit_form, :lot_form, :use_form, :master_columns, :master_row, :status_of, :version_field, :ui_path_for_state, :loose_error

    TABS = { products: "상품", parties: "거래처", locations: "위치" }.freeze
    CODE_HINT = "영문·숫자·. _ - 로 40자까지. 영문은 대문자로 저장합니다".freeze
    MESSAGES = {
      "DENIED" => "이 창고·화주의 기준정보를 등록하거나 고칠 권한이 없습니다.", "PAIR" => "재고 기준정보가 없는 창고·화주입니다. 관리자에게 알려 주세요.",
      "CODE" => "코드는 영문이나 숫자로 시작하고 영문·숫자·. _ - 만 쓸 수 있습니다(40자까지).", "FIELDS" => "필수 항목이 비었거나 형식이 맞지 않습니다.",
      "DUPLICATE_CODE" => "이미 있는 코드입니다. 다른 코드를 입력하세요.", "NOT_FOUND" => "이 창고·화주에서 찾을 수 없습니다. 목록에서 다시 고르세요.",
      "IN_USE" => "업무에서 이미 쓴 항목이라 코드·단위·종류를 바꿀 수 없습니다. 이름만 바꿀 수 있습니다.",
      "STALE_ROW" => "그사이 다른 사람이 이 항목을 고쳤습니다. 위에 보이는 지금 값을 확인하고 다시 저장하세요.",
      "LOCATION_BUSY" => "재고나 끝나지 않은 작업이 있는 위치입니다. 비운 뒤 중지하세요.", "INACTIVE" => "사용중지한 상품에는 LOT를 등록할 수 없습니다."
    }.freeze
    STATUS = { "DENIED" => 403, "NOT_FOUND" => 404, "DUPLICATE_CODE" => 409, "STALE_ROW" => 409 }.freeze

    # UI-DESIGN-11: 창고·화주는 목록 화면에서 이름으로 고르므로 바로 상품 목록을 연다. 볼 수 있는 창고·화주가 없으면 빈 화면이다.
    def index
      first = pairs.find { |row| key_of(row) == STATUS_PAIR } || pairs.first
      redirect_to ui_path(:products, key_of(first)) if first
    end

    def list = load_list

    def create
      save("new") { |admin| [admin.create(kind, form_values), "#{TABS[kind]} #{params[:code].to_s.strip.upcase} 을(를) 등록했습니다."] }
    end

    def edit
      save("edit") { |admin| [row_id, admin.edit(kind, row_id, params[:version].to_s, form_values) ? "저장했습니다." : "바뀐 내용이 없습니다."] }
    end

    def state
      active = params[:active] == "1"
      save("state") do |admin|
        admin.switch(kind, row_id, params[:version].to_s, active)
        [row_id, active ? "다시 사용합니다." : "사용중지했습니다. 이미 시작한 업무는 그대로 처리할 수 있습니다."]
      end
    end

    def lot
      save("lot") do |admin|
        admin.add_lot(row_id, params[:lot_no])
        [row_id, "LOT #{params[:lot_no].to_s.strip.upcase} 을(를) 등록했습니다."]
      end
    end

    def use_here
      save("use") do |admin|
        id = params[:product_id].to_s[/\A\d{1,15}\z/].to_i
        admin.use_here(id)
        [id, "이 창고에서도 사용합니다."]
      end
    end

    private

    def kind = request.path_parameters[:kind].to_sym
    def pairs = @pairs ||= Wms::MasterQuery.pairs(principal.user_id)
    def key_of(row) = row.slice(:warehouse_id, :owner_id)
    def pair_name(row) = "창고 #{row[:warehouse_code].presence || row[:warehouse_id]} · #{row[:owner_name].presence || row[:owner_code].presence || "화주 #{row[:owner_id]}"}"
    def current_pair = @query && (pairs.find { |row| key_of(row) == pair } || pair)
    def ui_path(name, query) = public_send("ui_masters_#{name}_path", query)

    # 지금 화면의 주소. nil 은 그 조건을 뺀다.
    def masters_path(name = kind, **extra)
      kept = screen_query.slice("warehouse_id", "owner_id", "limit").symbolize_keys
      kept.merge!(screen_query.slice("q", "before_id", "id").symbolize_keys) if name == kind
      ui_path(name, kept.merge(extra).compact)
    end

    def post_path(name, **extra) = public_send("ui_masters_#{name}_path", **screen_query.slice("warehouse_id", "owner_id", "q", "limit", "before_id", "id").symbolize_keys, **extra)

    def load_list
      result = read_screen(parser: Wms::ReadParams.method(:masters), actions: ["STOCK_READ"], refusal: "STOCK_READ") do |query|
        Wms::MasterQuery.list(kind, **query)
      end
      return unless result

      @rows = result[:rows]
      @next_path = result[:next_before_id] && masters_path(before_id: result[:next_before_id], id: nil)
      @screen_state = @rows.empty? ? :empty : :list
      load_row if @query[:id]
      @new = !@row && can_write? && (params[:new].present? || %w[new use].include?(@step))
    end

    def load_row
      @row = Wms::MasterQuery.find(kind, @query[:id], **pair)
      return unless @row

      @detail = { line_id: @row[:id] } # the open row of the list (ui/board/_grid)
      @used = Wms::MasterQuery.used?(kind, @row[:id])
      @lots = Wms::MasterQuery.lots(@row[:id]) if kind == :products
      @history = Wms::MasterQuery.history(kind, @row[:id])
    end

    def pair = @query.slice(:warehouse_id, :owner_id)

    def can_write? = @can_write ||= Wms::Grants.open_for(principal.user_id, *pair.values, Wms::MasterAdmin::ACTION).any?

    def row_id = params[:id].to_s[/\A\d{1,15}\z/].to_i

    # 폼에 있는 항목만 넘긴다.
    def form_values = params.permit(*Wms::MasterAdmin::FIELDS.fetch(kind).keys).to_h.symbolize_keys

    # 저장하고 그 줄을 연다. 거절되면 입력한 값을 남기고 같은 화면에 이유를 보인다.
    def save(step)
      @step = step
      @query = Wms::ReadParams.masters(screen_query)
      id, message = yield Wms::MasterAdmin.new(principal, **pair)
      flash[:masters_notice] = message
      # 새 줄은 목록의 맨 위에 있으므로 검색어와 쪽을 지운다.
      redirect_to masters_path(id: id, **(%w[new use].include?(step) ? { q: nil, before_id: nil } : {})), status: :see_other
    rescue Wms::ServiceError => e
      raise unless MESSAGES.key?(e.message)

      @error = { code: e.message, message: MESSAGES[e.message] }
      load_list
      render :list, status: STATUS.fetch(e.message, 422)
    rescue Wms::ReadParams::Invalid
      load_list
      render :list, status: :bad_request
    end

    def status_of(row) = row[:active] == 1 ? { text: "사용", tone: "ok" } : { text: "중지", tone: "warn" }

    def master_columns
      code = { field: :code, header: "코드", type: "text", width: 150, pinned: true }
      status = { field: :status, header: "상태", type: "status", width: 100 }
      case kind
      when :products then [code, { field: :name, header: "이름", type: "flex" }, { field: :base_uom, header: "단위", type: "text", width: 90 }, status]
      when :parties then [code, { field: :name, header: "이름", type: "flex" }, status]
      else [code, { field: :location_type, header: "종류", type: "text", width: 140, grow: true }, status]
      end
    end

    def master_row(row)
      row.merge(code: row[:code].presence || "번호 #{row[:id]}", name: row[:name].presence || "이름 없음", status: status_of(row)[:text],
                location_type: Wms::MasterQuery::LOCATION_NAMES.fetch(row[:location_type], row[:location_type]))
    end

    # --- 폼 (CommandFormComponent). 거절된 폼만 입력한 값과 이유를 보인다 ---
    def field(name, label, step, value: nil, hint: nil, options: nil, **rest)
      { name: name, label: label, hint: hint, options: options, value: @step == step ? params[name] : value, **rest }
    end

    def fields_for(step, row = {})
      type_options = Wms::MasterQuery::LOCATION_NAMES.map { |code, name| [name, code] }
      uom_options = Wms::MasterQuery.uoms.map { |code, name| ["#{code} (#{name})", code] }
      # 쓰지 않는 단위로 바뀐 옛 상품도 지금 단위를 잃지 않는다.
      uom_options << [row[:base_uom], row[:base_uom]] if row[:base_uom].present? && uom_options.none? { |_label, code| code == row[:base_uom] }
      all = { products: [["code", "상품코드"], ["name", "상품명"], ["base_uom", "기본단위", uom_options]], parties: [["code", "거래처코드"], ["name", "거래처명"]],
              locations: [["code", "위치코드"], ["location_type", "종류", type_options]] }.fetch(kind)
      all = all.reject { |name, *| @used && Wms::MasterAdmin::LOCKED.include?(name.to_sym) && row[name.to_sym].present? } if step == "edit"
      all.map { |name, label, options| field(name, label, step, value: row[name.to_sym], options: options, hint: (CODE_HINT if name == "code")) }
    end

    def form(step, title, path, fields, **rest)
      { id: "masters_#{step}", title: title, action: path, request_key: nil, fields: fields, error: (@error if @step == step), compact: true, locked: !can_write?, **rest }
    end

    # 거절된 폼이 화면에 없으면(예: 그사이 중지된 상품의 LOT 등록) 이유를 목록 위에 보인다.
    def loose_error
      shown = { "new" => @new, "use" => @new && use_form, "edit" => @row && edit_form, "lot" => @row && lot_form }[@step]
      @error unless shown
    end

    def new_form = form("new", "#{TABS[kind]} 등록", post_path("#{kind}_create", id: nil), fields_for("new"))

    # 코드와 종류가 잠긴 위치는 고칠 항목이 없다.
    def edit_form
      fields = fields_for("edit", @row)
      return if fields.empty?

      form("edit", "수정", post_path("#{kind}_edit"), fields + [version_field], submit: "저장", note: ("업무에서 쓴 항목이라 이름만 바꿀 수 있습니다" if @used && kind != :locations))
    end

    def ui_path_for_state = post_path("#{kind}_state")
    def version_field = { name: "version", label: "", hidden: true, value: Wms::MasterAdmin.version(@row) }

    def lot_form
      return unless kind == :products && @row[:active] == 1

      form("lot", "LOT 등록", post_path("lot"), [field("lot_no", "LOT 번호", "lot", hint: CODE_HINT)])
    end

    def use_form
      return unless kind == :products

      others, = Wms::MasterQuery.lookup(:elsewhere, **pair, limit: 1)
      form("use", "다른 창고의 상품 쓰기", post_path("use", id: nil), [field("product_id", "상품", "use", lookup: lookup_for(:elsewhere, (params[:product_id] if @step == "use"), pair: pair))], submit: "이 창고에서 사용") if others.any?
    end
  end
end
