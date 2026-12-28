# ONT-06 확인. 시연 DB의 임시 사본으로 WMS 서버를 따로 띄우고 네 시연 계정이 실제 MCP 프로그램(bin/wms_mcp)으로 조회한 값을 WMS 화면과 대조한다.
#   app/wms에서: bundle exec ruby -Eutf-8:utf-8 ../labs/ont06/live_check.rb 시연DB.sqlite3
# 시연 DB는 읽기만 한다. 서버, 사본, 토큰은 끝나면 없앤다. 다른 스크립트는 LiveWms.open으로 같은 서버를 쓴다.
require "digest"
require "json"
require "net/http"
require "nokogiri"
require "open3"
require "securerandom"
require "socket"
require "sqlite3"
require "tmpdir"

class LiveWms
  WMS = File.expand_path("../../wms", __dir__)
  BROWSER = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36".freeze
  USERS = %w[demo-viewer demo-operator demo-manager demo-admin].freeze
  attr_reader :port, :tokens, :dir

  def self.open(source)
    Dir.mktmpdir("ont06") do |dir|
      live = new(source, dir)
      yield live
    ensure
      live&.stop
    end
  end

  def initialize(source, dir)
    @dir = dir
    copy = File.join(dir, "wms.sqlite3")
    from = SQLite3::Database.new(source, readonly: true)
    SQLite3::Database.new(copy).tap { |to| SQLite3::Backup.new(to, "main", from, "main").tap { |b| b.step(-1); b.finish } }.close
    from.close
    @tokens = USERS.to_h { |name| [name, SecureRandom.urlsafe_base64(32)] }
    @secret = SecureRandom.hex(16)
    @port = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }
    env = { "DATABASE_URL" => "sqlite3:#{copy}", "WMS_AUTH_MODE" => "user", "WMS_DEV_LOGIN" => "1", "WMS_DEV_LOGIN_SECRET" => @secret, "WMS_LLM_PROPOSE" => "1",
            "WMS_LLM_TOKENS" => JSON.generate(@tokens.transform_values { |token| Digest::SHA256.hexdigest(token) }), "RAILS_ENV" => "development" }
    @log = File.join(dir, "server.log")
    @server = spawn(env, RbConfig.ruby, "bin/rails", "server", "-b", "127.0.0.1", "-p", @port.to_s, "-P", File.join(dir, "server.pid"), chdir: WMS, out: @log, err: %i[child out])
    60.times { break if ready?; sleep 1 }
    raise "서버가 뜨지 않았습니다: #{File.read(@log).lines.last(5).join}" unless ready?
    # 개발 모드는 첫 요청 때 경로 목록을 읽고, 그 사이 함께 온 요청은 404가 된다. 하나를 먼저 보내 준비시킨다.
    Net::HTTP.start("localhost", @port, read_timeout: 60) { |http| http.get("/ui/login", "User-Agent" => BROWSER) }
  end

  def ready?
    TCPSocket.new("127.0.0.1", @port).close
    true
  rescue SystemCallError
    false
  end

  def stop
    Gem.win_platform? ? system("taskkill", "/PID", @server.to_s, "/T", "/F", out: File::NULL) : Process.kill("TERM", @server)
    Process.wait(@server) rescue nil
    sleep 1
  end

  # 실제 MCP 프로그램에 도구 호출을 보내고 답을 순서대로 돌려준다.
  def tools(user, *calls)
    messages = [{ id: 0, method: "initialize", params: { protocolVersion: "2025-11-25", capabilities: {}, clientInfo: { name: "check", version: "1" } } }, { method: "notifications/initialized" }]
    messages += calls.each_with_index.map { |(name, arguments), i| { id: i + 1, method: "tools/call", params: { name: name, arguments: arguments || {} } } }
    out, = Open3.capture2({ "WMS_MCP_TOKEN" => @tokens.fetch(user), "WMS_MCP_PORT" => @port.to_s }, RbConfig.ruby, File.join(WMS, "bin", "wms_mcp"),
                          stdin_data: messages.map { |m| JSON.generate({ jsonrpc: "2.0" }.merge(m)) }.join("\n") + "\n")
    replies = out.force_encoding("UTF-8").lines.map { |line| JSON.parse(line) }.to_h { |reply| [reply["id"], reply] }
    (1..calls.size).map { |id| JSON.parse(replies[id].dig("result", "content", 0, "text")) }
  end

  # 로그인한 브라우저처럼 화면을 읽는다.
  def pages(user, *paths)
    Net::HTTP.start("localhost", @port, read_timeout: 60) do |http|
      jar = {}
      go = lambda do |request|
        request["User-Agent"] = BROWSER
        request["Cookie"] = jar.map { |pair| pair.join("=") }.join("; ")
        http.request(request).tap { |response| Array(response.get_fields("set-cookie")).each { |cookie| jar.store(*cookie.split(";").first.split("=", 2)) } }
      end
      form = Nokogiri::HTML(go.(Net::HTTP::Get.new("/ui/login")).body)
      login = Net::HTTP::Post.new("/ui/login")
      login.set_form_data("subject" => user, "dev_secret" => @secret, "authenticity_token" => form.at("input[name=authenticity_token]")&.[]("value").to_s)
      raise "로그인 실패 #{user}" unless go.(login).code == "302"

      paths.map { |path| Nokogiri::HTML(go.(Net::HTTP::Get.new(path)).body.dup.force_encoding("UTF-8")) }
    end
  end
