require_relative "demo"
require_relative "ontology_query"

# 주문서(YAML)를 연습용 데이터에 실행해 결과와 만들어진 SQL을 보여 준다.
#   ruby ask.rb            준비된 질문 10개 실행
#   ruby ask.rb 주문서.yml  파일의 주문서 실행. 표준입력은 - 로 적는다.
query = OntologyQuery.new(Ont02Demo.open)
items =
  if ARGV.empty?
    YAML.safe_load_file(File.join(__dir__, "questions.yml"))
  else
    source = ARGV[0] == "-" ? $stdin.read : File.read(ARGV[0])
    loaded = YAML.safe_load(source.dup.force_encoding("UTF-8"))
    loaded.is_a?(Array) ? loaded : [{ "요청" => loaded }]
  end

items.each do |item|
  puts "■ #{item['질문'] || '주문서'}"
  result = query.run(item["요청"], scope: item["범위"] || Ont02Demo::SCOPE)
  puts result.sql.gsub(/^/, "    ")
  puts "  (결과 없음)" if result.rows.empty?
  result.rows.each { |row| puts "  → #{row.map { |name, value| "#{name}=#{value.is_a?(BigDecimal) ? value.to_s('F').sub(/\.0\z/, '') : value}" }.join('  ')}" }
  puts "  (더 있음)" if result.more
rescue OntologyQuery::Refused => e
  puts "  ✗ 거절: #{e.message}"
ensure
  puts
end
