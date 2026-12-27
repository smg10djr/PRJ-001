module Ui
  class SystemController < BaseController
    before_action :require_admin, except: :mine
    before_action :require_system_page
    ERRORS = {
      "CYCLE" => "상위 부서가 순환하지 않도록 선택하세요.", "DEPT_USED" => "소속 사용자와 사용 중인 하위 부서를 먼저 이동하세요.",
      "DEPARTMENT" => "사용 중인 부서를 선택하세요.", "SELECT" => "이동할 항목을 선택하세요.",
      "SELF_ADMIN" => "자신의 계정이나 권한은 변경할 수 없습니다.", "USER_EXISTS" => "이미 등록된 사용자입니다.",
      "GRANT_EXISTS" => "이미 부여한 권한입니다.", "IN_USE" => "연결된 그룹 또는 사용자를 먼저 해제하세요.",
      "CATEGORY" => "코드 그룹을 먼저 등록하세요.", "USER_STATE" => "계정 상태를 확인하세요.",
      "RESERVED" => "예약된 계정은 사용할 수 없습니다.", "DENIED" => "관리 권한이 없습니다."
    }.freeze
    # Names for the reader. The numbers stay the keys; one without a name falls back to the number.
    SCOPE_NAMES = "COALESCE(NULLIF(w.warehouse_code,''),CAST(x.warehouse_id AS TEXT)) AS warehouse,COALESCE(NULLIF(o.name,''),NULLIF(o.party_code,''),CAST(x.owner_id AS TEXT)) AS owner".freeze
    SCOPE_JOINS = "LEFT JOIN warehouse w ON w.warehouse_id=x.warehouse_id LEFT JOIN party o ON o.party_id=x.owner_id".freeze

    def show
      @pages = Wms::SystemAdmin::PAGES
      @catalog = system_catalog
      @teams = Wms::Sql.all("SELECT t.*,count(m.user_id) AS members FROM sys_team t LEFT JOIN sys_member m ON m.team_id=t.id GROUP BY t.id ORDER BY t.name")
      @team = selected(@teams, :id, :team_id)
      if %w[users departments].include?(@page)
        @departments = Wms::Sql.all(<<~SQL)
          SELECT d.*,p.name AS parent_name,count(s.user_id) AS staff FROM sys_department d
          LEFT JOIN sys_department p ON p.code=d.parent LEFT JOIN sys_staff s ON s.department=d.code GROUP BY d.code ORDER BY d.code
        SQL
      end
      if %w[users members scopes effective logins visits notices].include?(@page)
        @users = Wms::Sql.all(<<~SQL, Wms::UserAdmin::RESERVED_ISSUER)
          SELECT u.user_id,u.issuer,u.subject,u.status,p.label,p.restricted,s.department,d.name AS department_name FROM wms_user u
          LEFT JOIN sys_profile p ON p.user_id=u.user_id LEFT JOIN sys_staff s ON s.user_id=u.user_id
          LEFT JOIN sys_department d ON d.code=s.department WHERE u.issuer<>? ORDER BY u.user_id
        SQL
        @user = selected(@users, :user_id, :user_id)
        @names = @users.to_h { |u| [u[:user_id], [u[:subject], u[:label].presence, "##{u[:user_id]}"].compact.join(" · ")] }
      end
      @pairs = BusinessEngine::BusinessDays.scopes.map { |s| "#{s[:warehouse_id]}:#{s[:owner_id]}" } if %w[members scopes].include?(@page)
      case @page
      when "members", "permissions"
        @group = Wms::SystemGroups.new(principal.user_id, @team[:id]) if @team
        if @page == "members"
          @members = @group&.members || []
          @pairs |= @members.map { |m| "#{m[:warehouse_id]}:#{m[:owner_id]}" }
          @pair = @pairs.include?(params[:pair]) ? params[:pair] : @pairs.first
        end
      when "notices"
        @notices = Wms::Sql.all("SELECT * FROM sys_notice ORDER BY changed_at DESC,id DESC")
      when "logins", "visits"
        @activity = Wms::SystemActivity.latest(@page.to_sym)
      when "scopes", "effective"
        load_grants if @user
      when "codes"
        @codes = Wms::Sql.all("SELECT * FROM sys_code ORDER BY category,code<>'',position,code")
        @categories = @codes.select { |c| c[:code].empty? }
        @category = selected(@categories, :category, :category)
      when "history"
        @offset = params[:offset].to_s.to_i.clamp(0, 10_000_000)
        @events = Wms::Sql.all(<<~SQL, @offset)
          SELECT occurred_at,actor_id,operation,target FROM sys_event WHERE operation NOT IN ('create','enable','disable','grant','revoke')
          UNION ALL
          SELECT occurred_at,actor_id,kind,printf('사용자 %d · %s',checked_user_id,
            CASE WHEN grant_id IS NULL THEN '' ELSE printf('%d:%d · %s',warehouse_id,owner_id,reason_code) END)
          FROM auth_audit WHERE kind IN ('USER_CREATED','USER_DISABLED','USER_ENABLED','GRANTED','REVOKED')
          ORDER BY occurred_at DESC,actor_id,operation,target LIMIT 51 OFFSET ?
        SQL
      end
    end

    # Personal views never accept a target user, team or scope from the request.
    def mine
      id = principal.user_id
      @pages = Wms::SystemAdmin::PAGES
      case @page
      when "users", "departments"
        @profile = Wms::Sql.one(<<~SQL, id)
          SELECT u.subject,p.label,d.name AS department FROM wms_user u
          LEFT JOIN sys_profile p ON p.user_id=u.user_id
          LEFT JOIN sys_staff s ON s.user_id=u.user_id
          LEFT JOIN sys_department d ON d.code=s.department WHERE u.user_id=?
        SQL
      when "groups", "members", "permissions", "scopes", "effective", "menus", "programs"
        @user = { user_id: id, status: "ACTIVE" }
        load_grants
        @menus = @visible_paths.map do |path|
          @access.menu(path).merge(path: path, description: @access.program(path)[:description])
        end
      when "codes"
        @codes = Wms::Sql.all(<<~SQL)
          SELECT c.code,c.label,g.label AS category FROM sys_code c
          JOIN sys_code g ON g.category=c.category AND g.code='' AND g.enabled=1
          WHERE c.enabled=1 AND c.code<>'' ORDER BY g.position,g.category,c.position,c.code
        SQL
      when "notices"
        @notices = Wms::SystemDirectory.published
      when "logins", "visits"
        @names = { id => principal.subject }
        @activity = Wms::SystemActivity.latest(@page.to_sym).select { |row| row[:user_id] == id }
      when "history"
        @history = Wms::Sql.all(<<~SQL, id)
          SELECT x.occurred_at,x.kind,#{SCOPE_NAMES} FROM auth_audit x #{SCOPE_JOINS}
          WHERE x.checked_user_id=? AND x.kind IN ('USER_CREATED','USER_DISABLED','USER_ENABLED','GRANTED','REVOKED')
          ORDER BY x.occurred_at DESC,x.audit_id DESC LIMIT 50
        SQL
      end
    end

    def update
      flash.delete(:alert)
      flash.delete(:notice)
      Wms::SystemAdmin.new(principal.user_id, params).save!(@page)
      redirect_to return_path, notice: "저장했습니다.", status: :see_other
    rescue Wms::ServiceError => e
      redirect_to return_path, alert: ERRORS.fetch(e.message, "입력값과 대상의 현재 상태를 확인하세요."), status: :see_other
    rescue ActiveRecord::RecordNotUnique
      redirect_to return_path, alert: "이미 등록된 항목입니다.", status: :see_other
    end

    private

    def require_admin
      head :forbidden unless Wms::GlobalAuthority.account_admin?(principal.user_id)
    end

    def require_system_page
      @page = request.path_parameters[:page] || "users"
      return head :not_found unless Wms::SystemAdmin::PAGES.key?(@page)
      render plain: "시스템관리 DB 설치가 필요합니다.", status: :service_unavailable unless Wms::SystemCatalog.installed? && Wms::Sql.conn.table_exists?("sys_notice")
    end

    def return_path
      ui_system_path(@page, params.permit(:team_id, :user_id, :pair, :category).to_h)
    end

    def selected(rows, key, param)
      rows.find { |row| row[key].to_s == params[param] } || rows.first
    end

    def load_grants
      id = @user[:user_id]
      @grants = Wms::Sql.all(<<~SQL, id)
        SELECT x.*,s.grant_id AS managed,#{SCOPE_NAMES} FROM scope_grant x LEFT JOIN sys_managed s ON x.grant_id=s.grant_id
        #{SCOPE_JOINS} WHERE x.user_id=? AND x.revoked_at IS NULL ORDER BY x.warehouse_id,x.owner_id,x.role_code
      SQL
      @memberships = Wms::Sql.all("SELECT t.name,#{SCOPE_NAMES} FROM sys_member x JOIN sys_team t ON t.id=x.team_id #{SCOPE_JOINS} WHERE x.user_id=?", id)
      @access = Wms::SystemCatalog.new(id)
      @global = Wms::GlobalAuthority.account_admin?(id)
      @visible_paths = Wms::SystemCatalog::SCREENS.keys.select { |path| @access.accessible?(path) }
      @visible_paths.delete("/ui/proposals") unless Wms::LlmPropose.enabled?
      @visible_paths.delete("/ui/audit-events") unless Wms::Grants.any_open?(id, "AUDIT_READ")
      @visible_paths.delete("/ui/count-evidences") unless Wms::SystemCatalog::SCREENS["/ui/count-evidences"][:actions].any? { |a| Wms::Grants.any_open?(id, a) }
      @visible_paths.clear unless @user[:status] == "ACTIVE"
    end
  end
end