end

if $PROGRAM_NAME == __FILE__
  QUERIES = [["wms_query", { find: "재고", conditions: [["현재고", "큼", 0]], show: %w[현재고 할당수량] }],
             ["wms_query", { find: "가용재고", conditions: [["상품.코드", "같음", "NB01"]], show: ["가용수량"] }],
             ["wms_query", { find: "출고주문행", conditions: ["안나간것"], show: ["주문.주문번호", "미출고수량"] }],
             ["wms_query", { find: "입고예정행", conditions: ["덜들어온것"], show: ["예정.문서번호", "입고잔량"] }],
             ["wms_query", { find: "부족", conditions: [["미해결수량", "큼", 0]], show: ["미해결수량"] }]].freeze
  number = ->(text) { text.to_s[/-?[\d,]+(\.\d+)?/].to_s.delete(",").to_f }
  # 표의 머리글 이름으로 칸을 읽는다.
  table = lambda do |page|
    grid = page.css("main table").max_by { |item| item.css("tbody tr").size } or next []
    heads = grid.css("thead th").map { |th| th.text.gsub(/\s+/, "") }
    grid.css("tbody tr").map { |tr| heads.zip(tr.css("th,td").map { |cell| cell.text.gsub(/\s+/, " ").strip }).to_h }
  end
  LiveWms.open(File.expand_path(ARGV.fetch(0))) do |live|
    answers = LiveWms::USERS.map { |user| [user, Thread.new { live.tools(user, *QUERIES) }] }.to_h { |user, thread| [user, thread.value] }
    stock, products, outbound, inbound = live.pages("demo-viewer", "/ui/stock", "/ui/stock?warehouse_id=1&owner_id=1&mode=product", "/ui/outbound", "/ui/inbound").map(&table)
    if ARGV[1] == "보기"
      [stock, products, outbound, inbound].each { |rows| puts rows.first(3).map(&:inspect), "--" }
      puts JSON.pretty_generate(answers["demo-viewer"])
    end
    rows = ->(index, *names) { answers["demo-viewer"][index]["rows"].map { |row| names.map { |name| name.end_with?("번호") ? row[name] : row[name].to_f } }.sort }
    screen = ->(list, *names) { list.map { |row| names.map { |name| number.(row[name]) } }.sort }
    planned = inbound.to_h { |row| [row["예정문서"], number.(row["예정"]) - number.(row["확정"])] }.select { |_, left| left.positive? }.sort
    shipped = outbound.map { |row| [row["출고지시"], number.(row["지시"]) - number.(row["출고"])] }.select { |_, left| left.positive? }.sort
    results = {
      "조회 권한이 있는 세 계정의 답이 같다" => answers.values_at("demo-viewer", "demo-operator", "demo-manager").map { |list| list.map { |answer| answer["rows"] } }.uniq.size == 1,
      "조회 권한이 없는 demo-admin은 모두 거절" => answers["demo-admin"].all? { |answer| answer["error"] == "DENIED" },
      "재고: 구획별 보유, 할당이 재고 화면과 같다" => rows.(0, "현재고", "할당수량") == screen.(stock, "보유", "할당"),
      "가용: 상품별 화면의 가용과 같다" => rows.(1, "가용수량") == screen.(products, "가용"),
      "출고: 미출고가 출고 화면의 지시 - 출고와 같다" => rows.(2, "주문.주문번호", "미출고수량") == shipped,
      "입고: 입고잔량이 반입 화면의 예정 - 확정과 같다" => rows.(3, "예정.문서번호", "입고잔량") == planned
    }
    results.each { |name, ok| puts "#{ok ? '일치' : '불일치'}  #{name}" }
    exit 1 unless results.values.all?
  end
end
