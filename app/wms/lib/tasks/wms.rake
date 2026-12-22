namespace :wms do
  namespace :db do
    desc "Build the engine tables (app/prj001/db/*.sql) in an EMPTY database. Includes lab master data."
    task setup_lab: :environment do
      FileUtils.mkdir_p(Rails.root.join("storage"))
      abort "Database is not empty. Delete the SQLite file first." unless Wms::EngineSchema.empty?

      Wms::EngineSchema.load!
      puts "Engine tables created in #{ActiveRecord::Base.connection_db_config.database}"
    end
  end

  namespace :demo do
    desc "MVP demo (ADR-DEV-024): engine tables + lab masters + demo users in an EMPTY development database."
    task setup: :environment do
      FileUtils.mkdir_p(Rails.root.join("storage"))
      users = Wms::Demo.setup!
      puts "Demo database ready: #{ActiveRecord::Base.connection_db_config.database}"
      users.each { |subject, id| puts "  #{subject} (user_id #{id}): #{Wms::Demo::BUNDLES.fetch(subject).join(', ')}" }
      puts "Log in at http://localhost:3000/ui/login with one of the names above and WMS_DEV_LOGIN_SECRET."
    rescue Wms::Demo::SetupRefused => e
      abort "demo setup refused: #{e.message}"
    end
  end
end
