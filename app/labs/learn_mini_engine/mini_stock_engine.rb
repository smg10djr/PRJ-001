# frozen_string_literal: true
# =============================================================================
#  mini_stock_engine.rb  ·  PRJ-001 재고 엔진 학습용 축소판
# -----------------------------------------------------------------------------
#  기준: GitHub main f046dfd (A7 V2.6 / 통합 ERD V2.3 / EX-007 V2.3,
#        ADR-DEV-002 SQLite 프로토타입, ADR-DEV-003 POL-07·POL-08)
#
#  목적: app/prj001 의 "재고를 바꾸는 핵심 경로"만 한 파일로 줄여서 읽기 쉽게 만든 것.
#        운영 코드가 아니고, 실제 엔진을 대체하지 않는다.
#
#  빠진 것(실제 엔진에는 있음):
#   - 시나리오 YAML 해시 승인(config/approved.json), Plan.compile 바인딩 검사
#   - 입고예정·도착·검수·미인수(CUSTODY), 작업지시(TASK), 반출검수(OUTBOUND_CHECK) 문서
#   - 권한(authorize), REVERSE 사건, 다중 상품, 소수 수량(decimal)
#
#  실행:  gem install sqlite3   (한 번)
#         ruby mini_stock_engine.rb
# =============================================================================
require "sqlite3"
require "json"
require "digest"

# -----------------------------------------------------------------------------
# 1) 스키마: 엔진 7개 테이블 + 최소 마스터 3개
#    실제: app/prj001/db/01_schema.sql (SQLite 판, f046dfd)
# -----------------------------------------------------------------------------
SCHEMA = <<~SQL
  -- [마스터] 위치 유형이 가용 계산을 좌우한다 (STORAGE 만 가용)
  create table location (location_id integer primary key,
    location_type text not null check (location_type in ('RECEIVING','STORAGE','STAGING')));
  -- [마스터] 반출지시 상세 (실제는 outbound_order/outbound_line)
  create table outbound_line (outbound_line_id integer primary key,
    request_qty integer not null, issued_qty integer not null default 0);
  -- [마스터] 업무일 마감 (POL-07). 실제: be_period
  create table be_period (business_day text primary key, status text not null);

  -- ① 명령 접수: 같은 요청이 두 번 와도 한 번만 처리 (멱등성)
  create table command_receipt (command_id integer primary key,
    source_system text not null, request_key text not null,
    payload_hash text not null, result_data text,
    unique (source_system, request_key));

  -- ② 업무 사건: "무슨 일이 일어났나" 한 줄. 보류/해제는 수량을 여기에 기록
  create table work_event (event_id integer primary key,
    command_id integer not null references command_receipt(command_id),
    source_key text not null unique, event_type text not null, effective_date text not null,
    hold_id integer, hold_qty_delta integer);

  -- ③ 통합 원장: 사건의 "다리(leg)"들. 지우거나 고치지 않고 더하기만 한다
  --    ON_HAND_DELTA    = 실물 보유량 변화
  --    COMMITMENT_DELTA = 확보(예약/할당/피킹) 변화
  create table stock_ledger (event_id integer not null references work_event(event_id),
    leg_no integer not null, slice_id integer, commitment_id integer,
    on_hand_delta integer not null, commitment_delta integer not null,
    primary key (event_id, leg_no));

  -- ④ 재고 구획(slice): "어느 위치에 어떤 상태로 몇 개" 현재량
  create table stock_slice (slice_id integer primary key,
    location_id integer not null references location(location_id), lot_id integer,
    stock_status text not null default 'AVAILABLE',
    on_hand_qty integer not null default 0, allocated_qty integer not null default 0,
    check (on_hand_qty >= 0 and allocated_qty >= 0 and allocated_qty <= on_hand_qty),
    unique (location_id, lot_id, stock_status));

  -- ⑤ 확보(commitment): 주문이 재고에 걸어 둔 권리. 단계별로 행이 나뉜다
  --    UNALLOCATED(구획 미정, slice null) → ALLOCATED(구획 지정) → PICKED(스테이징에 꺼내 둠)
  create table stock_commitment (commitment_id integer primary key,
    outbound_line_id integer not null, slice_id integer, commitment_stage text not null,
    open_qty integer not null default 0 check (open_qty >= 0),
    check ((commitment_stage='UNALLOCATED' and slice_id is null) or
           (commitment_stage in ('ALLOCATED','PICKED') and slice_id is not null)),
    unique (outbound_line_id, slice_id));

  -- ⑥ 가용 통제(K): 창고·화주·상품 단위 한 행. 잠금 기준이자 "구획 미정 예약 합계"
  create table stock_avail_ctrl (ctrl_key text primary key,
    unalloc_reserved_qty integer not null default 0 check (unalloc_reserved_qty >= 0));

  -- ⑦ 보류: 구획의 일부 수량을 못 쓰게 막음. 원장은 건드리지 않는다 (POL-05)
  create table stock_hold (hold_id integer primary key,
    slice_id integer not null references stock_slice(slice_id),
    hold_qty integer not null check (hold_qty > 0), released_at text);

  -- 가용 = STORAGE·AVAILABLE 구획의 (보유 − 할당 − 보류) 합 − 구획 미정 예약
  --  실제: v_availability
  create view v_availability as
    select (select coalesce(sum(s.on_hand_qty - s.allocated_qty
              - coalesce((select sum(h.hold_qty) from stock_hold h
                          where h.slice_id = s.slice_id and h.released_at is null), 0)), 0)
            from stock_slice s join location l on l.location_id = s.location_id
            where l.location_type = 'STORAGE' and s.stock_status = 'AVAILABLE')
         - c.unalloc_reserved_qty as available
    from stock_avail_ctrl c;
