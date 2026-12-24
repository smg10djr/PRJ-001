module Ui
  # UI-DESIGN-01: landing page after login, the work status of the MVP pair (ADR-DEV-024: warehouse 1, owner 1).
  # Read only. Like the status tables of the command screens it needs STOCK_READ on that pair; without it nothing is
  # read (nothing to refuse, so no audit row) and only the menu is shown. A database error keeps the menu usable.
  class HomeController < BaseController
    STATUS_SCOPE = [1, 1].freeze

    def show
      @scope = STATUS_SCOPE
      load_status
    rescue ActiveRecord::ActiveRecordError => e
      Rails.logger.error("[wms] #{e.class} (cause: #{e.cause.class})")
      @status = :fault
      render :show, status: :internal_server_error
    end

    private

    def load_status
      warehouse_id, owner_id = STATUS_SCOPE
      @business_day = Wms::BusinessDay.current
      return @status = :denied if Wms::Grants.open_for(principal.user_id, warehouse_id, owner_id, "STOCK_READ").empty?

      pair = { warehouse_id: warehouse_id, owner_id: owner_id }
      @flows = [
        flow("반입", ui_inbound_path, Wms::DashboardQuery::INBOUND, pair) { |key| "inbound_#{key}" },
        flow("적치", ui_putaway_path, Wms::DashboardQuery::PUTAWAY, pair) { |key| "putaway_#{key}" },
        flow("출고", ui_outbound_path, Wms::DashboardQuery::OUTBOUND, pair) { |key| "outbound_#{key}" }
      ]
      paths = { shortage: ui_exceptions_path, failed_check: ui_exceptions_path, hold: ui_holds_path }
      @attention = Wms::DashboardQuery.counts(Wms::DashboardQuery::ATTENTION, **pair).map { |key, item| item.merge(key: key, path: paths.fetch(key)) }
      @products = Wms::DashboardQuery.products(**pair)
      @status = :ready
    end

    # One flow card. Each stage links to the form of that step on the command screen.
    def flow(title, path, stages, pair)
      items = Wms::DashboardQuery.counts(stages, **pair).map { |key, item| item.merge(key: key, path: "#{path}##{yield key}") }
      { title: title, path: path, stages: items, total: items.sum { |i| i[:count] }, max: items.map { |i| i[:count] }.max }
    end
  end
end
