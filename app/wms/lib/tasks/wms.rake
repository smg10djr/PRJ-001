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
end
