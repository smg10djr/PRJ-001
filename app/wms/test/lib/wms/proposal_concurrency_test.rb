require "test_helper"
require_relative "../../support/proposal_support"

# LLM-T13 and T15 on two real SQLite connections. SQLite serializes the writers (BEGIN IMMEDIATE), so this says nothing
# about PostgreSQL row locks (E5).
class Wms::ProposalConcurrencyTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include ProposalSupport

  setup { setup_proposals! }

  # hold: pause inside the publish transaction, after the pending count and before the insert.
  def hold_publish
    lambda do |pause, &body|
      real = Wms::ArrivalPreview.method(:build)
      Wms::ArrivalPreview.stub(:build, ->(*args) { real.call(*args).tap { pause.call } }, &body)
    end
  end

  test "T13 with nineteen pending, two publishes at once add one" do
    19.times { |i| propose("P#{i}", qty: "1") }
    a, b = interleave(first: -> { propose("A", qty: "1") }, second: -> { propose("B", qty: "1") }, hold: hold_publish)
    assert_equal [:ok, :error, "PROPOSAL_LIMIT"], [a[0], b[0], b[1].message]
    assert_equal 20, table_count("llm_proposal")
  end

  test "T13 the same submission sent twice at once is one proposal" do
    a, b = interleave(first: -> { propose("S") }, second: -> { propose("S") }, hold: hold_publish)
    assert_equal [:ok, :ok], [a[0], b[0]], b[1].inspect
    assert_equal a[1][:proposal_id], b[1][:proposal_id]
    assert_equal 1, table_count("llm_proposal")
  end

  test "T13 a double click runs once and both get the result" do
    row = propose
    a, b = interleave(first: -> { confirm(row) }, second: -> { confirm(row) }, hold: hold_policy(:begin_attempt!))
    assert_equal [:ok, :ok], [a[0], b[0]], b[1].inspect
    assert_equal a[1], b[1]
    assert_equal [30, 1, 1], [arrived.to_i, audits("COMMAND_COMMITTED").size, audits("REPLAY_ALLOWED").size]
  end

  test "T13 a cancel that arrives during a confirm loses" do
    row = propose
    a, b = interleave(first: -> { confirm(row) }, second: -> { cancel(row) }, hold: hold_policy(:begin_attempt!))
    assert_equal [:ok, :error, "PROPOSAL_CONFIRMED"], [a[0], b[0], b[1].message]
    assert_equal [["CONFIRMED", nil], 30], [state(row), arrived.to_i]
  end

  test "T13 a confirm that arrives during a cancel loses" do
    row = propose
    real = Wms::Sql.method(:run)
    hold = lambda do |pause, &body|
      Wms::Sql.stub(:run, ->(text, *b) { real.call(text, *b).tap { pause.call if text.include?("USER_CANCEL") } }, &body)
    end
    a, b = interleave(first: -> { cancel(row) }, second: -> { confirm(row) }, hold: hold)
    assert_equal [:ok, :error, "PROPOSAL_CANCELLED"], [a[0], b[0], b[1].message]
    assert_equal [%w[CANCELLED USER_CANCEL], 0], [state(row), arrived.to_i]
  end

  test "T15 another proposal committed while this one waits is seen by the comparison" do
    first = propose("A", qty: "40")
    second = propose("B", qty: "30")
    a, b = interleave(first: -> { confirm(first) }, second: -> { confirm(second) }, hold: hold_policy(:begin_attempt!))
    assert_equal [:ok, :error, "PROPOSAL_CHANGED"], [a[0], b[0], b[1].message]
    assert_equal [40, %w[CANCELLED BASIS_CHANGED]], [arrived.to_i, state(second)]
    assert_invariants_clean
  end
end
