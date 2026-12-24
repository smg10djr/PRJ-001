// 화면 시안의 예시 자료와 수량 규칙. 서버와 DB를 쓰지 않는다. 규칙은 화면을 보여 주려고 단순화했고 실제 판정은 엔진이 한다.
"use strict";

const DAY = "2026-12-15";
const DOCK = 101, STAGING = 301;
const ZONES = [["in", "입고장"], ["st", "보관"], ["out", "출고 준비"]];
const zoneOf = (loc) => (loc < 200 ? "in" : loc < 300 ? "st" : "out");
const zoneName = (loc) => ZONES.find(([z]) => z === zoneOf(loc))[1];
// 상품 1은 EX-007의 상품이고 나머지는 지어낸 예시다.
const PRODUCTS = {
  1: ["NB01", "노트북"], 2: ["MN27", "27형 모니터"], 3: ["KB87", "무선 키보드"], 4: ["MS03", "무선 마우스"], 5: ["HS02", "블루투스 헤드셋"], 6: ["DK11", "USB-C 도킹 스테이션"],
  7: ["CB20", "HDMI 케이블 2m"], 8: ["AD65", "65W 충전기"], 9: ["SD1T", "외장 SSD 1TB"], 10: ["WC01", "웹캠"], 11: ["ST05", "노트북 거치대"], 12: ["RT60", "무선 공유기"]
};
const PARTIES = ["강남 대리점", "부산 대리점", "대전 대리점", "온라인몰 센터"];
const VENDORS = ["공급업체 A", "공급업체 B", "공급업체 C"];
const nm = (p) => PRODUCTS[p][1];
const code = (p) => PRODUCTS[p][0];

const sum = (list, f) => list.reduce((t, x) => t + f(x), 0);
const free = (s) => s.on - s.alloc - s.hold;
const eff = (l) => l.req - l.cancel;
const sliceOf = (st, id) => st.slices.find((s) => s.id === Number(id));
const at = (st, loc, p) => {
  let s = st.slices.find((x) => x.loc === loc && x.p === p);
  if (!s) st.slices.push((s = { id: Math.max(...st.slices.map((x) => x.id)) + 1, loc, p, on: 0, alloc: 0, hold: 0 }));
  return s;
};
const storage = (st, p) => st.slices.filter((s) => zoneOf(s.loc) === "st" && s.p === p);
const usable = (st, p) => storage(st, p).filter((s) => !s.count && free(s) > 0);
const pooled = (st, p) => sum(st.out.filter((l) => l.p === p), (l) => l.res - l.al);
const avail = (st, p) => sum(storage(st, p).filter((s) => !s.count), free) - pooled(st, p);
// 할당한 구획에서 n만큼 꺼낸다. 어느 구획에서 얼마나 줄었는지 넘겨준다.
const draw = (st, l, n, each) => {
  for (const id of Object.keys(l.from)) {
    const part = Math.min(n, l.from[id]);
    if (part <= 0) continue;
    l.from[id] -= part; n -= part;
    if (!l.from[id]) delete l.from[id];
    each(sliceOf(st, id), part);
  }
};
const places = (l) => Object.keys(l.from).map((id) => "위치 " + sliceOf(S, id).loc).join(", ") || "보관";

let S;

