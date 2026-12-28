# ONT-05 비교용 MCP 서버. AI에게 주는 도구만 방식마다 다르다. 모두 조회 전용이다.
#   existing: 실제 WMS의 조회 도구(app/wms/lib/wms_mcp). 임시 WMS 서버에 묻는다
#   ontology: 지도 보기와 조회, 도구 두 개
#   sql:      테이블 구조 보기와 읽기 전용 SQL, 도구 두 개. 비교용이며 제품에는 넣지 않는다
Encoding.default_external = Encoding::UTF_8
Encoding.default_internal = nil
ENV["BUNDLE_GEMFILE"] = File.expand_path("../../wms/Gemfile", __dir__)
require "bundler/setup"
require "bigdecimal"
require_relative "../../wms/lib/wms_mcp/server"

module Ont05
  ROWS = 100
  module_function

  def tool(name, description, properties = {}, required = [], &call)
    WmsMcp::Server.define(name, description, properties, required, read_only_hint: true, idempotent_hint: true) do |arguments|
      WmsMcp::Server.text(call.call(arguments))
    rescue StandardError => e
      WmsMcp::Server.text({ error: e.message }, error: true)
    end
  end

  def server(tools, instructions) = MCP::Server.new(name: "wms", version: "1", instructions: instructions, capabilities: { tools: {} }, tools: tools)

  def existing
    client = WmsMcp::Client.from_env(ENV)
    reads = WmsMcp::Server::TOOLS.except("proposal_status")
    server(reads.map { |name, spec| WmsMcp::Server.read_tool(client, name, *spec) }, WmsMcp::Server::INSTRUCTIONS)
  end

  def ontology
    require_relative "ontology_tools"
    server(OntologyTools.build(method(:tool)), OntologyTools::INSTRUCTIONS)
  end

  def sql
    require_relative "../ont03/demo"
    db = Ont03Demo.open
    server([
      tool("db_schema", "WMS 데이터베이스(SQLite)의 테이블과 뷰 정의를 모두 보여 줍니다.") do
        db.execute("SELECT sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite%' ORDER BY type, name").flatten.join("\n")
      end,
      tool("db_query", "SELECT 문 하나를 실행합니다. 읽기 전용이며 최대 #{ROWS}줄을 돌려줍니다.", { sql: { type: "string" } }, ["sql"]) do |arguments|
        db.prepare(arguments[:sql]) do |statement|
          found = statement.execute.first(ROWS + 1)
          { columns: statement.columns, rows: found.first(ROWS), more: found.size > ROWS }
        end
      end
    ], "WMS 데이터베이스를 읽기 전용으로 조회하는 도구입니다. 먼저 db_schema로 구조를 확인하세요.")
  end
end

arm = ARGV.fetch(0)
abort "existing, ontology, sql 중 하나" unless %w[existing ontology sql].include?(arm)
MCP::Server::Transports::StdioTransport.new(Ont05.public_send(arm)).open