SQL

class EngineError < StandardError; end

class MiniEngine
  K = "WH1/OWNER1/PRODUCT1" # 학습판은 K(창고·화주·상품)가 하나뿐

  attr_reader :db

  def initialize
    @db = SQLite3::Database.new(":memory:")
    @db.results_as_hash = true
    @db.execute_batch(SCHEMA)
    @db.execute_batch(<<~SQL)
      insert into location values (101,'RECEIVING'),(201,'STORAGE'),(301,'STAGING');
      insert into outbound_line (outbound_line_id, request_qty) values (9001, 80);
      insert into be_period values ('2026-12-16','OPEN'), ('2026-12-15','CLOSED');
      insert into stock_avail_ctrl values ('#{K}', 0);
    SQL
  end

  # ===========================================================================
  # 2) 진입점 · 실제: Executor.call → Executor#run → Executor#execute
  #    (app/prj001/lib/business_engine.rb  run: 45행, execute: 119행)
  # ===========================================================================
  def call(code, input)
    key  = ["WMS", input.fetch(:request_key)]
    hash = Digest::SHA256.hexdigest(JSON.generate([code, input.sort]))

    # [A] 한 명령 = 한 트랜잭션 (POL-08: 전표 단위 원자적 커밋)
    #     SQLite 는 BEGIN IMMEDIATE 로 DB 전체 쓰기 잠금을 먼저 잡는다.
    #     PostgreSQL 전환 후에는 아래 [C] 순서대로 SELECT ... FOR UPDATE 행 잠금이 된다.
    @db.transaction(:immediate) do
      # [B] 멱등성: 같은 request_key 가 이미 있으면 다시 실행하지 않고 저장된 결과를 돌려준다
      #     실제: execute 121~122행 + replay 113행
      old = @db.get_first_row("select * from command_receipt where source_system=? and request_key=?", key)
      if old
        raise EngineError, "REQUEST_CONFLICT" unless old["payload_hash"] == hash # 같은 키, 다른 내용
        next JSON.parse(old["result_data"]).merge("replayed" => true)
      end
      @db.execute("insert into command_receipt (source_system, request_key, payload_hash) values (?,?,?)", key + [hash])
      @cmd = @db.last_insert_row_id
      @day = input.fetch(:day, "2026-12-16")

      # [C] 잠금 순서: 명령 UK → 업무일 → K → (문서) → 구획(ID순) → 확보(ID순)
      #     실제: execute 125~127행, lock_resources 157행
      period = @db.get_first_value("select status from be_period where business_day=?", @day)
      raise EngineError, "CLOSED" unless period == "OPEN"                     # POL-07 마감 통제
      @ctrl = row("select * from stock_avail_ctrl where ctrl_key=?", K)       # K 잠금(가용 통제)

      # [D] 업무 Action 실행 (실제: YAML steps 를 순서대로 send(handler, args))
      result = send(code.downcase, input)

      # [E] 커밋 직전 불변식 검증. 하나라도 틀리면 예외 → 전체 롤백
      #     실제: verify 375행, verify_rights 358행, v_invariant_errors
      verify!

      @db.execute("update command_receipt set result_data=? where command_id=?", [JSON.generate(result), @cmd])
      result
    end
  end

  private

  # ===========================================================================
  # 3) 업무 Action 8개 · 실제 FLOWS 8개와 같은 이름
  # ===========================================================================

  # 반입확정: 입고장(RECEIVING) 구획 보유 +q.  실제: RECEIPT_CONFIRM (check_receipt, post)
  def receipt_confirm(i)
    q = positive!(i[:qty])
    slice = find_or_create_slice(101, i[:lot_id])
    ev = create_event("RECEIPT", i)
    apply_stock_change(ev, 1, slice, nil, +q, 0, kind: "RECEIPT")
    { "event_id" => ev, "slice_id" => slice }
  end

  # 적치: 입고장 −q, 보관(STORAGE) +q.  두 leg 합은 0 (MOVEMENT_ONLY)
  # 실제: PUTAWAY_EXECUTE (check_task, post)
  def putaway_execute(i)
    q = positive!(i[:qty])
    from = slice!(i[:from_slice_id])
    raise EngineError, "FREE_QTY" if from["on_hand_qty"] - from["allocated_qty"] < q
    to = find_or_create_slice(i[:to_location_id], from["lot_id"])
    ev = create_event("PUTAWAY", i)
    apply_stock_change(ev, 1, from["slice_id"], nil, -q, 0, kind: "PUTAWAY")
    apply_stock_change(ev, 2, to, nil, +q, 0, kind: "PUTAWAY")
    { "event_id" => ev, "slice_id" => to }
  end

  # 예약: 구획은 아직 안 정하고 "이 상품 q개는 내 것" 권리만 잡는다.
  #   실물(on_hand) 변화 0, 확보 +q (RIGHTS_ONLY). K 의 미할당 예약 +q
  #   실제: STOCK_RESERVE (lock_rights 296, check_reserve 310, reserve_stock 341)
  def stock_reserve(i)
    q = positive!(i[:qty])
    line = row("select * from outbound_line where outbound_line_id=?", i[:outbound_line_id])
    open = @db.get_first_value("select coalesce(sum(open_qty),0) from stock_commitment where outbound_line_id=?", line["outbound_line_id"])
    raise EngineError, "ORDER_LIMIT" if line["issued_qty"] + open + q > line["request_qty"]
    raise EngineError, "AVAILABLE" if available < q                       # 전량 예약 (POL-02 기본)
    ev = create_event("RESERVE", i)
    pool = change_claim(line["outbound_line_id"], nil, "UNALLOCATED", +q, ev, 1)
    @db.execute("update stock_avail_ctrl set unalloc_reserved_qty = unalloc_reserved_qty + ? where ctrl_key=?", [q, K])
    { "event_id" => ev, "commitment_id" => pool }
  end

  # 할당: 미할당 예약(C0) −q 를 특정 구획 확보(C1) +q 로 옮긴다.
  #   구획 allocated +q, K 미할당 −q. 가용 총량은 그대로
  #   실제: STOCK_ALLOCATE (check_allocate 317, allocate_stock 348)
  def stock_allocate(i)
    q = positive!(i[:qty])
    target = slice!(i[:slice_id])
    pool = row("select * from stock_commitment where outbound_line_id=? and slice_id is null", i[:outbound_line_id])
    raise EngineError, "POOL" unless pool && pool["open_qty"] >= q
    raise EngineError, "NOT_STORAGE" unless location_type(target["location_id"]) == "STORAGE"
    raise EngineError, "FREE_QTY" if target["on_hand_qty"] - target["allocated_qty"] - held(target["slice_id"]) < q
    ev = create_event("ALLOCATE", i)
    change_claim(i[:outbound_line_id], nil, "UNALLOCATED", -q, ev, 1)
    c1 = change_claim(i[:outbound_line_id], target["slice_id"], "ALLOCATED", +q, ev, 2)
    @db.execute("update stock_slice set allocated_qty = allocated_qty + ? where slice_id=?", [q, target["slice_id"]])
    @db.execute("update stock_avail_ctrl set unalloc_reserved_qty = unalloc_reserved_qty - ? where ctrl_key=?", [q, K])
    { "event_id" => ev, "commitment_id" => c1 }
  end

  # 피킹: 보관 구획(S2)에서 스테이징 구획(S3)으로 실물과 확보를 함께 옮긴다.
  #   leg1 S2/C1 −q/−q, leg2 S3/C2 +q/+q (DUAL_DELTA: 두 delta 가 같아야 함)
  #   실제: PICK_EXECUTE (lock_pick_claims, check_pick, pick_stock 89행)
  def pick_execute(i)
    q = positive!(i[:qty])
    c1 = row("select * from stock_commitment where commitment_id=?", i[:commitment_id])
    raise EngineError, "STAGE" unless c1["commitment_stage"] == "ALLOCATED" && c1["open_qty"] >= q
    from = c1["slice_id"]
    to = find_or_create_slice(301, slice!(from)["lot_id"])
    ev = create_event("PICK", i)
    c2 = claim_row(c1["outbound_line_id"], to, "PICKED")
    apply_stock_change(ev, 1, from, c1["commitment_id"], -q, -q, kind: "PICK")
    apply_stock_change(ev, 2, to, c2, +q, +q, kind: "PICK")
    { "event_id" => ev, "commitment_id" => c2 }
  end

  # 반출확정: 스테이징 구획 실물 −q, 피킹 확보 −q. 재고가 창고를 떠난다
  #   실제: SHIP_CONFIRM (lock_shipment, check_ship, ship_stock)
  def ship_confirm(i)
    q = positive!(i[:qty])
    c2 = row("select * from stock_commitment where commitment_id=?", i[:commitment_id])
    raise EngineError, "NOT_PICKED" unless c2["commitment_stage"] == "PICKED" && c2["open_qty"] >= q
    ev = create_event("SHIP", i)
    apply_stock_change(ev, 1, c2["slice_id"], c2["commitment_id"], -q, -q, kind: "SHIP")
    @db.execute("update outbound_line set issued_qty = issued_qty + ? where outbound_line_id=?", [q, c2["outbound_line_id"]])
    { "event_id" => ev }
  end

  # 보류: 자유재고 일부를 막는다. 원장 0행. 수량은 STOCK_HOLD + WORK_EVENT.HOLD_QTY_DELTA 에 남김
  #   실제: STOCK_HOLD (lock_hold, hold_stock 73, record_hold_event 90)
  def stock_hold(i)
    q = positive!(i[:qty])
    s = slice!(i[:slice_id])
    raise EngineError, "FREE_QTY" if s["on_hand_qty"] - s["allocated_qty"] - held(s["slice_id"]) < q
    raise EngineError, "AVAILABLE" if available < q
    @db.execute("insert into stock_hold (slice_id, hold_qty) values (?,?)", [s["slice_id"], q])
    hold = @db.last_insert_row_id
    { "event_id" => create_event("HOLD", i, hold_id: hold, hold_delta: +q), "hold_id" => hold }
  end

  # 보류 해제: 전량 해제만 (부분 해제 미구현). 실제: RELEASE_HOLD (release_hold 82)
  def release_hold(i)
    h = row("select * from stock_hold where hold_id=?", i[:hold_id])
    raise EngineError, "ALREADY_RELEASED" if h["released_at"]
    ev = create_event("RELEASE_HOLD", i, hold_id: h["hold_id"], hold_delta: -h["hold_qty"])
    @db.execute("update stock_hold set released_at=? where hold_id=? and released_at is null", [@day, h["hold_id"]])
    { "event_id" => ev }
  end

  # ===========================================================================
  # 4) 공통 부품 · 모든 Action 이 이 몇 개만 통해서 재고를 바꾼다
  # ===========================================================================

  # 원장 한 줄 쓰기 + 구획 현재량 반영.
  # 실제: apply_stock_change 251행 (부호 규칙) + post 269행 (조건부 UPDATE)
  def apply_stock_change(event, leg, slice_id, commitment_id, on_hand, commit, kind:)
    # (1) 부호 규칙: 사건 종류마다 허용되는 delta 조합이 정해져 있다
    case kind
    when "RECEIPT", "PUTAWAY" # MOVEMENT_ONLY: 실물만, 확보 없음
      raise EngineError, "MOVEMENT_ONLY" unless on_hand != 0 && commit.zero? && commitment_id.nil?
    when "PICK", "SHIP"       # DUAL_DELTA: 실물과 확보가 같이 움직임
      raise EngineError, "DUAL_DELTA" unless on_hand != 0 && on_hand == commit
    when "RIGHTS"             # RIGHTS_ONLY: 예약·할당은 실물 0
      raise EngineError, "RIGHTS_ONLY" unless on_hand.zero? && commit != 0
    end
    # (2) 원장 INSERT (append-only)
    @db.execute("insert into stock_ledger values (?,?,?,?,?,?)", [event, leg, slice_id, commitment_id, on_hand, commit])
    # (3) 확보 행 증감
    @db.execute("update stock_commitment set open_qty = open_qty + ? where commitment_id=?", [commit, commitment_id]) unless commit.zero?
    return if on_hand.zero?
    # (4) 구획 현재량: "내가 읽은 값 그대로일 때만" 갱신 → 아니면 STALE_BALANCE
    before = slice!(slice_id)["on_hand_qty"]
    @db.execute(<<~SQL, [on_hand, commit, slice_id, before])
      update stock_slice set on_hand_qty = on_hand_qty + ?, allocated_qty = allocated_qty + ?
      where slice_id = ? and on_hand_qty = ?
    SQL
    raise EngineError, "STALE_BALANCE" unless @db.changes == 1
  rescue SQLite3::ConstraintException => e
    raise EngineError, "DB_CHECK(#{e.message})" # 음수 재고 등은 DB CHECK 가 최후 방어선
  end

  # 예약·할당용: 확보 행을 찾거나 만들고, 원장에 확보 전용 leg 를 남긴다.
  # 실제: change_claim 328행
  def change_claim(line, slice, stage, delta, event, leg)
    id = claim_row(line, slice, stage)
    apply_stock_change(event, leg, slice, id, 0, delta, kind: "RIGHTS")
    id
  end

  def claim_row(line, slice, stage)
    r = slice ? row("select commitment_id from stock_commitment where outbound_line_id=? and slice_id=?", line, slice, allow_nil: true)
              : row("select commitment_id from stock_commitment where outbound_line_id=? and slice_id is null", line, allow_nil: true)
    return r["commitment_id"] if r
    @db.execute("insert into stock_commitment (outbound_line_id, slice_id, commitment_stage) values (?,?,?)", [line, slice, stage])
    @db.last_insert_row_id # 수량 0이 되어도 행은 지우지 않는다 (이력 연결용)
  end

  # 실제: create_event 228행. SOURCE_KEY 는 전역 유일 (같은 사건 두 번 금지)
  def create_event(type, i, hold_id: nil, hold_delta: nil)
    @db.execute("insert into work_event (command_id, source_key, event_type, effective_date, hold_id, hold_qty_delta) values (?,?,?,?,?,?)",
                [@cmd, i.fetch(:request_key), type, @day, hold_id, hold_delta])
    @db.last_insert_row_id
  rescue SQLite3::ConstraintException
    raise EngineError, "EVENT_COLLISION"
  end

  # 커밋 직전 검증. 실제 엔진은 "이번 사건이 건드린 행"만 보고, 여기서는 학습용으로 전체를 본다.
  # (전체 합계 방식은 데이터가 커지면 느려진다 → 2차 검토 N-1/C-3)
  def verify!
    errs = @db.execute(<<~SQL).map { |r| r["rule"] }
      -- R1 구획 보유량 = 그 구획 원장 ON_HAND_DELTA 합
      select 'R1_LEDGER' rule from stock_slice s
       where s.on_hand_qty <> (select coalesce(sum(on_hand_delta),0) from stock_ledger l where l.slice_id=s.slice_id)
      union all
      -- R2 구획 할당량 = 그 구획에 걸린 확보 open_qty 합
      select 'R2_ALLOCATION' from stock_slice s
       where s.allocated_qty <> (select coalesce(sum(open_qty),0) from stock_commitment c where c.slice_id=s.slice_id)
      union all
      -- R3 확보 open_qty = 그 확보 원장 COMMITMENT_DELTA 합
      select 'R3_COMMITMENT' from stock_commitment c
       where c.open_qty <> (select coalesce(sum(commitment_delta),0) from stock_ledger l where l.commitment_id=c.commitment_id)
      union all
      -- R4 K 미할당 예약 = 구획 미정 확보 합
      select 'R4_CTRL' from stock_avail_ctrl k
       where k.unalloc_reserved_qty <> (select coalesce(sum(open_qty),0) from stock_commitment where slice_id is null)
      union all
      -- R5 가용은 음수가 될 수 없다
      select 'R5_AVAILABLE' from v_availability where available < 0
    SQL
    raise EngineError, "INVARIANT #{errs.join(',')}" unless errs.empty?
  end

  # --- 작은 도우미들 ---------------------------------------------------------
  def available = @db.get_first_value("select available from v_availability")
  def held(slice) = @db.get_first_value("select coalesce(sum(hold_qty),0) from stock_hold where slice_id=? and released_at is null", slice)
  def location_type(id) = @db.get_first_value("select location_type from location where location_id=?", id)
  def slice!(id) = row("select * from stock_slice where slice_id=?", id)

  def positive!(q)
    raise EngineError, "QTY" unless q.is_a?(Integer) && q.positive?
    q
  end

  def row(sql, *args, allow_nil: false)
    r = @db.get_first_row(sql, args)
    raise EngineError, "NOT_FOUND" if r.nil? && !allow_nil
    r
  end

  def find_or_create_slice(location, lot)
    r = row("select slice_id from stock_slice where location_id=? and lot_id is ? and stock_status='AVAILABLE'", location, lot, allow_nil: true)
    return r["slice_id"] if r
    @db.execute("insert into stock_slice (location_id, lot_id) values (?,?)", [location, lot])
    @db.last_insert_row_id
  end