// 명령. max: 지금 처리할 수 있는 수량, run: 상태 변경, say: 바닥 도면 아래의 예고 문장, over: 넘겼을 때 [코드, 문구]
const A = {
  // 반입·적치
  arrive: { side: "in", verb: "도착", doc: "ARR", docLabel: "도착 문서 번호", max: (l) => l.plan - l.arrived, run: (st, l, n) => { l.arrived += n; },
    say: (l, n) => `${nm(l.p)} ${n}개가 입고장에 도착합니다. 반입 확정 전이라 보유는 늘지 않습니다.`, over: ["PLAN_LIMIT", "예정 수량보다 많이 받을 수 없습니다."] },
  inspect: { side: "in", verb: "검수", fail: true, max: (l) => l.arrived - l.pass - l.fail, run: (st, l, n, f) => { l.pass += n; l.fail += f.fail; },
    say: (l, n, f) => `합격 ${n}, 불합격 ${f.fail}. 합격한 수량만 반입 확정할 수 있습니다.`, over: ["ARRIVAL_LIMIT", "도착한 수량보다 많이 검수할 수 없습니다."] },
  confirm: { side: "in", verb: "반입 확정", doc: "RC", docLabel: "반입 전표 번호", max: (l) => l.pass - l.confirmed, run: (st, l, n) => { l.confirmed += n; at(st, DOCK, l.p).on += n; },
    say: (l, n) => `${nm(l.p)} 보유가 ${n} 늘어납니다. 적치하기 전에는 가용에 들어가지 않습니다.`, over: ["PASS_SHORTAGE", "합격한 수량보다 많이 확정할 수 없습니다."] },
  giveback: { side: "in", verb: "반송", max: (l) => l.fail - l.returned, run: (st, l, n) => { l.returned += n; },
    say: (l, n) => `불합격 ${n}개를 돌려보냅니다. 보유는 바뀌지 않습니다.`, over: ["CUSTODY_LIMIT", "불합격 수량보다 많이 반송할 수 없습니다."] },
  putTask: { side: "in", verb: "적치지시", doc: "TP", docLabel: "지시 문서 번호", to: true, max: (l) => l.confirmed - l.tasked, run: (st, l, n, f) => { l.tasked += n; l.to = f.to; },
    say: (l, n, f) => `입고장의 ${n}개를 위치 ${f.to}로 옮기라는 지시를 만듭니다.`, over: ["RECEIPT_LIMIT", "반입 확정 수량보다 많이 지시할 수 없습니다."] },
  putaway: { side: "in", verb: "적치", doc: "PA", docLabel: "적치 전표 번호", max: (l) => l.tasked - l.stored, run: (st, l, n) => { l.stored += n; at(st, DOCK, l.p).on -= n; at(st, l.to, l.p).on += n; },
    say: (l, n) => `${n}개가 입고장에서 위치 ${l.to}로 갑니다. 가용 ${avail(S, l.p)} → ${avail(S, l.p) + n}`, over: ["TASK_LIMIT", "지시한 수량보다 많이 적치할 수 없습니다."] },
  // 출고
  reserve: { side: "out", verb: "예약", doc: "RS", docLabel: "예약 전표 번호", max: (l) => Math.max(0, Math.min(eff(l) - l.res, avail(S, l.p))), run: (st, l, n) => { l.res += n; },
    say: (l, n) => `${nm(l.p)} 가용 ${avail(S, l.p)} → ${avail(S, l.p) - n}. 아직 구획은 정하지 않습니다.`,
    over: (l, n) => (n > eff(l) - l.res ? ["ORDER_LIMIT", "출고 지시 수량을 넘게 예약할 수 없습니다(이미 예약·출고한 수량 포함)."] : ["AVAILABLE", "가용 재고가 부족합니다."]) },
  allocate: { side: "out", verb: "할당", doc: "AL", docLabel: "할당 전표 번호", slice: true, max: (l) => l.res - l.al,
    run: (st, l, n, f) => { l.al += n; sliceOf(st, f.slice).alloc += n; l.from[f.slice] = (l.from[f.slice] || 0) + n; },
    say: (l, n, f) => `위치 ${sliceOf(S, f.slice).loc}의 빈 수량 ${free(sliceOf(S, f.slice))} 중 ${n}개를 이 주문에 묶습니다.`,
    check: (l, n, f) => (f.slice == null || n > free(sliceOf(S, f.slice))) && ["FREE_QTY", "이 구획의 빈 수량이 부족합니다(보유 - 할당 - 보류)."], over: ["POOL", "예약해 둔 수량이 부족합니다. 먼저 예약하세요."] },
  pickTask: { side: "out", verb: "피킹지시", doc: "TK", docLabel: "피킹지시 번호", max: (l) => l.al - l.task, run: (st, l, n) => { l.task += n; },
    say: (l, n) => `${places(l)}에서 ${n}개를 출고 준비로 옮기라는 지시를 만듭니다.`, over: ["ASSIGNED_LIMIT", "할당한 수량보다 많이 지시할 수 없습니다(이미 지시한 수량 포함)."] },
  pick: { side: "out", verb: "피킹", doc: "PK", docLabel: "피킹 전표 번호", max: (l) => l.task - l.pick,
    run: (st, l, n) => { l.pick += n; draw(st, l, n, (s, q) => { s.on -= q; s.alloc -= q; const d = at(st, STAGING, l.p); d.on += q; d.alloc += q; }); },
    say: (l, n) => `${n}개가 ${places(l)}에서 출고 준비로 갑니다. 보유 합계는 그대로입니다.`, over: ["TASK_LIMIT", "지시한 수량보다 많이 피킹할 수 없습니다."] },
  check: { side: "out", verb: "검수", fail: true, max: (l) => l.pick - l.pass - l.fail, run: (st, l, n, f) => { l.pass += n; l.fail += f.fail; },
    say: (l, n, f) => `합격 ${n}, 불합격 ${f.fail}. 합격한 수량만 출고할 수 있습니다.`, over: ["CHECK_LIMIT", "피킹한 수량보다 많이 검수할 수 없습니다(이미 검수한 수량 포함)."] },
  ship: { side: "out", verb: "출고 확정", doc: "SH", docLabel: "출고 전표 번호", max: (l) => l.pass - l.ship, run: (st, l, n) => { l.ship += n; const s = at(st, STAGING, l.p); s.on -= n; s.alloc -= n; },
    say: (l, n) => `출고 준비에서 ${n}개가 나갑니다. ${nm(l.p)} 보유가 ${n} 줄어듭니다.`, over: ["PASS_SHORTAGE", "검수에 합격한 수량이 부족합니다. 먼저 검수하세요."] },
  // 되돌리기와 예외. 같은 수량 칸에서 앞으로 가거나 뒤로 간다.
  unreserve: { side: "out", verb: "예약 해제", doc: "UR", docLabel: "해제 전표 번호", max: (l) => l.res - l.al, run: (st, l, n) => { l.res -= n; },
    say: (l, n) => `${nm(l.p)} 가용 ${avail(S, l.p)} → ${avail(S, l.p) + n} 주문 수량은 그대로입니다.`, over: ["POOL", "할당하지 않은 예약보다 많이 풀 수 없습니다."] },
  deallocate: { side: "out", verb: "할당 해제", doc: "DA", docLabel: "해제 전표 번호", max: (l) => l.al - l.task, run: (st, l, n) => { l.al -= n; draw(st, l, n, (s, q) => { s.alloc -= q; }); },
    say: (l, n) => `${places(l)}에 묶은 ${n}개를 풉니다. 예약은 남습니다.`, over: ["ASSIGNED_LIMIT", "지시하지 않은 할당보다 많이 풀 수 없습니다."] },
  taskCancel: { side: "out", verb: "피킹지시 취소", doc: "TC", docLabel: "취소 전표 번호", max: (l) => l.task - l.pick, run: (st, l, n) => { l.task -= n; },
    say: (l, n) => `피킹하지 않은 지시 ${n}개를 취소합니다. 할당은 남습니다.`, over: ["TASK_LIMIT", "남은 지시보다 많이 취소할 수 없습니다."] },
  shortage: { side: "out", verb: "부족 신고", doc: "PS", docLabel: "부족 전표 번호", whole: true, max: (l) => l.task - l.pick,
    run: (st, l, n) => {
      l.task -= n; l.al -= n; l.res -= n;
      draw(st, l, n, (s, q) => { s.alloc -= q; s.hold += q; s.count = true; st.counts.push({ id: st.counts.length + 1, slice: s.id, p: s.p, loc: s.loc, short: q, status: "need", book: s.on }); });
      const other = usable(st, l.p).find((s) => free(s) >= n);
      if (other && avail(st, l.p) >= n) { l.res += n; l.al += n; other.alloc += n; l.from[other.id] = (l.from[other.id] || 0) + n; }
    },
    say: (l, n) => `${places(l)}의 ${n}개를 보류하고, 실사가 끝날 때까지 이 구획을 쓰지 않습니다.`, over: ["SHORT_QTY", "부족은 남은 지시 수량 전부로 신고합니다."] },
  pickReturn: { side: "out", verb: "피킹 되돌림", doc: "PR", docLabel: "되돌림 전표 번호", max: (l) => l.pick - l.ship - l.fail,
    run: (st, l, n) => { l.pick -= n; l.task -= n; l.pass = Math.min(l.pass, l.pick - l.fail); const s = at(st, STAGING, l.p); s.on -= n; s.alloc -= n; const d = storage(st, l.p).find((x) => !x.count) || at(st, 201, l.p); d.on += n; d.alloc += n; l.from[d.id] = (l.from[d.id] || 0) + n; },
    say: (l, n) => `${n}개를 저장 위치로 되돌립니다. 그만큼의 검수 합격은 무효가 됩니다.`, over: ["PICKED_LIMIT", "출고하지 않은 피킹 수량보다 많이 되돌릴 수 없습니다."] },
  orderCancel: { side: "out", verb: "주문 취소", doc: "OC", docLabel: "취소 전표 번호", manager: true, max: (l) => eff(l) - l.pick,
    run: (st, l, n) => {
      l.cancel += n; const top = eff(l); l.res = Math.min(l.res, top); l.task = Math.min(l.task, top);
      if (l.al > top) { const cut = l.al - top; l.al = top; draw(st, l, cut, (s, q) => { s.alloc -= q; }); }
    },
    say: (l, n) => `주문 수량 ${n}개를 취소합니다. 취소는 되돌릴 수 없습니다.`, over: ["RETURN_REQUIRED", "피킹한 수량은 먼저 되돌려야 취소할 수 있습니다."] }
};

