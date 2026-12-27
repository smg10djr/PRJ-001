module Ui
  # UI-DESIGN-01: landing page after login, the work status of the MVP pair, laid out like app/labs/ui_design.
  # Read only. Without STOCK_READ on the pair nothing is read and only the menu is usable.
  class HomeController < BaseController
    def show
      @announcements = Wms::SystemDirectory.published
      return @state = :denied if Wms::Grants.open_for(principal.user_id, *STATUS_PAIR.values, "STOCK_READ").empty?

      @status = shell_status or return fault
      @zones = Wms::DashboardQuery.zones(**STATUS_PAIR)
      @hours = Wms::RecentWork.hourly(**STATUS_PAIR)
      @recent = Wms::RecentWork.recent(**STATUS_PAIR, user_id: principal.user_id)
      @state = :ready
    rescue ActiveRecord::ActiveRecordError => e
      Rails.logger.error("[wms] #{e.class} (cause: #{e.cause.class})")
      fault
    end

    private

    def fault
      @state = :fault
      render :show, status: :internal_server_error
    end
  end
end
