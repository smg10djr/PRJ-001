require_relative "../../wms/lib/wms/ontology_query"

# 조회 프로그램은 ONT-06에서 제품(app/wms/lib/wms/ontology_query.rb)으로 옮겼다. 실험은 같은 프로그램을 SQLite 메모리 DB에 이어 쓴다.
class OntologyQuery < Wms::OntologyQuery
  def initialize(db, path = File.join(__dir__, "ontology.yml"))
    super(path) { |sql, binds| db.prepare(sql) { |statement| statement.execute(*binds).to_a } }
  end
end
