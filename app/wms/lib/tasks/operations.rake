namespace :wms do
  desc "Add system tables to PostgreSQL WMS with master columns"
  task install_pg_system: :environment do
    db = Wms::Sql.conn
    abort "PostgreSQL WMS required" unless db.adapter_name == "PostgreSQL" && Wms::MasterInstall.installed?
    db.transaction { db.raw_connection.exec(Wms::EngineSchema::DIR.parent.join("db_pg/19_system.sql").read(encoding: "UTF-8")) }
  end

  desc "Add daily/monthly balances on a fresh PostgreSQL 19 database"
  task install_quantities: :environment do
    BusinessEngine::QuantityClose.install!(Wms::Sql.conn)
  end

  desc "Back up and extend legacy shortage history"
  task upgrade_shortage: :environment do
    puts Wms::ShortageUpgrade.call
  end

  desc "Set or rotate a local user password (WMS_SUBJECT, WMS_PASSWORD_FILE_PATH)"
  task password: :environment do
    require "io/console"
    subject = ENV.fetch("WMS_SUBJECT")
    path = File.expand_path(ENV["WMS_PASSWORD_FILE"].presence || ENV.fetch("WMS_PASSWORD_FILE_PATH"))
    abort "Store credentials outside the application" if path.downcase.start_with?(Rails.root.join("../..").expand_path.to_s.downcase)
    abort "Unknown account" unless Wms::Sql.value("SELECT 1 FROM wms_user WHERE issuer=? AND subject=? AND status='ACTIVE'", Wms::DevLogin::ISSUER, subject)
    secret = IO.console.getpass("Password (15+ characters, up to 72 bytes) ")
    abort "Invalid password" unless secret.length >= 15 && secret.bytesize <= 72 && secret == IO.console.getpass("Repeat password ")
    File.open("#{path}.lock", "w", 0600) do |lock|
      lock.flock(File::LOCK_EX)
      hashes = File.exist?(path) ? JSON.parse(File.read(path, encoding: "UTF-8")) : {}
      hashes[subject] = BCrypt::Password.create(secret, cost: 12).to_s
      File.open("#{path}.new", "wx", 0600) { |file| file.write(JSON.generate(hashes)) }
      File.rename("#{path}.new", path)
    end
  end
end