// 단계. cur: 누적 수량, cap: 앞 단계의 누적 수량, act: 그 단계를 처리하는 명령, back: 되돌리는 명령
const STEPS = {
  in: [
    { name: "예정", cur: (l) => l.plan },
    { name: "도착", cur: (l) => l.arrived, act: "arrive" },
    { name: "검수", cur: (l) => l.pass, fail: (l) => l.fail, act: "inspect" },
    { name: "반입 확정", cur: (l) => l.confirmed, act: "confirm" },
    { name: "반송", from: (l) => l.pass, cur: (l) => l.returned, act: "giveback", only: (l) => l.fail > 0 },
    { name: "적치지시", cur: (l) => l.tasked, act: "putTask" },
    { name: "적치", cur: (l) => l.stored, act: "putaway" }
  ],
  out: [
    { name: "지시", cur: eff },
    { name: "예약", cur: (l) => l.res, act: "reserve", want: (l) => eff(l) - l.res },
    { name: "할당", cur: (l) => l.al, act: "allocate", back: ["unreserve"] },
    { name: "피킹지시", cur: (l) => l.task, act: "pickTask", back: ["deallocate"] },
    { name: "피킹", cur: (l) => l.pick, act: "pick", back: ["shortage", "taskCancel"] },
    { name: "출고 검수", cur: (l) => l.pass, fail: (l) => l.fail, act: "check", back: ["pickReturn"] },
    { name: "출고 확정", cur: (l) => l.ship, act: "ship", back: ["pickReturn"] }
  ]
};

