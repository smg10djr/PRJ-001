module Ui
  # Demo access is loopback-only. Individual accounts also accept HTTPS.
  class BaseController < ApplicationController
    # prepend: the 404 for a closed dev login must come before allow_browser (a 406 would show the path exists, R-03).
    prepend_before_action :require_dev_login!
    before_action :require_login!
    before_action :require_master_columns!
    after_action :record_screen
    # Screens show stock, evidence and audit rows: keep them out of the browser cache (R-04). The layout adds the
    # matching turbo-cache-control meta for Turbo's own snapshot cache.
    after_action { response.headers["Cache-Control"] = "no-store" }

    private

    def record_screen
      return unless principal && request.get? && response.successful? && request.format.html?
      return if %w[search lookup sessions].include?(controller_name) || request.headers["X-Sec-Purpose"] == "prefetch"

      key = controller_name == "system" ? "system/#{request.path_parameters[:page] || 'users'}" : controller_name.tr("_", "-")
      Wms::SystemActivity.record(:visits, principal.user_id, key)
    end

    # UI-LOOKUP-01: the `lookup:` of a field that is chosen in the lookup window. The name of the chosen number is read only with STOCK_READ
    # on the pair. stopped: a search condition also finds masters that are no longer used.
    def lookup_for(kind, value, pair: STATUS_PAIR, stopped: false)
      { url: ui_lookup_path(kind: kind, **pair, **(stopped ? { stopped: 1 } : {})), text: (lookup_text(kind, value, pair) if value.present?) }
    end

    def lookup_text(kind, value, pair = STATUS_PAIR)
      (@lookup_texts ||= {})[[kind, value.to_s, pair]] ||=
        Wms::Grants.open_for(principal.user_id, *pair.values, "STOCK_READ").any? ? Wms::MasterQuery.lookup_name(kind, value, **pair) : value.to_s
    end

    attr_reader :principal
    helper_method :lookup_for, :lookup_text, :principal, :nav_links, :can_post?, :shell_status, :system_catalog, :system_page_path

    NAV = [["반입", :ui_inbound_path], ["적치", :ui_putaway_path], ["출고", :ui_outbound_path], ["보류", :ui_holds_path], ["예외 처리", :ui_exceptions_path], ["재고·가용량", :ui_stock_path], ["기준정보", :ui_masters_path], ["실사 증빙", :ui_count_evidences_path], ["감사 이벤트", :ui_audit_events_path], ["업무일", :ui_business_day_path], ["시나리오", :ui_scenarios_path]].freeze

    def system_page_path(key)
      @account_admin = Wms::GlobalAuthority.account_admin?(principal.user_id) unless defined?(@account_admin)
      @account_admin ? ui_system_path(key) : ui_my_system_path(key)
    end

    def nav_links
      @nav_links ||= begin
        closed = closed_paths # read once per page, not once per menu item (UI-PERF-01)
        available = NAV.map { |label, helper| [label, public_send(helper)] }.reject { |_label, path| closed.include?(path) }
        links = system_catalog.links(available + proposal_link)
        links << ["시스템관리", ui_system_path]
        links
      end
    end

    # The pair of the MVP (ADR-DEV-024) that the menu numbers and the home page are about.
    STATUS_PAIR = { warehouse_id: 1, owner_id: 1 }.freeze

    # UI-DESIGN-01: numbers of the menu, the alerts of the bell and the site card, read once per page. Needs STOCK_READ on
    # the pair (nothing to refuse, so no audit row); nil without it or on a database error, and the menu stays usable.
    def shell_status
      return @shell_status if defined?(@shell_status)

      @shell_status = if Wms::Grants.open_for(principal.user_id, *STATUS_PAIR.values, "STOCK_READ").any?
                        { inbound: Wms::DashboardQuery.inbound(**STATUS_PAIR), outbound: Wms::DashboardQuery.outbound(**STATUS_PAIR), alerts: Wms::DashboardQuery.alerts(**STATUS_PAIR),
                          site: Wms::DashboardQuery.site(**STATUS_PAIR), business_day: Wms::BusinessDay.current }
                      end
    rescue ActiveRecord::ActiveRecordError => e
      Rails.logger.error("[wms] #{e.class} (cause: #{e.cause.class})")
      @shell_status = nil
    end

    # Screens that refuse the whole page without a permission. The other screens stay in the menu: they also show
    # status tables (or the current business day) to users who cannot post. Opening the path still checks and audits.
    def closed_paths
      gated = [ui_count_evidences_path, ui_audit_events_path]
      gated.reject { |path| Wms::SystemCatalog::SCREENS.fetch(path)[:actions].any? { |action| Wms::Grants.any_open?(principal.user_id, action) } }
    rescue ActiveRecord::ActiveRecordError
      []
    end

    # Whether the user holds a grant for the step's action on any pair. Without one the form is shown with its button
    # disabled; the engine still checks the pair that was typed.
    def can_post?(step_definition)
      Wms::Grants.any_open?(principal.user_id, step_definition[:gateway].to_s.upcase)
    end

    # LLM-02: the menu exists only while proposals are on. The number is how many of the user's own proposals are
    # waiting; whether one can be confirmed is decided on its page. The menu is also part of the fault page, so a database error leaves out the number, not the page.
    def proposal_link
      return [] unless Wms::LlmPropose.enabled?

      count = begin
        Wms::Proposals.live_count(principal.user_id)
      rescue ActiveRecord::ActiveRecordError
        nil
      end
      [["AI 제안#{" (#{count})" if count}", ui_proposals_path]]
    end

    def require_dev_login!
      return if Wms::DevLogin.personal? && (request.ssl? || Wms::DevLogin.loopback?(request.remote_addr))
      return if Wms::DevLogin.enabled? && Wms::DevLogin.loopback?(request.remote_addr)

      render plain: "Not Found", status: :not_found
    end

    # MST-01: a demo database made before ADR-DEV-034 has to be extended once; the screens read the new columns.
    def require_master_columns!
      return if Wms::MasterInstall.installed?

      render plain: "기준정보 DB 설치가 필요합니다. 서버를 끄고 app/wms 에서 ruby bin/rails wms:masters:install 을 실행한 뒤 다시 켜세요.", status: :service_unavailable
    end

    def system_catalog = @system_catalog ||= Wms::SystemCatalog.new(principal.user_id)

    def require_login!
      @principal = Wms::DevLogin.principal_for(session, request_id: request.request_id)
      if @principal
        path = "/ui/#{controller_name.tr('_', '-')}"
        begin
          head :forbidden if Wms::SystemCatalog::SCREENS.key?(path) && !system_catalog.accessible?(path)
        rescue ActiveRecord::ActiveRecordError
          render plain: "화면 접근 권한을 확인할 수 없습니다.", status: :internal_server_error
        end
        return
      end

      Wms::DevLogin.end_session!(session)
      redirect_to ui_login_path
    end
  end
end
