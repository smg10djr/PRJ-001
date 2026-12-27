require "digest"
require "minitest/autorun"
require_relative "demo"
require_relative "../ont02/ontology_query"

# ONT-03 평가 질문의 정답과 처음 결과를 확인한다.
# 실행: app/prj001에서 ruby -Eutf-8:utf-8 -rbundler/setup ../labs/ont03/questions_test.rb
class Ont03QuestionsTest < Minitest::Test
  DEV, EVAL = %w[dev eval].map { |name| YAML.safe_load_file(File.join(__dir__, "questions_#{name}.yml")) }
  # 평가용 파일의 봉인. 줄바꿈 차이(CRLF)는 무시한다.
  SEAL = "c6eacce53c4a4c399bcdc8cfc74edc39c7e144ab64c3acde89d5adee36afca96".freeze

  def setup
    @db = Ont03Demo.open
  end

  # Q01: 손으로 적은 정답이 온톨로지를 거치지 않은 SQL의 결과와 같다.
  (DEV + EVAL).each do |item|
    define_method("test_Q01_#{item['번호']}") do
      if item["판정"] == "거절"
        assert_nil item["정답"]
        next
      end
      assert_equal item.fetch("정답"), @db.execute(item.fetch("검산")).map(&:to_a), item["질문"]
    end
  end

  # Q02: 두 묶음이 15개씩이고 전체 구성이 계획(10, 10, 5, 5)과 같다.
  def test_Q02_counts
    assert_equal [15, 15], [DEV.size, EVAL.size]
    assert_equal({ "재고·보류" => 10, "출고·부족" => 10, "입고" => 5, "답 불가" => 5 }, (DEV + EVAL).map { |item| item["종류"] }.tally)
    assert_equal 30, (DEV + EVAL).map { |item| item["질문"] }.uniq.size
  end

  # Q03: 개발용 질문을 ONT-02 지도 그대로 실행한 처음 결과가 기록과 같다.
  DEV.each do |item|
    define_method("test_Q03_#{item['번호']}") { assert_equal item["처음결과"], first_result(item), item["질문"] }
  end

  # Q04: 평가용 질문은 ONT-05 전에 바뀌지 않는다.
  def test_Q04_seal
    text = File.read(File.join(__dir__, "questions_eval.yml"), encoding: "UTF-8").gsub("\r\n", "\n")
    assert_equal SEAL, Digest::SHA256.hexdigest(text)
  end

  # Q05: 연습용 데이터가 서로 어긋나지 않는다. 원장(R1, R3)과 검수 사용 기록은 만들지 않았으므로 보지 않는다.
  def test_Q05_data_is_consistent
    assert_empty @db.execute("SELECT * FROM v_invariant_errors WHERE rule_code NOT IN ('R1_LEDGER','R3_HISTORY')")
    assert_empty @db.execute("SELECT * FROM v_ship_errors WHERE rule_code<>'CHECK_USE'")
    assert_empty @db.execute("SELECT * FROM v_inbound_errors WHERE rule_code IN ('INSPECT_LIMIT','ACCEPT_LIMIT')")
    assert_empty @db.execute("PRAGMA foreign_key_check")
    assert_raises(SQLite3::ReadOnlyException) { @db.execute("UPDATE stock_slice SET on_hand_qty=0") }
  end

  private

  def first_result(item)
    rows = OntologyQuery.new(@db).run(item["처음요청"], scope: Ont03Demo::SCOPE).rows
    return rows.empty? ? "올바른 거절" : "권한 밖 노출" if item["판정"] == "거절"

    # 정답에 적은 값이 조회 결과의 줄마다 모두 들어 있어야 한다.
    match = rows.size == item["정답"].size && item["정답"].all? { |answer| rows.any? { |row| answer.all? { |value| row.value?(value) } } }
    match ? "답함" : "틀림"
  rescue OntologyQuery::Refused
    item["판정"] == "거절" ? "올바른 거절" : "못 답함"
  end
end
