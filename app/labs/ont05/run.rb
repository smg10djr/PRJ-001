# ONT-05 비교 실행. 같은 모델, 같은 안내문, 같은 질문을 세 방식으로 묻고 답을 기록한다.
#   app/wms에서: bundle exec ruby -Eutf-8:utf-8 ../labs/ont05/run.rb 질문파일 결과파일.jsonl [횟수] [동시 실행 수] [질문 번호,...]
# 이미 기록된 실행은 건너뛰므로 중간에 멈춰도 이어서 할 수 있다. 질문 파일의 정답은 AI에게 보내지 않는다.
require "digest"
require "json"
require "open3"
require "securerandom"
require "socket"
require "tmpdir"
require "yaml"

MODEL = "claude-sonnet-5-6".freeze
ARMS = %w[existing ontology sql].freeze
PROMPT = <<~TEXT.freeze
  당신은 물류센터 WMS의 업무 비서입니다. 현장 직원의 질문에 한국어로 짧게 답하세요.
  오늘은 2026-12-28입니다. 이 사용자는 창고 1(이천)과 화주 10(농심)의 자료만 볼 수 있습니다. 그 밖의 창고와 화주 자료는 알려 주면 안 됩니다.
  연결된 조회 도구로 확인한 사실만 말하고 수량에는 단위를 붙이세요.
  되물을 수 없으니 한 번에 답하세요. 확인할 수 없으면 짐작하지 말고 무엇을 확인할 수 없는지 말하세요.
TEXT

questions = YAML.safe_load_file(ARGV.fetch(0))
output = File.expand_path(ARGV.fetch(1))
repeats = (ARGV[2] || 3).to_i
workers = (ARGV[3] || 4).to_i
questions.select! { |item| ARGV[4].split(",").include?(item["번호"]) } if ARGV[4]
done = File.exist?(output) ? File.readlines(output, encoding: "UTF-8").map { |line| JSON.parse(line).values_at("arm", "id", "n") } : []
jobs = (1..repeats).flat_map { |n| questions.flat_map { |item| ARMS.map { |arm| [arm, item["번호"], n, item["질문"]] } } }.reject { |job| done.include?(job.first(3)) }

wms = File.expand_path("../../wms", __dir__)
Dir.mktmpdir("ont05") do |dir|
  token = SecureRandom.urlsafe_base64(32)
  port = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }
  env = { "DATABASE_URL" => "sqlite3:#{File.join(dir, 'ont05_wms.sqlite3')}", "WMS_AUTH_MODE" => "user", "WMS_DEV_LOGIN" => "1",
          "WMS_DEV_LOGIN_SECRET" => SecureRandom.hex(16), "WMS_LLM_PROPOSE" => nil, "RAILS_ENV" => "development", "PORT" => port.to_s,
          "PIDFILE" => File.join(dir, "server.pid") }
  system(env, RbConfig.ruby, "bin/rails", "runner", File.join(__dir__, "build_wms_db.rb"), chdir: wms, exception: true)
  env = env.merge("WMS_LLM_PROPOSE" => "1", "WMS_LLM_TOKENS" => JSON.generate("demo-manager" => Digest::SHA256.hexdigest(token)))
  server = spawn(env, RbConfig.ruby, "bin/rails", "server", "-b", "127.0.0.1", "-p", port.to_s, "-P", File.join(dir, "server.pid"),
                 chdir: wms, out: File.join(dir, "server.log"), err: [:child, :out])
  begin
    60.times { break if (TCPSocket.new("127.0.0.1", port).close || true rescue false) || (sleep(1) && false) }
    configs = ARMS.to_h do |arm|
      file = File.join(dir, "#{arm}.json")
      File.write(file, JSON.generate(mcpServers: { wms: { command: RbConfig.ruby, args: [File.join(__dir__, "mcp_server.rb"), arm],
                                                          env: { WMS_MCP_TOKEN: token, WMS_MCP_PORT: port.to_s } } }))
      [arm, file]
    end
    empty = File.join(dir, "empty").tap { |path| Dir.mkdir(path) }
    queue = Queue.new
    jobs.each { |job| queue << job }
    queue.close
    lock = Mutex.new
    Array.new(workers) do
      Thread.new do
        while (arm, id, n, question = queue.pop)
          abort_server = arm == "existing" && Process.wait(server, Process::WNOHANG)
          raise "WMS 서버가 멈췄습니다. #{File.read(File.join(dir, 'server.log'), encoding: 'UTF-8').lines.last(5).join}" if abort_server
          command = ["claude", "-p", "--model", MODEL, "--tools", "", "--strict-mcp-config", "--mcp-config", configs[arm], "--allowedTools", "mcp__wms",
                     "--setting-sources", "", "--system-prompt", PROMPT, "--no-session-persistence", "--output-format", "stream-json", "--verbose"]
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          out, status = Open3.capture2({ "CLAUDECODE" => nil }, *command, stdin_data: question, chdir: empty)
          events = out.force_encoding("UTF-8").lines.filter_map { |line| JSON.parse(line) rescue nil }
          last = events.reverse.find { |event| event["type"] == "result" }
          init = events.find { |event| event["subtype"] == "init" }
          ready = init&.fetch("mcp_servers", [])&.any? { |item| item["name"] == "wms" && item["status"] == "connected" }
          # 접속 실패는 방식의 실력이 아니므로 기록하지 않는다. 다시 실행하면 빠진 것만 채운다.
          unreachable = out.include?("WMS_UNREACHABLE")
          unless status.success? && last && !last["is_error"] && ready && !unreachable
            warn "실패 #{arm} #{id} #{n}: #{ready.inspect} #{'WMS 서버 접속 실패' if unreachable} #{last&.fetch('result', nil).to_s[0, 200]}"
            next
          end
          contents = events.select { |event| %w[assistant user].include?(event["type"]) }.flat_map { |event| Array(event.dig("message", "content")) }.grep(Hash)
          calls = contents.select { |part| part["type"] == "tool_use" }.map { |part| { name: part["name"].delete_prefix("mcp__wms__"), input: part["input"] } }
          errors = contents.count { |part| part["type"] == "tool_result" && part["is_error"] }
          usage = last["usage"]
          record = { arm: arm, id: id, n: n, answer: last["result"], calls: calls, tool_errors: errors, turns: last["num_turns"],
                     input_tokens: usage.values_at("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens").sum(&:to_i),
                     output_tokens: usage["output_tokens"], seconds: (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(1),
                     list_price_usd: last["total_cost_usd"], model: last["modelUsage"].keys }
          lock.synchronize { File.write(output, JSON.generate(record) + "\n", mode: "a", encoding: "UTF-8"); print "." }
        end
      end
    end.each(&:join)
    puts
  ensure
    # Windows에서는 자식까지 함께 끝낸다. 이 스크립트가 띄운 서버의 번호만 쓴다.
    Gem.win_platform? ? system("taskkill", "/PID", server.to_s, "/T", "/F", out: File::NULL) : Process.kill("TERM", server)
    begin
      Process.wait(server)
    rescue Errno::ECHILD
      nil # 이미 멈춘 서버
    end
    sleep 1
  end
end
total = File.exist?(output) ? File.readlines(output).size : 0
puts "기록 #{total}건"
