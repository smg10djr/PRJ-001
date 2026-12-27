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

  # MST-01 (ADR-DEV-034).
  namespace :masters do
    desc "Add the master data columns to an existing demo database (backup first; does nothing when they are there)."
    task install: :environment do
      backup = Wms::MasterInstall.call
      puts backup == :already ? "master data columns are already there: nothing to do" : "master data columns added. backup: #{backup}"
      puts "demo-manager now has the MASTER_MANAGER role" if Rails.env.development? && Wms::Demo.grant_master_manager!
    rescue Wms::MasterInstall::Refused => e
      abort "install refused: #{e.message}"
    end
  end

  # LLM-01 (ADR-DEV-025).
  namespace :llm do
    desc "Add the llm_proposal table to an existing demo database (backup first; does nothing when it is there)."
    task install: :environment do
      result = Wms::LlmSchemaInstall.call
      puts result[:status] == :already ? "llm_proposal is already there: nothing to do" : "llm_proposal added. backup: #{result[:backup]}"
    rescue Wms::LlmSchemaInstall::Refused => e
      abort "install refused: #{e.message}"
    end

    desc "Print one random MCP token and its hash. Neither is saved: rake wms:llm:token[demo-operator]"
    task :token, [:subject] do |_task, args|
      require "securerandom"
      require "digest"
      require "json"
      token = SecureRandom.urlsafe_base64(32)
      puts "token (MCP client environment only): #{token}"
      puts "WMS_LLM_TOKENS=#{JSON.generate((args[:subject] || 'demo-operator') => Digest::SHA256.hexdigest(token))}"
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