const lineOf = (st, side, id) => st[side].find((l) => l.id === id);
const gaps = (side, l) => STEPS[side].filter((s) => s.act && A[s.act].max(l) > 0);
const nextGap = (side, l) => { const g = gaps(side, l); return g.filter((s) => s.act !== "giveback").pop() || g.pop(); };
const docNo = (prefix) => `${prefix}-1215-${String(S.serial[prefix]).padStart(3, "0")}`;

// 입력을 검사한다. 문제가 있으면 [코드, 문구]
function problem(side, id, key, f) {
  const a = A[key], l = lineOf(S, side, id), n = f.qty;
  const whole = (v) => Number.isInteger(v) && v >= 0;
  if (!whole(n) || (a.fail && !whole(f.fail)) || n + (a.fail ? f.fail : 0) <= 0) return ["QTY", "수량은 1 이상의 정수로 입력하세요."];
  if (a.whole && n !== a.max(l)) return a.over;
  if (n + (a.fail ? f.fail : 0) > a.max(l)) return typeof a.over === "function" ? a.over(l, n) : a.over;
  return (a.check && a.check(l, n, f)) || null;
}
function newForm(side, id, key) {
  const a = A[key], l = lineOf(S, side, id);
  const f = { qty: a.max(l), fail: 0, doc: a.doc ? docNo(a.doc) : "", date: DAY, to: l.to };
  if (a.slice) {
    const best = usable(S, l.p).sort((x, y) => free(y) - free(x))[0];
    f.slice = best ? best.id : null;
    if (best) f.qty = Math.min(f.qty, free(best));
  }
  return f;
}
const record = (by, verb, no, p, qty, doc, side, id) => {
  S.clock += 60 + ((S.log.length * 37) % 170);
  const m = Math.floor(S.clock / 60);
  S.log.push({ time: `${String(Math.floor(m / 60)).padStart(2, "0")}:${String(m % 60).padStart(2, "0")}`, by, verb, no, p, qty, doc, side, id });
};
function execute(side, id, key, f, by) {
  const a = A[key], l = lineOf(S, side, id);
  a.run(S, l, f.qty, f);
  if (a.doc) S.serial[a.doc] += 1;
  record(by, a.verb, l.no, l.p, f.qty + (a.fail ? f.fail : 0), a.doc ? f.doc : "", side, id);
}