end

# =============================================================================
# 5) EX-007 재고 단계 재현 (결과표 4,7,8,10,11,13,15,16,17,19,20단계)
#    기대값 출처: app/prj001/results/PRJ-001-A7-v2.6-result.md
# =============================================================================
if $PROGRAM_NAME == __FILE__
  e  = MiniEngine.new
  db = e.db

  snapshot = lambda do
    q  = ->(sql) { db.get_first_value(sql).to_i }
    oh = ->(loc) { q.("select coalesce(sum(on_hand_qty),0) from stock_slice where location_id=#{loc}") }
    al = ->(loc) { q.("select coalesce(sum(allocated_qty),0) from stock_slice where location_id=#{loc}") }
    cq = ->(stage) { q.("select coalesce(sum(open_qty),0) from stock_commitment where commitment_stage='#{stage}'") }
    { S1: oh.(101), S2: oh.(201), S3: oh.(301), C0: cq.("UNALLOCATED"), C1: cq.("ALLOCATED"), C2: cq.("PICKED"),
      S2할당: al.(201), S3할당: al.(301),
      보류: q.("select coalesce(sum(hold_qty),0) from stock_hold where released_at is null"),
      가용: q.("select available from v_availability") }
  end

  print_ledger = lambda do |event_id|
    rows = db.execute("select * from stock_ledger where event_id=? order by leg_no", [event_id])
    ev = db.get_first_row("select * from work_event where event_id=?", [event_id])
    if rows.empty?
      puts "      원장 0행 (사건 #{ev['event_type']}, hold_qty_delta=#{ev['hold_qty_delta']})"
    else
      rows.each do |r|
        puts format("      leg%d  slice=%-4s commitment=%-4s  ON_HAND %+4d  COMMIT %+4d",
                    r["leg_no"], r["slice_id"] || "-", r["commitment_id"] || "-", r["on_hand_delta"], r["commitment_delta"])
      end
    end
  end

  ok = true
  ids = {}
  step = lambda do |no, title, code, input, expect|
    res = e.call(code, input)
    ids.merge!(res.transform_keys { |k| "#{no}.#{k}" })
    snap = snapshot.()
    diff = expect.reject { |k, v| snap[k] == v }
    ok &&= diff.empty?
    puts "#{format('%2d', no)}. #{title}  [#{code}]  #{diff.empty? ? 'OK' : "불일치 #{diff} 실제 #{snap}"}"
    print_ledger.(res["event_id"])
    puts "      현재 " + snap.map { |k, v| "#{k}=#{v}" }.join(" ")
    res
  end

  puts "=== EX-007 재고 단계 재현 ==="
  r4  = step.(4,  "반입확정 90",      "RECEIPT_CONFIRM", { request_key: "R4",  qty: 90, lot_id: 1 },
             { S1: 90, S2: 0, S3: 0, 가용: 0 })
  r7  = step.(7,  "1차 적치 60",      "PUTAWAY_EXECUTE", { request_key: "R7",  from_slice_id: r4["slice_id"], to_location_id: 201, qty: 60 },
             { S1: 30, S2: 60, 가용: 60 })
  step.(8,        "2차 적치 30",      "PUTAWAY_EXECUTE", { request_key: "R8",  from_slice_id: r4["slice_id"], to_location_id: 201, qty: 30 },
             { S1: 0, S2: 90, 가용: 90 })
  step.(10,       "재고예약 80",      "STOCK_RESERVE",   { request_key: "R10", outbound_line_id: 9001, qty: 80 },
             { C0: 80, 가용: 10 })
  r11 = step.(11, "재고할당 80",      "STOCK_ALLOCATE",  { request_key: "R11", outbound_line_id: 9001, slice_id: r7["slice_id"], qty: 80 },
             { C0: 0, C1: 80, S2할당: 80, 가용: 10 })
  r13 = step.(13, "1차 피킹 50",      "PICK_EXECUTE",    { request_key: "R13", commitment_id: r11["commitment_id"], qty: 50 },
             { S2: 40, S3: 50, C1: 30, C2: 50, S2할당: 30, S3할당: 50, 가용: 10 })
  step.(15,       "1차 반출확정 30",  "SHIP_CONFIRM",    { request_key: "R15", commitment_id: r13["commitment_id"], qty: 30 },
             { S3: 20, C2: 20, S3할당: 20, 가용: 10 })
  r16 = step.(16, "자유재고 5 보류",  "STOCK_HOLD",      { request_key: "R16", slice_id: r7["slice_id"], qty: 5 },
             { 보류: 5, 가용: 5 })
  step.(17,       "2차 피킹 30",      "PICK_EXECUTE",    { request_key: "R17", commitment_id: r11["commitment_id"], qty: 30 },
             { S2: 10, S3: 50, C1: 0, C2: 50, 가용: 5 })
  step.(19,       "2차 반출확정 50",  "SHIP_CONFIRM",    { request_key: "R19", commitment_id: r13["commitment_id"], qty: 50 },
             { S2: 10, S3: 0, C2: 0, 가용: 5 })
  step.(20,       "보류 5 해제",      "RELEASE_HOLD",    { request_key: "R20", hold_id: r16["hold_id"] },
             { S1: 0, S2: 10, S3: 0, 보류: 0, 가용: 10 })

  count = ->(t) { db.get_first_value("select count(*) from #{t}") }
  totals = { "WORK_EVENT" => 11, "STOCK_LEDGER" => 14, "STOCK_SLICE" => 3, "STOCK_COMMITMENT" => 3, "STOCK_HOLD" => 1 }
  totals.each { |t, n| ok &&= count.(t) == n }
  puts "\n최종 행 수: " + totals.keys.map { |t| "#{t}=#{count.(t)}(기대 #{totals[t]})" }.join(", ")

  # ---------------------------------------------------------------------------
  # 6) 안전장치 시연: 멱등 재처리 / 내용 충돌 / 실패 롤백 / 마감일
  # ---------------------------------------------------------------------------
  puts "\n=== 안전장치 시연 ==="
  before = totals.keys.to_h { |t| [t, count.(t)] }
  try = lambda do |label, code, input, expect|
    begin
      r = e.call(code, input)
      got = r["replayed"] ? "REPLAYED" : "SUCCESS"
    rescue EngineError => err
      got = err.message
    end
    same = totals.keys.all? { |t| count.(t) == before[t] }
    ok &&= got.start_with?(expect) && same
    puts "  #{label}: 결과=#{got}  테이블 변화 없음=#{same}"
  end
  try.("같은 요청 재전송(R19)", "SHIP_CONFIRM", { request_key: "R19", commitment_id: r13["commitment_id"], qty: 50 }, "REPLAYED")
  try.("같은 키·다른 수량(R19)", "SHIP_CONFIRM", { request_key: "R19", commitment_id: r13["commitment_id"], qty: 49 }, "REQUEST_CONFLICT")
  try.("주문 80 다 출고 후 추가 예약 11","STOCK_RESERVE", { request_key: "X1", outbound_line_id: 9001, qty: 11 }, "ORDER_LIMIT")
  try.("남은 스테이징 0인데 반출 1", "SHIP_CONFIRM", { request_key: "X2", commitment_id: r13["commitment_id"], qty: 1 }, "NOT_PICKED")
  try.("마감된 업무일에 보류",   "STOCK_HOLD", { request_key: "X3", slice_id: r7["slice_id"], qty: 1, day: "2026-12-15" }, "CLOSED")

  # 일부러 잘못 만든 Action: 사건과 원장은 썼는데 구획 현재량 갱신을 빼먹었다.
  # 중간까지 쓴 행이 있어도 verify! 가 R1 을 잡고, 트랜잭션 전체가 롤백된다.
  MiniEngine.class_eval do
    private def broken_receipt(i)
      ev = create_event("RECEIPT", i)
      @db.execute("insert into stock_ledger values (?,1,?,null,7,0)", [ev, i[:slice_id]])
      { "event_id" => ev }
    end
  end
  try.("원장만 쓰고 현재량 누락", "BROKEN_RECEIPT", { request_key: "X4", slice_id: r7["slice_id"] }, "INVARIANT R1_LEDGER")

  puts "\n#{ok ? 'PASS' : 'FAIL'} · EX-007 재고 11단계 수량과 원장 14행, 안전장치 6건"
  exit(ok ? 0 : 1)
end
