module Ui
  # SCN-01: what the engine can run. Reads the approved scenario definitions only: no stock, owner or document values, so
  # every signed-in user may open it. Nothing here runs a scenario; the links go to the screens that do.
  class ScenariosController < BaseController
    rescue_from ActiveRecord::ActiveRecordError, with: :scenario_fault

    def index
      @scenarios = Wms::ScenarioCatalog.all
    end

    def show
      @scenario = Wms::ScenarioCatalog.find(params[:id])
      return render("ui/scenarios/missing", status: :not_found) unless @scenario

      @screen = Wms::ScenarioCatalog.screen(@scenario.code)
      @roles = Wms::ScenarioCatalog.roles(@scenario.code)
      @permitted = @roles.any? && Wms::Grants.any_role?(principal.user_id, @roles)
    end

    private

    def scenario_fault(error)
      Rails.logger.error("[wms] #{error.class} (cause: #{error.cause.class})")
      render "ui/shared/fault", status: :internal_server_error
    end
  end
end
