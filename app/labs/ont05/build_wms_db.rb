# ONT-05 A 방식용 임시 WMS DB. 연습용 데이터를 실제 WMS 구조에 넣고 조회 권한이 있는 사용자를 만든다.
# 실행: run.rb가 DATABASE_URL을 임시 파일로 정한 뒤 bin/rails runner로 부른다. 시연 DB에는 쓰지 않는다.
require_relative "../ont03/demo"

connection = ActiveRecord::Base.connection
path = connection.pool.db_config.database.to_s
abort "임시 DB가 아닙니다: #{path}" unless File.basename(path) == "ont05_wms.sqlite3" && Wms::EngineSchema.empty?(connection)

raw = connection.raw_connection
load_sql = ->(name) { raw.execute_batch(File.read(Wms::EngineSchema::DIR.join("#{name}.sql"), encoding: "UTF-8")) }
# 03_masters(견본 기준정보) 대신 연습용 데이터를 넣는다. 18은 있는 상품의 화주를 채우므로 데이터 다음에 실행한다.
(Wms::EngineSchema::FILES - %w[03_masters 18_master_data]).each(&load_sql)
raw.execute_batch("insert into be_period values ('#{Ont03Demo::TODAY}','OPEN');")
raw.execute_batch(Ont02Demo::DATA_SQL)
raw.execute_batch(Ont03Demo::DATA_SQL)
load_sql.call("18_master_data")
raw.execute_batch(Wms::SystemInstall.ddl)
Wms::EngineSchema.reset_models!

Rails.configuration.x.wms.account_admins = [[Wms::DevLogin::ISSUER, "demo-admin"]]
admin = Wms::Bootstrap.call(issuer: Wms::DevLogin::ISSUER, subject: "demo-admin", scopes: Ont03Demo::SCOPE).admin_user_id
user = Wms::UserAdmin.create_user!(admin, issuer: Wms::DevLogin::ISSUER, subject: "demo-manager")
Wms::Demo::BUNDLES["demo-manager"].each { |role| Wms::UserAdmin.grant!(admin, user_id: user, warehouse_id: 1, owner_id: 10, role: role) }
puts "ready"
