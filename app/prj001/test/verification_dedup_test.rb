require "minitest/autorun"
require_relative "full_setup"
require_relative "sql_measurement"

# SV-02: 시험 검산(Reconcile#compare_step)의 같은 시점 중복 조회를 한 번으로 줄이되 탐지 결과와 오류 원인은 그대로 둔다.
# 엔진(lib)과 DDL, 기존 시험의 기대값은 바꾸지 않는다. 출하 경로 SQL은 특성 고정(SV-T03)으로 확인한다.
class VerificationDedupTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  INVARIANT = /\bv_invariant_errors\b/i

  def setup
    boot_lab
    @meter = MeasuredFullLab.new
  end

  def checks(rows, step) = rows.select { |r| r[:step] == step && r[:phase] == "CHECK" }

  # SV-T02-01: 기준(SV-01) 462건 = 단계당 22건 x 21 에서 단계마다 v_invariant_errors 중복 1건을 뺀 441건.
  def test_sv_t02_01_check_count
    @meter.run
    assert_equal 441, @meter.totals(:phase).fetch("CHECK")[:count]
    (0..20).each do |n|
      rows = checks(@meter.events, n)
      assert_equal 21, rows.size, "STEP #{n}"
      assert_equal 1, rows.count { |r| r[:sql].match?(INVARIANT) }, "STEP #{n}: v_invariant_errors는 한 번만 읽는다"
      assert_equal 0, rows.count { |r| r[:sql].match?(/COUNT\(\*\) FROM v_invariant_errors/i) }, "STEP #{n}"
    end
  end

  # SV-T02-02: 업무 구간과 최종 비교는 그대로다(검산만 줄었다). 28표 78행 유지.
  def test_sv_t02_02_other_sections_unchanged
    @meter.run
    totals = @meter.totals(:phase)
    assert_equal 17, totals.fetch("PRE")[:count]
    assert_equal 30, totals.fetch("FINAL")[:count]
    assert_nil totals["UNCLASSIFIED"]
    assert_equal [28, 78], [@meter.tables.size, @meter.tables.values.sum]
  end

  # SV-T02-03: 다른 뷰 세 개의 COUNT와 나머지 진단 SQL은 모두 계속 평가한다(줄인 것은 중복 한 건뿐이다).
  def test_sv_t02_03_other_checks_kept
    @meter.run
    rows = checks(@meter.events, 7)
    %w[v_ship_errors v_restriction_errors v_inbound_errors].each do |view|
      assert_equal 1, rows.count { |r| r[:sql].match?(/COUNT\(\*\) FROM #{view}/i) }, view
    end
    file = File.read(File.join(__dir__, "../db/14_event_checks.sql")).gsub(/--.*$/, "").split(";").map(&:strip).reject(&:empty?)
    assert_equal 5, file.size
    logged = rows.map { |r| r[:sql] }
    file.each_with_index do |sql, i|
      assert_equal 1, logged.count(MeasuredFullLab.template(sql)), "14_event_checks 진단 SQL #{i + 1}번은 한 번 실행된다"
    end
  end

  # SV-T02-04: 원장 한 줄을 바꾸면(잔액·확보 합계는 그대로) 오류 뷰가 먼저 걸리고 같은 원인 코드와 진단 행을 낸다.
  def test_sv_t02_04_invariant_injection_keeps_cause_and_step
    @lab.run(11)
    StockLedger.where(event_id: WorkEvent.where(event_type: "RECEIPT").select(:event_id)).limit(1).update_all("on_hand_delta = on_hand_delta + 1")
    error = assert_raises(RuntimeError) { @lab.compare_step(11) }
    assert_match(/\ASTEP 11 v_invariant_errors/, error.message)
    assert_match(/\[\[/, error.message, "진단 행 포함")
  end

  # SV-T02-05: 진단 SQL 쪽 오류는 기존 번호(A7 check N)를 유지한다. 4번 = 원장·약정 구획 불일치.
  def test_sv_t02_05_diagnostic_numbering_kept
    @lab.run(11)
    assigned = StockCommitment.find_by!(commitment_stage: "ALLOCATED")
    StockLedger.where(commitment_id: assigned.id).update_all(slice_id: nil)
    assert_match(/A7 check 4/, assert_raises(RuntimeError) { @lab.compare_step(11) }.message)
  end

  # SV-T02-06: 14_event_checks.sql에 select * 가 없으면 COUNT로 폴백해 보호를 줄이지 않는다.
  def test_sv_t02_06_fallback_to_count
    @lab.run(11)
    @lab.instance_variable_set(:@checks, @lab.instance_variable_get(:@checks).reject { |sql| sql.match?(INVARIANT) })
    rows = []
    obs = ->(*, p) { rows << p[:sql] unless p[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(obs, "sql.active_record") { @lab.compare_step(11) }
    assert_equal 1, rows.count { |s| s.match?(/COUNT\(\*\) FROM v_invariant_errors/i) }
    StockLedger.where(event_id: WorkEvent.where(event_type: "RECEIPT").select(:event_id)).limit(1).update_all("on_hand_delta = on_hand_delta + 1")
    assert_equal "STEP 11 v_invariant_errors", assert_raises(RuntimeError) { @lab.compare_step(11) }.message
  end

  # SV-T03 (특성 고정): 출하(STEP 15·19)의 업무 트랜잭션 SQL은 변경 전과 같다. 직전 쓰기 없이 반복되는 outbound_line 단건 조회는
  # business_engine#apply_plan의 STALE_SCOPE 재조회(잠금 뒤 범위 재확인)이며 의도된 방어이므로 SV-02에서 제거하지 않는다.
  def test_sv_t03_ship_path_unchanged
    @meter.run
    tx = ->(n) { @meter.events.select { |r| r[:step] == n && r[:phase] == "TX" } }
    assert_equal [52, 53], [tx.(15).size, tx.(19).size]
    [15, 19].each do |n|
      lines = tx.(n).select { |r| r[:sql].match?(/\ASELECT "outbound_line"\.\* FROM "outbound_line" WHERE "outbound_line"\."outbound_line_id" = \? LIMIT \?/) }
      assert_equal 3, lines.size, "STEP #{n}: lock_shipment stub, STALE_SCOPE 재조회, 출하 후 검증"
    end
  end
end
