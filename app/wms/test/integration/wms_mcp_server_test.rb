require "test_helper"
require "open3"
require "puma"
require "puma/server"
require_relative "../support/proposal_support"

# LLM-03: the real bin/wms_mcp process, spoken to over stdin and stdout, reading this Rails app over HTTP.
class WmsMcpServerTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include ProposalSupport

  setup { setup_proposals! }

  def with_server(app = Rails.application)
    events = Puma::Events.new
    server = Puma::Server.new(app, events, log_writer: Puma::LogWriter.null, min_threads: 1, max_threads: 2)
    port = server.add_tcp_listener("127.0.0.1", 0).addr[1]
    server.run
    yield port
  ensure
    server&.stop(true)
  end

  # Sends the messages, closes stdin and returns [replies by id, stderr]. Every line of stdout must be a protocol message.
  def talk(port, *calls, token: @tokens["demo-operator"])
    start = [{ id: 0, method: "initialize", params: { protocolVersion: "2025-11-25", capabilities: {}, clientInfo: { name: "test", version: "1" } } },
             { method: "notifications/initialized" }]
    input = (start + calls.each_with_index.map { |call, i| call.merge(id: i + 1) }).map { |m| JSON.generate({ jsonrpc: "2.0" }.merge(m)) }.join("\n")
    out, err, status = Open3.capture3({ "WMS_MCP_TOKEN" => token, "WMS_MCP_PORT" => port.to_s, "RUBYOPT" => nil },
                                      RbConfig.ruby, Rails.root.join("bin", "wms_mcp").to_s, stdin_data: "#{input}\n", chdir: Dir.tmpdir)
    assert status.success?, err
    replies = out.force_encoding("UTF-8").lines.map { |line| JSON.parse(line) }
    assert(replies.all? { |reply| reply["jsonrpc"] == "2.0" })
    [replies.to_h { |reply| [reply["id"], reply] }, err]
  end

  def tool(name, **arguments) = { method: "tools/call", params: { name: name, arguments: arguments } }
  def content(reply) = JSON.parse(reply.dig("result", "content", 0, "text"))

  test "the tool list is exactly six read tools with closed argument lists" do
    replies, = talk(1, { method: "tools/list" })
    tools = replies[1].dig("result", "tools")
    assert_equal %w[arrival_candidates audit_events find_menu proposal_status stock_availability stock_slices], tools.pluck("name").sort
    tools.each do |t|
      assert_equal ["object", false], t["inputSchema"].values_at("type", "additionalProperties"), t["name"]
      assert_equal [true, false], t["annotations"].values_at("readOnlyHint", "destructiveHint")
    end
    assert_equal ["tools"], replies[0].dig("result", "capabilities").keys
  end

  test "each tool reads the real server; links are local screens" do
    row = propose
    before = snapshot
    with_server do |port|
      pair = { warehouse_id: 1, owner_id: 1 }
      replies, err = talk(port, tool("arrival_candidates", **pair, doc_no: "ASN-DEMO-01"), tool("stock_slices", **pair), tool("stock_availability", **pair, product_id: 1),
                          tool("proposal_status", proposal_id: row[:proposal_id]), tool("find_menu", name: "재고"), tool("audit_events", **pair, from: "2026-12-01T00:00:00Z"))
      assert_equal [[@plan_line], "http://localhost:#{port}/ui/inbound"], [content(replies[1])["lines"].pluck("inbound_line_id"), content(replies[1])["wms_url"]]
      assert_equal 3, content(replies[2])["slices"].size
      assert_equal "0.000", content(replies[3])["available_qty"]
      assert_equal ["PENDING", "http://localhost:#{port}/ui/proposals/#{row[:proposal_id]}"], content(replies[4]).values_at("status", "wms_url")
      assert_equal [{ "name" => "재고·가용량", "wms_url" => "http://localhost:#{port}/ui/stock" }], content(replies[5])["menus"]
      assert_equal [true, "DENIED"], [replies[6].dig("result", "isError"), content(replies[6])["error"]]
      refute_includes JSON.generate(replies.values) + err, @tokens["demo-operator"]
      refute_includes JSON.generate(replies.values), row[:request_key]
    end
    assert_equal before.except("auth_audit"), snapshot.except("auth_audit")
    assert_equal ["AUDIT_READ"], audits("DENIED").pluck(:action_code)
  end

  test "arguments that are not in the list, or could change the path, never reach the server" do
    asked = []
    spy = lambda do |env|
      asked << env["REQUEST_URI"]
      [200, { "content-type" => "application/json" }, ["{}"]]
    end
    with_server(spy) do |port|
      id = "p_#{'0' * 32}"
      bad = ["../menus", "#{id}\n", "#{id}/confirm", "p_x"].map { |value| tool("proposal_status", proposal_id: value) }
      bad += [tool("stock_slices", warehouse_id: 1, owner_id: 1, url: "http://example.com"), tool("stock_slices", warehouse_id: 1), tool("stock_slices", warehouse_id: "1", owner_id: 1),
              tool("stock_slices", warehouse_id: 1, owner_id: 1, limit: 21), tool("confirm_proposal", proposal_id: id)]
      replies, = talk(port, *bad, tool("proposal_status", proposal_id: id))
      (1..bad.size).each { |i| assert replies[i]["error"] || replies[i].dig("result", "isError"), bad[i - 1].inspect }
      assert_equal ["/api/v1/mcp/proposals/#{id}"], asked
    end
  end

  test "a wrong token, a stopped server, a redirect and a strange answer are fixed messages" do
    with_server do |port|
      replies, err = talk(port, tool("find_menu"), token: "wrong-token-wrong-token")
      assert_equal "UNAUTHORIZED", content(replies[1])["error"]
      refute_includes JSON.generate(replies.values) + err, "wrong-token"
    end
    replies, = talk(1, tool("find_menu"))
    assert_equal "WMS_UNREACHABLE", content(replies[1])["error"]
    { [302, { "location" => "http://example.com/" }, ["{}"]] => "WMS_BAD_RESPONSE", [200, {}, ["<html>secret"]] => "WMS_BAD_RESPONSE",
      [200, { "content-encoding" => "gzip" }, ["secret"]] => "WMS_BAD_RESPONSE", [200, {}, ["\xFF".b]] => "WMS_BAD_RESPONSE" }.each do |answer, code|
      with_server(->(_env) { answer }) do |port|
        replies, err = talk(port, tool("find_menu"))
        assert_equal code, content(replies[1])["error"]
        refute_includes JSON.generate(replies.values) + err, "secret"
      end
    end
    with_server(->(_env) { [200, {}, [JSON.generate(view_path: "http://example.com/x", ok: 1)]] }) do |port|
      replies, = talk(port, tool("find_menu"))
      assert_equal({ "ok" => 1 }, content(replies[1]))
    end
  end

  test "it does not start without a usable token or port" do
    [{ "WMS_MCP_TOKEN" => "" }, { "WMS_MCP_TOKEN" => "short" }, { "WMS_MCP_TOKEN" => "a" * 20, "WMS_MCP_PORT" => "80/x" }].each do |env|
      out, err, status = Open3.capture3({ "WMS_MCP_PORT" => "3000" }.merge(env), RbConfig.ruby, Rails.root.join("bin", "wms_mcp").to_s, stdin_data: "")
      assert_equal [false, ""], [status.success?, out]
      assert_match(/\A\[wms_mcp\] WMS_MCP_/, err)
    end
  end

  test "one call is one request, also when the answer is lost" do
    asked = 0
    socket = TCPServer.new("127.0.0.1", 0)
    thread = Thread.new do
      loop do
        client = socket.accept
        asked += 1
        client.gets
        client.close
      end
    end
    replies, = talk(socket.addr[1], tool("find_menu"))
    assert_equal ["WMS_UNREACHABLE", 1], [content(replies[1])["error"], asked]
  ensure
    thread&.kill
    socket&.close
  end

  test "a server fault is not described as a wrong input" do
    { [500, "DB_ERROR"] => /내부 오류/, [400, "ID"] => /입력을 확인/, [503, "BUSY"] => /잠시 뒤/ }.each do |(status, code), message|
      with_server(->(_env) { [status, {}, [JSON.generate(error: { code: code })]] }) do |port|
        replies, = talk(port, tool("find_menu"))
        assert_equal code, content(replies[1])["error"]
        assert_match message, content(replies[1])["message"]
      end
    end
  end

  test "an unexpected error leaves only its class on stderr" do
    require Rails.root.join("lib", "wms_mcp", "server").to_s
    assert_equal ["", "[wms_mcp] RuntimeError\n"], capture_io { WmsMcp::Server.report(RuntimeError.new("secret"), { request: "secret" }) }
  end
end
