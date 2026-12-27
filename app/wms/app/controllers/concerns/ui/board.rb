module Ui
  # UI-DESIGN-02: list and detail panel of a command screen (inbound, putaway, outbound, holds, exceptions). The screen reads warehouse 1, owner 1
  # (ADR-DEV-024) and only with STOCK_READ on it; without it only authorized manual commands remain available.
  # Commands are not run here: each controller keeps its fixed POST paths.
  #
  # The including controller defines STEPS, TABS, VERBS (the forms of the panel, in step order), NEW_STEPS (the forms of
  # the register dialog; empty when the screen registers nothing), HIDDEN_FIELDS (values taken from the selected line) and the methods of the "hooks" part below.
  module Board
    extend ActiveSupport::Concern

    VIEWS = { "work" => "작업", "stock" => "재고", "log" => "이력" }.freeze
    STATUS_SCOPE = [1, 1].freeze
    LOOKUPS = %i[products parties].freeze # choose: kinds that open the lookup window; the others are a list

    included do
      helper_method :board_filters, :filter_fields, :search_chips, :board_route, :status_scope, :board_path, :candidates, :available_steps, :panel_form, :form_for_step, :board_tabs, :board_views, :board_verbs,
                    :new_steps, :step_definition, :board_columns, :board_row, :work_steps, :work_open?, :panel_facts, :panel_subtitle, :panel_title, :work_view, :work_link, :plain_steps
    end

    private

    def status_scope = STATUS_SCOPE
    def board_tabs = self.class::TABS
    def board_views = VIEWS
    def board_verbs = self.class::VERBS
    def new_steps = self.class::NEW_STEPS
    def step_definition(step) = self.class::STEPS.fetch(step)
    def filter_fields = self.class::FILTERS

    # UI-DESIGN-05, 11: the search conditions of this request. "q" is the search box, the others are behind the filter button. A condition with a list of options takes those values only,
    # one with a lookup window (UI-LOOKUP-01) the number chosen there.
    def board_filters
      @board_filters ||= [{ name: "q" }, *filter_fields].filter_map do |field|
        value = params[field[:name]].to_s.strip.first(50)
        value = value.upcase if field[:name] == "location" # codes are kept in upper case
        next if value.empty? || (field[:options] && !field[:options].key?(value)) || (field[:lookup] && !value.match?(/\A\d{1,12}\z/))

        [field[:name], value]
      end.to_h
    end

    # The applied conditions of the filter button, as [text, path without it].
    def search_chips
      filter_fields.select { |f| board_filters.key?(f[:name]) }.map do |field|
        value = board_filters[field[:name]]
        [[field[:label], field[:options] ? field[:options][value] : field[:lookup] ? lookup_text(field[:lookup], value) : value].join(" "), board_path(field[:name].to_sym => nil, line: nil)]
      end
    end

    def pair = { warehouse_id: STATUS_SCOPE[0], owner_id: STATUS_SCOPE[1] }

    # @rows is nil without STOCK_READ.
    def load_board
      @new = @step ? new_steps.include?(@step) : new_steps.any? && params[:new].present?
      @rows = nil
      return if Wms::Grants.open_for(principal.user_id, *STATUS_SCOPE, "STOCK_READ").none?

      all = board_query.rows(**pair, filters: board_filters)
      @tab = board_tabs.key?(params[:tab]) ? params[:tab] : "all"
      @tab_counts = board_tabs.keys.to_h { |tab| [tab, all.count { |row| in_tab?(row, tab) }] }
      @limit = board_query::LIMIT
      @truncated = truncated?(all)
      @rows = all.select { |row| in_tab?(row, @tab) }
      load_detail
    end

    def in_tab?(row, tab) = tab == "all" || (tab == "done" ? row[:done] : row[:open].include?(tab))

    def load_detail
      id = @step ? (new_steps.include?(@step) ? nil : line_key(posted_line)) : line_param
      @detail = id && board_query.detail(**pair, line_id: id)
      return unless @detail

      @view = @step || !VIEWS.key?(params[:view]) ? "work" : params[:view]
      @act = @step || available_steps.find { |step| step == params[:act] } || available_steps.find { |step| step == @tab } || default_step
      @history = board_query.history(line_id: id) if @view == "log"
      @stock = board_query.stock(**pair, product_id: @detail[:product_id]) if @view == "stock"
    end

    def default_step = available_steps.first

    # Steps of the selected line that can be processed now by this user.
    def available_steps
      @available_steps ||= board_verbs.keys.select { |step| step_open?(step) && can_post?(step_definition(step)) }
    end

    # The path of this screen with the current tab, search conditions and line; a nil value takes one out.
    def board_path(**extra)
      base = { tab: (@tab unless @tab == "all"), line: @detail&.fetch(:line_id) }.merge(board_filters.symbolize_keys)
      board_route(base.merge(extra).compact)
    end

    def scope_values = { "warehouse_id" => STATUS_SCOPE[0].to_s, "owner_id" => STATUS_SCOPE[1].to_s }

    # The code of a location (its number when it has none). The locations of the list and the panel are read in one statement.
    def place(id)
      @places ||= Wms::PlaceNames.new.load(@rows, @detail)
      @places.code(id)
    end

    # The candidate the form works on: the one picked in the link, otherwise the first.
    def chosen_candidate(step)
      list = candidates(step)
      list.find { |c| c[:pick].to_s == params[:pick].to_s } || list.first || {}
    end

    def plain(qty) = qty && qty.to_s("F").delete_suffix(".0")

    # U-05: the completion message: the document number and the quantities the user typed, then the document numbers and the business day
    # of the result. The event number is internal and a shortage of 0 says nothing, so both are left out.
    NOTICE_DOCS = %w[doc_no ext_order_no task_no source_id].freeze
    NOTICE_HIDDEN = %w[scenario version lines event_id line_no].freeze
    def notice_for(step, result)
      definition = step_definition(step)
      labels = self.class::LABELS.merge(definition.fetch(:labels, {}))
      data = result.to_h.stringify_keys
      data = [data, *Array(data["lines"]).grep(Hash).map(&:stringify_keys)].reduce(:merge).except(*NOTICE_HIDDEN)
      data.delete("short_qty") if data["short_qty"] && BigDecimal(data["short_qty"].to_s).zero?
      typed = data.key?("reserved_qty") ? [] : step_fields(definition).select { |f| f[:name].end_with?("_qty") && params[f[:name]].present? }
      parts = [NOTICE_DOCS.filter_map { |name| params[name].presence }.first, *typed.map { |f| "#{f[:label]} #{Wms::Qty.short(params[f[:name]].strip)}" },
               *data.map { |key, value| "#{labels.fetch(key, key)} #{key.end_with?("_qty") ? Wms::Qty.short(value) : Array(value).join(', ')}" }]
      "#{definition[:title]} 완료 · #{parts.compact.join(' · ')}"
    end

    # Component arguments of one form in the panel or in the register dialog. After a failure the posted values stay (E3).
    def panel_form(step)
      definition = step_definition(step)
      failed = @errors.key?(step)
      chosen = new_steps.include?(step) ? {} : chosen_candidate(step)
      values = new_steps.include?(step) ? new_values(step) : panel_values(step, chosen)
      values = values.merge(scope_values)
      fields = step_fields(definition).map do |f|
        value = failed ? params[f[:name]] : values[f[:name]]&.to_s
        lookup = LOOKUPS.include?(f[:choose])
        choices = f[:choose] ? (master_options(f[:choose], value) unless lookup) : (field_options(f, value) if f[:slice] || f[:listed])
        value ||= only_choice(lookup ? f[:choose] : nil, choices) if !failed && f[:choose] && f.fetch(:required, true)
        { name: f[:name], lookup: (lookup_for(f[:choose], value) if lookup), label: f[:choose] && !lookup && choices.nil? ? "#{f[:label]} 번호" : f[:label], required: f.fetch(:required, true), hidden: hidden_field?(f, value),
          hint: hint_for(f), value: value, options: choices }
      end
      note = chosen[:open_qty] && "처리 가능 #{Wms::Qty.short(chosen[:open_qty])}"
      { id: "#{controller_name}_#{step}", title: board_verbs.fetch(step, definition[:title]), action: public_send("ui_#{controller_name}_#{step}_path", board_filters),
        request_key: @keys[step] || SecureRandom.uuid, fields: fields, error: @errors[step], submit: board_verbs.fetch(step, "등록"),
        locked: !can_post?(definition), compact: true, note: note }
    end

    # U-02: names to choose from instead of numbers. choose: is the kind, or [kind, location type]. A LOT belongs to the product of the
    # line. nil when there are too many to list; the field is then a number box. A posted or stopped number stays selectable.
    def master_options(choose, value)
      kind, detail = choose
      detail = @detail&.fetch(:product_id) if kind == :lots
      list = master_choices.list(kind, detail) or return
      value.present? && list.none? { |_name, id| id == value.to_s } ? list + [[master_choices.name_of(kind, value), value.to_s]] : list
    end

    # The number that is chosen from the start because there is no other.
    def only_choice(lookup, choices)
      rows, more = Wms::MasterQuery.lookup(lookup, **pair, limit: 1) if lookup
      return rows.first&.fetch(:id)&.to_s unless rows.nil? || more

      choices.first.last if choices&.one?
    end

    def master_choices = @master_choices ||= Wms::MasterChoices.new(**pair)

    # The label of a field on the plain forms of a user without STOCK_READ, who types the number.
    def plain_label(field) = field[:choose] ? "#{field[:label]} 번호" : field[:label]

    # --- hooks with a default ---
    def step_fields(definition) = (definition[:scope] ? self.class::SCOPE_FIELDS : []) + definition[:header] + definition[:line]
    def truncated?(rows) = rows.size == @limit
    # The number of the line. The exception screen has lines of several kinds and keeps their kind in it.
    def line_param = line_key(params[:line].to_s[/\A\d{1,12}\z/])
    def line_key(value) = value.to_s.match?(/\A\d+\z/) ? value.to_i : value
    def hidden_field?(field, _value) = self.class::HIDDEN_FIELDS.include?(field[:name])
    def work_view = "ui/board/view_#{@view}"
    def work_link = nil # [label, path] of another screen for the same line, below the steps
    def plain_steps = self.class::STEPS # the forms of a user without STOCK_READ
    def new_values(_step) = {}
    def field_options(_field, _value) = nil
    def hint_for(field) = field[:hint]
    # A step that is open for the line but has no form on this screen may still be shown as waiting.
    def work_open?(key) = @detail[:open].include?(key)
  end
end
