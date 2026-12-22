require "date"

module Wms
  # MVP S0 (ADR-DEV-024). Demo-only settings and seed for the browser MVP. Nothing here is a production path:
  # the business day override needs the dev login (which refuses to boot in production), and the seed runs only in
  # the development environment on an empty database.
  module Demo
    class BootRefused < StandardError; end
    class SetupRefused < StandardError; end

    DAY_FORMAT = /\A\d{4}-\d{2}-\d{2}\z/
    SCOPE = [1, 1].freeze # warehouse 1, owner 1 of the lab master data (03_masters.sql)
    ADMIN = "demo-admin".freeze
    # M3: three bundles made of existing roles. roles.rb is not changed; later slices add their roles here.
    BUNDLES = {
      "demo-operator" => %w[INBOUND RECEIVER RETURNER PUTAWAY OUTBOUND PICKER SHIPPER HOLDER VIEWER],
      "demo-manager" => %w[INBOUND RECEIVER RETURNER PUTAWAY OUTBOUND PICKER SHIPPER HOLDER VIEWER AUDITOR],
      "demo-viewer" => %w[VIEWER]
    }.freeze

    class << self
      # M1. WMS_BUSINESS_DAY (YYYY-MM-DD) replaces the business day provider in demo mode only.
      # Returns nil when the value is absent (keep the default provider). Raises BootRefused when the value is set
      # without the dev login or is not a real calendar date. The value is server configuration, never a request (E1).
      def business_day_provider(value:, dev_login:)
        return nil if value.nil? || value.empty?
        raise BootRefused, "WMS_BUSINESS_DAY is accepted only with WMS_DEV_LOGIN=1 (demo mode)" unless dev_login == true
        raise BootRefused, "WMS_BUSINESS_DAY must be a date written YYYY-MM-DD" unless real_date?(value)

        day = value.dup.freeze
        -> { day }
      end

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

      private

      def real_date?(value)
        return false unless value.match?(DAY_FORMAT)

        Date.iso8601(value)
        true
      rescue Date::Error
        false
      end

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
