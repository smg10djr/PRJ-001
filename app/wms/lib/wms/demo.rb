module Wms
  # MVP S0 (ADR-DEV-024). Demo-only seed for the browser MVP. Not a production path: it runs only in the development
  # environment on an empty database.
  module Demo
    class SetupRefused < StandardError; end

    SCOPE = [1, 1].freeze # warehouse 1, owner 1 of the lab master data (03_masters.sql)
    ADMIN = "demo-admin".freeze
    # M3: three bundles made of existing roles. roles.rb is not changed; later slices add their roles here.
    BUNDLES = {
      "demo-operator" => %w[INBOUND RECEIVER RETURNER PUTAWAY OUTBOUND PICKER SHIPPER HOLDER VIEWER COUNTER COUNT_EXECUTOR LOSS_EXECUTOR],
      "demo-manager" => %w[INBOUND RECEIVER RETURNER PUTAWAY OUTBOUND PICKER SHIPPER HOLDER VIEWER AUDITOR DAY_MANAGER
                          SUPERVISOR CANCELLER ORDER_CANCELLER EXCEPTION_MANAGER MASTER_MANAGER], # ADR-DEV-027: approves counts, so holds neither COUNTER nor COUNT_EXECUTOR nor LOSS_EXECUTOR
      "demo-viewer" => %w[VIEWER]
    }.freeze

    class << self
      # M3. Builds the engine tables in an EMPTY development database and adds the demo users.
      # Returns { subject => user_id } for the three bundle users.
      def setup!(env: Rails.env, connection: ActiveRecord::Base.connection)
        raise SetupRefused, "only the development environment can be seeded" unless env.to_s == "development"
        raise SetupRefused, "database is not empty; delete the SQLite file first" unless EngineSchema.empty?(connection)

        EngineSchema.load!(connection)
        seed_users!
      end

      # Demo users through the normal account services, so every row has its audit row (USER_CREATED, GRANTED).
      # The bootstrap admin gets global account authority only inside this call, in this process.
      def seed_users!
        admin = Bootstrap.call(issuer: DevLogin::ISSUER, subject: ADMIN, scopes: [SCOPE]).admin_user_id
        with_account_admin(ADMIN) do
          BUNDLES.to_h do |subject, roles|
            id = UserAdmin.create_user!(admin, issuer: DevLogin::ISSUER, subject: subject)
            roles.each { |role| UserAdmin.grant!(admin, user_id: id, warehouse_id: SCOPE[0], owner_id: SCOPE[1], role: role) }
            [subject, id]
          end
        end
      end

      # ADR-DEV-034: gives the role to the manager of a demo database made before it. true when it was given now.
      def grant_master_manager!
        id = ->(subject) { Sql.value("SELECT user_id FROM wms_user WHERE issuer=? AND subject=? AND status='ACTIVE'", DevLogin::ISSUER, subject) }
        admin, manager = id.(ADMIN), id.("demo-manager")
        return false unless admin && manager && Grants.open_for(manager, *SCOPE, "MASTER_WRITE").none?

        with_account_admin(ADMIN) { UserAdmin.grant!(admin, user_id: manager, warehouse_id: SCOPE[0], owner_id: SCOPE[1], role: "MASTER_MANAGER") }
        true
      end

      private

      def with_account_admin(subject)
        config = Rails.configuration.x.wms
        saved = config.account_admins
        config.account_admins = [[DevLogin::ISSUER, subject]]
        yield
      ensure
        config.account_admins = saved
      end
    end
  end
end
