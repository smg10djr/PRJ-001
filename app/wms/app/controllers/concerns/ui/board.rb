module Ui
  # UI-DESIGN-02: list and detail panel of a command screen (inbound, putaway, outbound, holds, exceptions). The screen reads warehouse 1, owner 1
  # (ADR-DEV-024) and only with STOCK_READ on it; without it nothing is read and the plain command forms are shown.
  # Commands are not run here: each controller keeps its fixed POST paths.
  #
  # The including controller defines STEPS, TABS, VERBS (the forms of the panel, in step order), NEW_STEPS (the forms of
  # the register dialog; empty when the screen registers nothing), HIDDEN_FIELDS (values taken from the selected line) and the methods of the "hooks" part below.
  module Board
    extend ActiveSupport::Concern

    VIEWS = { "work" => "작업", "stock" => "재고", "log" => "이력" }.freeze
    STATUS_SCOPE = [1, 1].freeze

    included do
      helper_method :board_filters, :filter_fields, :board_route, :status_scope, :board_path, :candidates, :available_steps, :panel_form, :form_for_step, :board_tabs, :board_views, :board_verbs,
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

    # UI-DESIGN-05: the search conditions of this request. A condition with a list of options takes those values only.
    def board_filters
      @board_filters ||= filter_fields.filter_map do |field|
        value = params[field[:name]].to_s.strip.first(50)
        next if value.empty? || (field[:options] && !field[:options].key?(value))

        [field[:name], value]
      end.to_h
    end

    def pair = { warehouse_id: STATUS_SCOPE[0], owner_id: STATUS_SCOPE[1] }

    # @rows is nil without STOCK_READ.
    def load_board
      @hints = Wms::MasterHints.all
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

    # The candidate the form works on: the one picked in the link, otherwise the first.
    def chosen_candidate(step)
      list = candidates(step)
      list.find { |c| c[:pick].to_s == params[:pick].to_s } || list.first || {}
    end

    def plain(qty) = qty && qty.to_s("F").delete_suffix(".0")

    # Component arguments of one form in the panel or in the register dialog. After a failure the posted values stay (E3).
    def panel_form(step)
      definition = step_definition(step)
      failed = @errors.key?(step)
      chosen = new_steps.include?(step) ? {} : chosen_candidate(step)
      values = new_steps.include?(step) ? new_values(step) : panel_values(step, chosen)
      values = values.merge(scope_values)
      fields = step_fields(definition).map do |f|
        value = failed ? params[f[:name]] : values[f[:name]]&.to_s
        { name: f[:name], label: f[:label], required: f.fetch(:required, true), hidden: hidden_field?(f, value),
          hint: f[:pick] ? nil : hint_for(f), value: value, options: (field_options(f, value) if f[:slice]) }
      end
      note = chosen[:open_qty] && "처리 가능 #{Wms::Qty.short(chosen[:open_qty])}"
      { id: "#{controller_name}_#{step}", title: board_verbs.fetch(step, definition[:title]), action: public_send("ui_#{controller_name}_#{step}_path", board_filters),
        request_key: @keys[step] || SecureRandom.uuid, fields: fields, error: @errors[step], submit: board_verbs.fetch(step, "등록"),
        locked: !can_post?(definition), compact: true, note: note }
    end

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
    # A step that is open for the line but has no form on this screen may still be shown as waiting.
    def work_open?(key) = @detail[:open].include?(key)
  end
end
