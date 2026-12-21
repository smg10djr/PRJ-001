require "minitest/autorun"
require_relative "../full_setup"

class CountEvidenceListTest < Minitest::Test
  include FullSetup
  include BusinessEngine

  Store = CountEvidenceStore
  PERM = ->(_action, actor, scope) { actor == 7 && scope[:owner_id] == 1 }

  def setup
    boot_lab
    sql("15_count_evidence")
    sql("16_auth")
    @lab.run(13)
    picked = @lab.results[13]["commitment_id"]
    @check = @lab.issue(
      "OUTBOUND_CHECK",
      {request_key: "qc", warehouse_id: 1, owner_id: 1,
       lines: [{commitment_id: picked, pass_qty: 45, fail_qty: 5}]}
    )["line_ids"].first
  end

  def teardown
    refresh_models
  end

  def reg(ref)
    Store.register(purpose: "MISSING", issuer: "CNT", source_ref: ref,
                   check_id: @check, counted_qty: 0, counted_by: 5)
  end

  def snapshot
    @db.tables.sort.map do |t|
      [t, @db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]
    end
  end

  # 행 키가 문자열 또는 심볼일 수 있어 둘 다 허용한다.
  def ids(rows)
    rows.map do |r|
      r.key?("evidence_id") ? r["evidence_id"] : r[:evidence_id]
    end
  end

  def test_list_filters_validation_and_read_only
    # 1
    empty = Store.list
    assert_kind_of Array, empty
    assert_equal [], empty

    # 2
    a = reg("A")
    b = reg("B")
    c = reg("C")
    Store.approve(b, approver_id: 7, permission: PERM)
    Store.cancel(c, actor_id: 7, permission: PERM)
    before = snapshot

    # 3
    assert_equal [a, b, c].sort, ids(Store.list).sort
    assert_equal Store.fetch(a), Store.list.first

    # 4
    assert_equal [a], ids(Store.list(status: "PENDING"))
    assert_equal [b], ids(Store.list(status: "APPROVED"))
    assert_equal [c], ids(Store.list(status: "CANCELLED"))
    assert_equal [], ids(Store.list(status: "CONSUMED"))

    # 5
    assert_equal 3, Store.list(purpose: "MISSING").size
    assert_equal [], Store.list(purpose: "SHORTAGE_COUNT")
    assert_equal [a], ids(Store.list(status: "PENDING", purpose: "MISSING"))

    # 6
    limited = Store.list(limit: 2)
    assert_equal 2, limited.size
    assert_equal [a, b].sort, ids(limited).sort

    # 7
    e = assert_raises(BusinessEngine::Error) { Store.list(status: "DONE") }
    assert_equal "EVIDENCE_STATUS", e.message
    e = assert_raises(BusinessEngine::Error) { Store.list(purpose: "X") }
    assert_equal "EVIDENCE_PURPOSE", e.message
    [0, -1, 201, "5", 1.5, true].each do |bad|
      e = assert_raises(BusinessEngine::Error, "limit=#{bad.inspect}") { Store.list(limit: bad) }
      assert_equal "LIMIT", e.message
    end

    # 8
    assert_equal before, snapshot
  end
end