// 예시 자료: 처음 재고에서 명령을 차례로 실행해 만든다. 그래서 수량과 이력이 서로 맞는다.
function seed() {
  const stock = [[201, 1, 96], [202, 1, 40], [203, 2, 180], [204, 2, 60], [205, 3, 240], [206, 4, 320], [207, 5, 64], [208, 6, 85], [209, 7, 600], [210, 8, 210], [211, 9, 48], [212, 10, 130], [212, 11, 75], [208, 12, 54], [205, 7, 150]];
  S = {
    slices: stock.map(([loc, p, on], i) => ({ id: i + 1, loc, p, on, alloc: 0, hold: 0 })), in: [], out: [], counts: [], holds: [], log: [], clock: 8 * 3600,
    serial: Object.fromEntries(["ARR", "RC", "TP", "PA", "RS", "AL", "TK", "PK", "SH", "UR", "DA", "TC", "PS", "PR", "OC", "HD", "CNT", "CC", "CD"].map((k) => [k, 1]))
  };
  // [상품, 납품처, 지시, 예약, 할당, 피킹지시, 피킹, 합격, 불합격, 출고]
  const out = [
    [1, 0, 80, 80, 80, 80, 50, 50, 0, 30], [4, 3, 120, 120, 120, 120, 120, 120, 0, 120], [2, 1, 60, 60, 60, 60, 60, 60, 0, 60], [7, 3, 200, 200, 200, 200, 200, 200, 0, 200],
    [3, 0, 45, 45, 45, 45, 45, 45, 0, 45], [8, 2, 90, 90, 90, 90, 90, 90, 0, 0], [6, 1, 30, 30, 30, 30, 30, 24, 6, 0], [2, 3, 48, 48, 48, 48, 48, 0, 0, 0],
    [3, 3, 100, 100, 100, 100, 72, 0, 0, 0], [4, 1, 85, 85, 85, 85, 0, 0, 0, 0], [5, 0, 40, 40, 40, 40, 28, 28, 0, 28], [10, 2, 55, 55, 55, 55, 55, 55, 0, 20],
    [7, 0, 150, 150, 150, 150, 0, 0, 0, 0], [9, 3, 36, 36, 36, 0, 0, 0, 0, 0], [11, 1, 24, 24, 24, 0, 0, 0, 0, 0], [8, 0, 60, 60, 0, 0, 0, 0, 0, 0],
    [12, 2, 40, 40, 0, 0, 0, 0, 0, 0], [2, 0, 35, 35, 0, 0, 0, 0, 0, 0], [10, 3, 30, 0, 0, 0, 0, 0, 0, 0], [6, 3, 25, 0, 0, 0, 0, 0, 0, 0], [9, 1, 20, 0, 0, 0, 0, 0, 0, 0], [12, 0, 18, 0, 0, 0, 0, 0, 0, 0], [3, 2, 60, 0, 0, 0, 0, 0, 0, 0]
  ];
  // [상품, 공급처, 예정, 도착, 합격, 불합격, 확정, 반송, 적치지시, 적치, 도착 위치]
  const inb = [
    [1, 0, 100, 100, 90, 10, 90, 10, 90, 60, 201], [3, 1, 200, 200, 200, 0, 200, 0, 200, 200, 205], [7, 2, 500, 500, 500, 0, 500, 0, 500, 320, 209], [9, 0, 60, 60, 57, 3, 57, 0, 0, 0, 211],
    [5, 1, 120, 120, 118, 2, 0, 0, 0, 0, 207], [2, 0, 80, 80, 0, 0, 0, 0, 0, 0, 203], [10, 2, 150, 90, 0, 0, 0, 0, 0, 0, 212], [12, 1, 60, 60, 60, 0, 60, 0, 60, 0, 208],
    [6, 0, 40, 0, 0, 0, 0, 0, 0, 0, 208], [8, 2, 300, 0, 0, 0, 0, 0, 0, 0, 210], [11, 1, 50, 0, 0, 0, 0, 0, 0, 0, 212], [4, 0, 240, 240, 240, 0, 240, 0, 240, 240, 206]
  ];
  const by = (i) => (i % 5 === 3 ? "demo-manager" : "demo-operator");
  const play = (side, id, key, qty, extra, i) => { if (qty > 0 || (extra && extra.fail)) execute(side, id, key, { ...newForm(side, id, key), qty, ...extra }, by(i)); };
  inb.forEach((r, i) => S.in.push({ id: i + 1, no: `PO-1215-${String(i + 1).padStart(3, "0")}`, p: r[0], vendor: VENDORS[r[1]], plan: r[2], arrived: 0, pass: 0, fail: 0, confirmed: 0, returned: 0, tasked: 0, stored: 0, to: r[10] }));
  out.forEach((r, i) => S.out.push({ id: i + 1, no: `SO-1215-${String(i + 1).padStart(3, "0")}`, p: r[0], party: PARTIES[r[1]], req: r[2], cancel: 0, res: 0, al: 0, task: 0, pick: 0, pass: 0, fail: 0, ship: 0, from: {} }));
  ["arrive:3", "inspect:4", "confirm:6", "giveback:7", "putTask:8", "putaway:9"].forEach((s) => { const [key, c] = s.split(":"); inb.forEach((r, i) => play("in", i + 1, key, r[c], key === "inspect" ? { fail: r[5] } : null, i)); });
  ["reserve:3", "allocate:4", "pickTask:5", "pick:6", "check:7", "ship:9"].forEach((s) => { const [key, c] = s.split(":"); out.forEach((r, i) => play("out", i + 1, key, r[c], key === "check" ? { fail: r[8] } : null, i)); });
  // 부족 신고 뒤 실사 승인을 기다리는 건
  play("out", 11, "shortage", 12, null, 0);
  const c = S.counts[0];
  Object.assign(c, { status: "registered", counted: c.book - 14, by: "demo-operator", ref: docNo("CNT") }); S.serial.CNT += 1;
  record("demo-operator", "실사 등록", `실사 ${c.id}`, c.p, c.counted, c.ref);
  const h = at(S, 212, 10); h.hold += 15;
  S.holds.push({ id: 1, slice: h.id, qty: 15, reason: "RECALL_REVIEW", doc: docNo("HD"), by: "demo-manager" }); S.serial.HD += 1;
  record("demo-manager", "보류", "위치 212", 10, 15, S.holds[0].doc);
}
seed();
