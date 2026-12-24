// PRJ-001 WMS 화면 시안의 동작. 서버와 DB를 쓰지 않는다. 수량 규칙은 화면을 보여 주기 위한 단순화이고
// 실제 판정은 엔진이 한다. 자료는 모두 지어낸 예시다(SO1은 EX-007 STEP 15 시점의 수량).
"use strict";

const DAY = "2026-12-15";
// 상품 1은 EX-007의 상품(NB01 노트북, EA)이고 나머지는 지어낸 예시다.
const PRODUCTS = { 1: ["NB01", "노트북"], 2: ["MN01", "모니터"], 3: ["KB01", "키보드"], 4: ["MS01", "마우스"], 5: ["HS01", "헤드셋"] };
const nm = (p) => PRODUCTS[p][1];
const LOCS = { 1: "in", 2: "st", 4: "st", 5: "st", 3: "out" };
const ZONES = [["in", "입고장"], ["st", "보관"], ["out", "출고 준비"]];
const SCREENS = [["home", "오늘 할 일"], ["in", "반입·적치"], ["out", "출고"], ["stock", "재고·보류"], ["ex", "예외·실사"]];

const seed = () => ({
  slices: [
    { id: 1, loc: 1, p: 3, on: 30, alloc: 0, hold: 0 },
    { id: 2, loc: 2, p: 1, on: 40, alloc: 30, hold: 0 },
    { id: 3, loc: 4, p: 2, on: 120, alloc: 0, hold: 0 },
    { id: 4, loc: 4, p: 4, on: 25, alloc: 15, hold: 0 },
    { id: 5, loc: 5, p: 3, on: 50, alloc: 0, hold: 0 },
    { id: 6, loc: 5, p: 5, on: 12, alloc: 0, hold: 5, count: true },
    { id: 7, loc: 3, p: 1, on: 20, alloc: 20, hold: 0 },
    { id: 8, loc: 3, p: 4, on: 45, alloc: 45, hold: 0 }
  ],
  inb: [
    { id: 2, no: "PO-002", p: 2, plan: 90, arrived: 90, pass: 80, fail: 10, confirmed: 0, returned: 0, tasked: 0, stored: 0, to: 4 },
    { id: 3, no: "PO-003", p: 3, plan: 80, arrived: 80, pass: 80, fail: 0, confirmed: 80, returned: 0, tasked: 80, stored: 50, to: 5 },
    { id: 5, no: "PO-005", p: 1, plan: 40, arrived: 40, pass: 0, fail: 0, confirmed: 0, returned: 0, tasked: 0, stored: 0, to: 2 },
    { id: 4, no: "PO-004", p: 4, plan: 60, arrived: 0, pass: 0, fail: 0, confirmed: 0, returned: 0, tasked: 0, stored: 0, to: 4 },
    { id: 1, no: "PO-001", p: 1, plan: 100, arrived: 100, pass: 90, fail: 10, confirmed: 90, returned: 10, tasked: 90, stored: 90, to: 2 }
  ],
  out: [
    { id: 1, no: "SO1", p: 1, req: 80, cancel: 0, res: 80, al: 80, task: 80, pick: 50, pass: 50, fail: 0, ship: 30, from: { 2: 30 } },
    { id: 4, no: "SO4", p: 4, req: 60, cancel: 0, res: 60, al: 60, task: 60, pick: 45, pass: 45, fail: 0, ship: 0, from: { 4: 15 } },
    { id: 2, no: "SO2", p: 2, req: 100, cancel: 0, res: 100, al: 0, task: 0, pick: 0, pass: 0, fail: 0, ship: 0, from: {} },
    { id: 3, no: "SO3", p: 3, req: 40, cancel: 0, res: 0, al: 0, task: 0, pick: 0, pass: 0, fail: 0, ship: 0, from: {} },
    { id: 5, no: "SO5", p: 5, req: 25, cancel: 0, res: 20, al: 20, task: 20, pick: 20, pass: 20, fail: 0, ship: 20, from: {} },
    { id: 6, no: "SO6", p: 2, req: 10, cancel: 0, res: 10, al: 10, task: 10, pick: 10, pass: 10, fail: 0, ship: 10, from: {} }
  ],
  counts: [{ id: 1, slice: 6, p: 5, loc: 5, short: 5, status: "registered", book: 12, counted: 8, by: "demo-operator", ref: "CNT-001" }],
  holds: [],
  serial: { RC: 2, TP: 4, PA: 4, RS: 4, AL: 4, TK: 4, PK: 5, SH: 4, UR: 1, DA: 1, TC: 1, PS: 2, PR: 1, OC: 1, H: 1, CNT: 2, CC: 1, ARR: 5, CD: 1 }
});

let S = seed();
let ui = { screen: "home", sel: { in: 2, out: 1 }, open: null, form: {}, err: null, notice: null, product: null };
let role = "demo-operator";

const $ = (q, root = document) => root.querySelector(q);
const esc = (v) => String(v).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const sum = (list, f) => list.reduce((t, x) => t + f(x), 0);
const free = (s) => s.on - s.alloc - s.hold;
const eff = (l) => l.req - l.cancel;
const sliceOf = (st, id) => st.slices.find((s) => s.id === Number(id));
const at = (st, loc, p) => {
  let s = st.slices.find((x) => x.loc === loc && x.p === p);
  if (!s) st.slices.push((s = { id: Math.max(...st.slices.map((x) => x.id)) + 1, loc, p, on: 0, alloc: 0, hold: 0 }));
  return s;
};
const storage = (st, p) => st.slices.filter((s) => LOCS[s.loc] === "st" && s.p === p);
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

// 명령. max: 지금 처리할 수 있는 수량, run: 상태 변경, say: 바닥 도면 아래의 예고 문장, over: 넘겼을 때 [코드, 문구]
const A = {
  // 반입·적치
  arrive: { side: "in", verb: "도착", doc: "ARR", docLabel: "도착 문서 번호", max: (l) => l.plan - l.arrived, run: (st, l, n) => { l.arrived += n; },
    say: (l, n) => `${nm(l.p)} ${n}개가 입고장에 도착합니다. 반입 확정 전이라 보유는 늘지 않습니다.`, over: ["PLAN_LIMIT", "예정 수량보다 많이 받을 수 없습니다."] },
  inspect: { side: "in", verb: "검수", fail: true, max: (l) => l.arrived - l.pass - l.fail, run: (st, l, n, f) => { l.pass += n; l.fail += f.fail; },
    say: (l, n, f) => `합격 ${n}, 불합격 ${f.fail}. 합격한 수량만 반입 확정할 수 있습니다.`, over: ["ARRIVAL_LIMIT", "도착한 수량보다 많이 검수할 수 없습니다."] },
  confirm: { side: "in", verb: "반입 확정", doc: "RC", docLabel: "반입 전표 번호", max: (l) => l.pass - l.confirmed, run: (st, l, n) => { l.confirmed += n; at(st, 1, l.p).on += n; },
    say: (l, n) => `${nm(l.p)} 보유가 ${n} 늘어납니다. 적치하기 전에는 가용에 들어가지 않습니다.`, over: ["PASS_SHORTAGE", "합격한 수량보다 많이 확정할 수 없습니다."] },
  giveback: { side: "in", verb: "반송", max: (l) => l.fail - l.returned, run: (st, l, n) => { l.returned += n; },
    say: (l, n) => `불합격 ${n}개를 돌려보냅니다. 보유는 바뀌지 않습니다.`, over: ["CUSTODY_LIMIT", "불합격 수량보다 많이 반송할 수 없습니다."] },
  putTask: { side: "in", verb: "적치지시", doc: "TP", docLabel: "지시 문서 번호", to: true, max: (l) => l.confirmed - l.tasked, run: (st, l, n, f) => { l.tasked += n; l.to = f.to; },
    say: (l, n, f) => `입고장의 ${n}개를 위치 ${f.to}로 옮기라는 지시를 만듭니다.`, over: ["RECEIPT_LIMIT", "반입 확정 수량보다 많이 지시할 수 없습니다."] },
  putaway: { side: "in", verb: "적치", doc: "PA", docLabel: "적치 전표 번호", max: (l) => l.tasked - l.stored, run: (st, l, n) => { l.stored += n; at(st, 1, l.p).on -= n; at(st, l.to, l.p).on += n; },
    say: (l, n) => `${n}개가 입고장에서 위치 ${l.to}로 갑니다. 가용 ${avail(S, l.p)}에서 ${avail(S, l.p) + n}.`, over: ["TASK_LIMIT", "지시한 수량보다 많이 적치할 수 없습니다."] },
  // 출고
  reserve: { side: "out", verb: "예약", doc: "RS", docLabel: "예약 전표 번호", max: (l) => Math.max(0, Math.min(eff(l) - l.res, avail(S, l.p))), run: (st, l, n) => { l.res += n; },
    say: (l, n) => `${nm(l.p)} 가용 ${avail(S, l.p)}에서 ${avail(S, l.p) - n}. 아직 구획은 정하지 않습니다.`,
    over: (l, n) => (n > eff(l) - l.res ? ["ORDER_LIMIT", "출고 지시 수량을 넘게 예약할 수 없습니다(이미 예약·출고한 수량 포함)."] : ["AVAILABLE", "가용 재고가 부족합니다."]) },
  allocate: { side: "out", verb: "할당", doc: "AL", docLabel: "할당 전표 번호", slice: true, max: (l) => l.res - l.al,
    run: (st, l, n, f) => { l.al += n; sliceOf(st, f.slice).alloc += n; l.from[f.slice] = (l.from[f.slice] || 0) + n; },
    say: (l, n, f) => `위치 ${sliceOf(S, f.slice).loc}의 빈 수량 ${free(sliceOf(S, f.slice))} 중 ${n}개를 이 주문에 묶습니다.`,
    check: (l, n, f) => n > free(sliceOf(S, f.slice)) && ["FREE_QTY", "이 구획의 빈 수량이 부족합니다(보유 - 할당 - 보류)."], over: ["POOL", "예약해 둔 수량이 부족합니다. 먼저 예약하세요."] },
  pickTask: { side: "out", verb: "피킹지시", doc: "TK", docLabel: "피킹지시 번호", max: (l) => l.al - l.task, run: (st, l, n) => { l.task += n; },
    say: (l, n) => `${places(l)}에서 ${n}개를 출고 준비로 옮기라는 지시를 만듭니다.`, over: ["ASSIGNED_LIMIT", "할당한 수량보다 많이 지시할 수 없습니다(이미 지시한 수량 포함)."] },
  pick: { side: "out", verb: "피킹", doc: "PK", docLabel: "피킹 전표 번호", max: (l) => l.task - l.pick,
    run: (st, l, n) => { l.pick += n; draw(st, l, n, (s, q) => { s.on -= q; s.alloc -= q; const d = at(st, 3, l.p); d.on += q; d.alloc += q; }); },
    say: (l, n) => `${n}개가 ${places(l)}에서 출고 준비로 갑니다. 보유 합계는 그대로입니다.`, over: ["TASK_LIMIT", "지시한 수량보다 많이 피킹할 수 없습니다."] },
  check: { side: "out", verb: "검수", fail: true, max: (l) => l.pick - l.pass - l.fail, run: (st, l, n, f) => { l.pass += n; l.fail += f.fail; },
    say: (l, n, f) => `합격 ${n}, 불합격 ${f.fail}. 합격한 수량만 출고할 수 있습니다.`, over: ["CHECK_LIMIT", "피킹한 수량보다 많이 검수할 수 없습니다(이미 검수한 수량 포함)."] },
  ship: { side: "out", verb: "출고 확정", doc: "SH", docLabel: "출고 전표 번호", max: (l) => l.pass - l.ship, run: (st, l, n) => { l.ship += n; const s = at(st, 3, l.p); s.on -= n; s.alloc -= n; },
    say: (l, n) => `출고 준비에서 ${n}개가 나갑니다. ${nm(l.p)} 보유가 ${n} 줄어듭니다.`, over: ["PASS_SHORTAGE", "검수에 합격한 수량이 부족합니다. 먼저 검수하세요."] },
  // 되돌리기와 예외. 같은 수량 칸에서 앞으로 가거나 뒤로 간다.
  unreserve: { side: "out", verb: "예약 해제", doc: "UR", docLabel: "해제 전표 번호", max: (l) => l.res - l.al, run: (st, l, n) => { l.res -= n; },
    say: (l, n) => `${nm(l.p)} 가용 ${avail(S, l.p)}에서 ${avail(S, l.p) + n}. 주문 수량은 그대로입니다.`, over: ["POOL", "할당하지 않은 예약보다 많이 풀 수 없습니다."] },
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
    run: (st, l, n) => { l.pick -= n; l.task -= n; l.pass = Math.min(l.pass, l.pick - l.fail); const s = at(st, 3, l.p); s.on -= n; s.alloc -= n; const d = storage(st, l.p).find((x) => !x.count) || at(st, 2, l.p); d.on += n; d.alloc += n; l.from[d.id] = (l.from[d.id] || 0) + n; },
    say: (l, n) => `${n}개를 저장 위치로 되돌립니다. 그만큼의 검수 합격은 무효가 됩니다.`, over: ["PICKED_LIMIT", "출고하지 않은 피킹 수량보다 많이 되돌릴 수 없습니다."] },
  orderCancel: { side: "out", verb: "주문 취소", doc: "OC", docLabel: "취소 전표 번호", manager: true, max: (l) => eff(l) - l.pick,
    run: (st, l, n) => {
      l.cancel += n; const top = eff(l); l.res = Math.min(l.res, top); l.task = Math.min(l.task, top);
      if (l.al > top) { const cut = l.al - top; l.al = top; draw(st, l, cut, (s, q) => { s.alloc -= q; }); }
    },
    say: (l, n) => `주문 수량 ${n}개를 취소합니다. 취소는 되돌릴 수 없습니다.`, over: ["RETURN_REQUIRED", "피킹한 수량은 먼저 되돌려야 취소할 수 있습니다."] }
};

// 단계. cur: 누적 수량, cap: 앞 단계의 누적 수량, act: 노란 칸을 처리하는 명령, back: 같은 칸을 되돌리는 명령
const STEPS = {
  in: [
    { name: "예정", cur: (l) => l.plan },
    { name: "도착", cur: (l) => l.arrived, act: "arrive", zone: "in" },
    { name: "검수", cur: (l) => l.pass, fail: (l) => l.fail, act: "inspect", zone: "in" },
    { name: "반입 확정", cur: (l) => l.confirmed, act: "confirm", zone: "in" },
    { name: "반송", from: (l) => l.pass, cur: (l) => l.returned, act: "giveback", zone: "in", only: (l) => l.fail > 0 },
    { name: "적치지시", cur: (l) => l.tasked, act: "putTask", zone: "in" },
    { name: "적치", cur: (l) => l.stored, act: "putaway", zone: "in" }
  ],
  out: [
    { name: "지시", cur: eff },
    { name: "예약", cur: (l) => l.res, act: "reserve", zone: "desk", want: (l) => eff(l) - l.res },
    { name: "할당", cur: (l) => l.al, act: "allocate", back: ["unreserve"], zone: "desk" },
    { name: "피킹지시", cur: (l) => l.task, act: "pickTask", back: ["deallocate"], zone: "desk" },
    { name: "피킹", cur: (l) => l.pick, act: "pick", back: ["shortage", "taskCancel"], zone: "st" },
    { name: "출고 검수", cur: (l) => l.pass, fail: (l) => l.fail, act: "check", back: ["pickReturn"], zone: "out" },
    { name: "출고 확정", cur: (l) => l.ship, act: "ship", back: ["pickReturn"], zone: "out" }
  ]
};
const can = (key) => role !== "demo-viewer" && (!A[key].manager || role === "demo-manager");
const gaps = (side, l) => STEPS[side].filter((s) => s.act && A[s.act].max(l) > 0);
const nextGap = (side, l) => { const g = gaps(side, l); return g.filter((s) => s.act !== "giveback").pop() || g.pop(); };
const lineOf = (st, side, id) => (side === "in" ? st.inb : st.out).find((l) => l.id === id);

/* ---------- 바닥 도면 ---------- */
const segs = (before, after) => {
  const kinds = { free: [free(before), free(after)], alloc: [before.alloc, after.alloc], hold: [before.hold, after.hold] };
  const list = Object.entries(kinds).map(([k, [b, a]]) => [k, Math.min(b, a)]);
  const leave = before.on - after.on;
  const change = sum(Object.values(kinds), ([b, a]) => Math.max(0, a - b));
  if (leave > 0) list.push(["leave", leave]); else if (change > 0) list.push(["move", change]);
  return list.filter(([, n]) => n > 0);
};
const segHtml = (list) => list.map(([k, n]) => `<span class="seg ${k}" style="--n:${n}">${n}</span>`).join("");
const palletHtml = (key, p, total, inner, lit) =>
  `<div class="pallet${lit ? "" : " dim"}" style="--q:${total};view-transition-name:pal-${key}" title="${nm(p)}, ${total}개"><div class="pallet-name">${nm(p)}</div><div class="pallet-bar">${inner}</div></div>`;

function drawFloor() {
  const next = preview();
  const focus = focusProduct();
  const all = next || S;
  const old = (s) => sliceOf(S, s.id) || { on: 0, alloc: 0, hold: 0 };
  const lane = (loc) => all.slices.filter((s) => s.loc === loc).map((s) => {
    const list = segs(old(s), s);
    const total = sum(list, ([, n]) => n);
    return total ? palletHtml("s" + s.id, s.p, total, segHtml(list), !focus || focus === s.p) : "";
  }).join("");
  const waiting = all.inb.map((l) => {
    const was = lineOf(S, "in", l.id);
    const a = l.arrived - l.confirmed - l.returned, b = was.arrived - was.confirmed - was.returned;
    const list = [["pend", Math.min(a, b)], [a > b ? "move" : "leave", Math.abs(a - b)]].filter(([, n]) => n > 0);
    return list.length ? palletHtml("w" + l.id, l.p, Math.max(a, b), segHtml(list), !focus || focus === l.p) : "";
  }).join("");
  const none = '<span class="empty-lane">비어 있음</span>';
  const total = (z) => sum(S.slices.filter((s) => LOCS[s.loc] === z), (s) => s.on);
  $("#floor").innerHTML = ZONES.map(([z, name]) => {
    const lanes = z === "in"
      ? `<div class="lane"><span class="lane-no word">확정<br>전</span><div class="lane-body">${waiting || none}</div></div>` : "";
    return `<div class="zone"><div class="zone-name"><span>${name}</span><span>보유 <span class="num">${total(z)}</span></span></div>${lanes}${
      Object.keys(LOCS).filter((loc) => LOCS[loc] === z).map((loc) => `<div class="lane"><span class="lane-no" title="위치 ${loc}">${loc}</span><div class="lane-body">${lane(Number(loc)) || none}</div></div>`).join("")}</div>`;
  }).join("");
  $("#floor").setAttribute("aria-label", ZONES.map(([z, n]) => `${n} 보유 ${total(z)}`).join(", ") + ". 자세한 수량은 재고·보류 화면의 표에 있습니다.");
  $("#floor").classList.toggle("focused", Boolean(focus));
  fitFloor();
  const o = ui.open;
  $("#say").textContent = next && o ? A[o.key].say(lineOf(S, o.side, o.id), ui.form.qty, ui.form)
    : focus ? `${nm(focus)} 가용 ${avail(S, focus)}, 보유 ${sum(S.slices.filter((s) => s.p === focus), (s) => s.on)}${avail(S, focus) < 0 ? ". 예약이 공급보다 많습니다." : ""}` : "막대 길이는 실제 수량 비율입니다.";
}
// 모든 칸이 같은 축척을 쓰도록 가장 빡빡한 칸에 맞춘다.
function fitFloor() {
  const lanes = [...document.querySelectorAll(".lane-body")].map((b) => {
    const pallets = [...b.querySelectorAll(".pallet")].filter((p) => p.offsetParent); // 숨긴 막대는 재지 않는다
    return pallets.length ? (b.clientWidth - 5 * pallets.length) / sum(pallets, (p) => Number(p.style.getPropertyValue("--q"))) : Infinity;
  });
  const k = Math.max(0.2, Math.min(4, ...lanes));
  $("#floor").style.setProperty("--k", k.toFixed(3));
  // 숫자가 들어가지 않는 칸은 숫자를 감춘다. 정확한 값은 막대 설명과 재고 표에 있다.
  document.querySelectorAll("#floor .seg").forEach((g) => { g.classList.toggle("tight", Number(g.textContent) * k < g.textContent.length * 8 + 1); });
}
function focusProduct() {
  if (ui.screen === "in" || ui.screen === "out") return lineOf(S, ui.screen, ui.sel[ui.screen]).p;
  return ui.screen === "stock" ? ui.product : null;
}
function preview() {
  const o = ui.open;
  if (!o || !A[o.key]) return null;
  if (problem(o)) return null;
  const st = structuredClone(S);
  A[o.key].run(st, lineOf(st, o.side, o.id), ui.form.qty, ui.form);
  return st;
}
// 입력을 검사한다. 문제가 있으면 [코드, 문구]
function problem(o) {
  const a = A[o.key], l = lineOf(S, o.side, o.id), f = ui.form, n = f.qty;
  const whole = (v) => Number.isInteger(v) && v >= 0;
  if (!whole(n) || (a.fail && !whole(f.fail)) || n + (a.fail ? f.fail : 0) <= 0) return ["QTY", "수량은 1 이상의 정수로 입력하세요."];
  if (a.whole && n !== a.max(l)) return a.over;
  if (n + (a.fail ? f.fail : 0) > a.max(l)) return typeof a.over === "function" ? a.over(l, n) : a.over;
  return (a.check && a.check(l, n, f)) || null;
}

/* ---------- 입력 ---------- */
const field = (label, inner) => `<label class="field"><span>${label}</span>${inner}</label>`;
const errHtml = () => (ui.err ? `<p class="err" role="alert" id="err"><code>${ui.err[0]}</code>${ui.err[1]}</p>` : "");
const docNo = (prefix) => `${prefix}-${String(S.serial[prefix]).padStart(3, "0")}`;
const bad = () => (ui.err ? ' aria-invalid="true" aria-describedby="err"' : "");

function openForm(side, id, key) {
  const a = A[key], l = lineOf(S, side, id);
  ui.open = { side, id, key };
  ui.err = null; ui.notice = null;
  ui.form = { qty: a.max(l), fail: 0, doc: a.doc ? docNo(a.doc) : null, date: DAY, to: l.to };
  if (a.slice) {
    const best = usable(S, l.p).sort((x, y) => free(y) - free(x))[0];
    ui.form.slice = best ? best.id : null;
    if (best) ui.form.qty = Math.min(ui.form.qty, free(best));
  }
}
function formHtml(l, step) {
  const { key } = ui.open, a = A[key], f = ui.form;
  const max = a.max(l);
  const slices = a.slice ? usable(S, l.p) : [];
  const back = step ? (step.back || []).filter((k) => k !== key && can(k) && A[k].max(l) > 0) : [];
  const fixed = [`최대 <b class="num">${max}</b>`];
  if (["pick", "shortage", "deallocate", "pickTask"].includes(key)) fixed.push(`출발 ${places(l)}`);
  if (key === "pick" || key === "pickTask") fixed.push("도착 위치 3");
  if (key === "putaway") fixed.push(`입고장에서 위치 ${l.to}로`);
  return `<form class="form" data-form aria-label="${l.no} ${a.verb}">
    ${errHtml()}
    <p class="fixed">${fixed.map((t) => `<span>${t}</span>`).join("")}</p>
    <div class="form-grid">
      ${field(a.fail ? "합격 수량" : a.verb + " 수량", `<input class="q" name="qty" inputmode="numeric" autocomplete="off" value="${esc(f.qty)}"${a.whole ? " readonly" : ""}${bad()}>`)}
      ${a.fail ? field("불합격 수량", `<input class="q" name="fail" inputmode="numeric" autocomplete="off" value="${esc(f.fail)}">`) : ""}
      ${a.slice ? field("할당할 구획", `<select name="slice">${slices.map((s) => `<option value="${s.id}"${s.id === f.slice ? " selected" : ""}>위치 ${s.loc}, 빈 수량 ${free(s)}</option>`).join("")}</select>`) : ""}
      ${a.to ? field("도착 위치", `<select name="to">${[2, 4, 5].map((x) => `<option${x === f.to ? " selected" : ""}>${x}</option>`).join("")}</select>`) : ""}
      ${a.doc ? field(a.docLabel, `<input name="doc" autocomplete="off" required value="${esc(f.doc)}">`) + field("적용일", `<input name="date" autocomplete="off" required value="${esc(f.date)}">`) : ""}
    </div>
    <div class="form-actions">
      <button class="btn go" type="submit" id="submit">${submitText(a, f)}</button>
      <button class="btn" type="button" data-close>닫기</button>
      ${back.length ? `<span class="back">${back.map((k) => `<button class="btn" type="button" data-open="${k}">${A[k].verb}</button>`).join("")}</span>` : ""}
    </div>
  </form>`;
}
const submitText = (a, f) => `${a.verb} ${Number.isInteger(f.qty) ? f.qty + (a.fail && Number.isInteger(f.fail) ? f.fail : 0) : ""}`.trim();

/* ---------- 화면 ---------- */
function jobs() {
  const list = [];
  for (const side of ["in", "out"]) for (const l of side === "in" ? S.inb : S.out) for (const s of STEPS[side]) {
    if (!s.act) continue;
    const n = A[s.act].max(l), want = s.want ? s.want(l) : n;
    if (want > 0) list.push({ zone: s.zone, side, id: l.id, key: s.act, title: `${l.no} ${s.name}`, note: n > 0 ? `${nm(l.p)}` : `${nm(l.p)}, 가용 재고 없음`, qty: want, wait: n <= 0 || !can(s.act) });
  }
  for (const c of S.counts.filter((x) => x.status !== "done")) {
    const [title, who] = { need: ["실사 등록", "demo-operator"], registered: ["실사 승인", "demo-manager"], approved: ["실사 확정", "demo-operator"] }[c.status];
    list.push({ zone: "st", screen: "ex", title: `위치 ${c.loc} ${title}`, note: role === who ? `${nm(c.p)}, 부족 보류` : `${nm(c.p)}, ${who === "demo-manager" ? "관리자" : "작업자"} 차례`, qty: c.short, wait: role !== who });
  }
  for (const l of S.out.filter((x) => x.fail > 0)) list.push({ zone: "out", screen: "ex", title: `${l.no} 불합격 처분`, note: role === "demo-manager" ? `${nm(l.p)}` : `${nm(l.p)}, 관리자 차례`, qty: l.fail, wait: role !== "demo-manager" });
  return list;
}
function homeHtml() {
  const all = jobs();
  const list = (z) => {
    const rows = all.filter((j) => j.zone === z);
    return rows.length ? `<ul class="jobs">${rows.map((j) => `<li><button type="button" class="job${j.wait ? " wait" : ""}" data-job='${JSON.stringify({ side: j.side, id: j.id, key: j.key, screen: j.screen, wait: j.wait })}'><strong>${j.title}</strong><span>${j.note}</span><b class="qty">${j.qty}</b></button></li>`).join("")}</ul>` : '<p class="muted">할 일이 없습니다.</p>';
  };
  return `<div class="today">
    <section aria-labelledby="t-in"><h2 id="t-in">입고장에서</h2>${list("in")}</section>
    <section aria-labelledby="t-st"><h2 id="t-st">보관 재고로</h2><div class="split"><div><h3>물량 잡기와 지시</h3>${list("desk")}</div><div><h3>피킹과 실사</h3>${list("st")}</div></div></section>
    <section aria-labelledby="t-out"><h2 id="t-out">출고 준비에서</h2>${list("out")}</section>
  </div>`;
}
function workHtml(side) {
  const lines = side === "in" ? S.inb : S.out;
  const l = lineOf(S, side, ui.sel[side]);
  const last = STEPS[side][STEPS[side].length - 1];
  const base = STEPS[side][0].cur;
  const goal = (x) => (side === "in" ? x.plan - x.fail : eff(x));
  const next = (x) => {
    const g = nextGap(side, x);
    if (g) return `<span class="next has">${g.name} <span class="num">${A[g.act].max(x)}</span></span>`;
    return `<span class="next muted">${last.cur(x) >= goal(x) ? (goal(x) ? "완료" : "취소됨") : "재고 대기"}</span>`;
  };
  const scale = side === "in" ? l.plan : l.req;
  const pct = (n) => (n / scale) * 100;
  const openStep = ui.open && ui.open.side === side && ui.open.id === l.id ? ui.open.key : null;
  let before = base(l);
  const steps = STEPS[side].filter((s) => !s.only || s.only(l)).map((s) => {
    const cur = s.cur(l), fail = s.fail ? s.fail(l) : 0, from = s.from ? s.from(l) : 0;
    const max = s.act ? A[s.act].max(l) : 0, gap = s.want ? s.want(l) : max;
    const bar = `<i class="done" style="left:${pct(from)}%;width:${pct(cur)}%"></i>${fail ? `<i class="fail" style="left:${pct(cur)}%;width:${pct(fail)}%" title="불합격 ${fail}">${fail}</i>` : ""}${gap > 0 ? `<i class="gap" style="left:${pct(from + cur + fail)}%;width:${pct(gap)}%">${gap}</i>` : ""}`;
    let action = "";
    if (max > 0) action = can(s.act) ? `<button type="button" class="btn todo" data-open="${s.act}" aria-expanded="${openStep === s.act}">${A[s.act].verb} ${max}</button>` : '<span class="why">권한 없음</span>';
    else if (gap > 0) action = '<span class="why">가용 재고가 없습니다</span>';
    before = cur;
    const mine = openStep && (openStep === s.act || (s.back || []).includes(openStep)) && !(s.act === "check" && openStep === "pickReturn" && A.ship.max(l) > 0) && !(s.act === "ship" && openStep === "pickReturn" && A.ship.max(l) <= 0);
    return `<div class="step${gap > 0 ? "" : " idle"}"><span class="step-name">${s.name}</span><div class="bar" aria-hidden="true">${bar}</div><span class="cum">${cur}</span><div>${action}</div></div>${mine ? formHtml(l, s) : ""}`;
  }).join("");
  const cancel = side === "out" && role === "demo-manager" && A.orderCancel.max(l) > 0;
  return `<div class="work">
    <div class="sheet lines" aria-label="${side === "in" ? "반입예정 줄" : "출고 줄"}" role="group">${lines.map((x) => `<button type="button" class="line" data-line="${x.id}"${x.id === l.id ? ' aria-current="true"' : ""}><b>${x.no}</b>${next(x)}<span class="muted">${nm(x.p)}, ${side === "in" ? "예정" : "지시"} ${side === "in" ? x.plan : x.req}</span><span class="mini"><i style="width:${goal(x) ? (last.cur(x) / goal(x)) * 100 : 0}%"></i></span></button>`).join("")}</div>
    <section class="sheet detail" id="detail" aria-labelledby="d-title">
      <div class="detail-head"><h2 id="d-title">${l.no}</h2><p>${nm(l.p)} (${PRODUCTS[l.p][0]}), ${side === "in" ? `예정 ${l.plan}` : `지시 ${l.req}${l.cancel ? `, 취소 ${l.cancel}` : ""}, 납품처 고객 B`}</p>${cancel ? '<button type="button" class="btn" data-open="orderCancel">주문 취소</button>' : ""}</div>
      ${openStep === "orderCancel" ? formHtml(l, null) : ""}
      ${steps}
    </section></div>`;
}
function stockHtml() {
  const products = [...new Set(S.slices.map((s) => s.p))].sort();
  const shown = ui.product ? [ui.product] : products;
  const max = Math.max(...S.slices.map((s) => s.on), 1);
  const block = (p) => {
    const rows = S.slices.filter((s) => s.p === p && s.on > 0).sort((a, b) => ["in", "st", "out"].indexOf(LOCS[a.loc]) - ["in", "st", "out"].indexOf(LOCS[b.loc]));
    const pool = pooled(S, p), room = sum(storage(S, p).filter((s) => !s.count), free);
    return `<section class="sheet" aria-labelledby="p${p}"><div class="prod-head"><h2 id="p${p}">${nm(p)} <span class="code num">${PRODUCTS[p][0]}</span></h2><p class="avail${avail(S, p) < 0 ? " minus" : ""}">가용 <b>${avail(S, p)}</b></p>${avail(S, p) < 0 ? '<p class="minus">예약이 공급보다 많습니다.</p>' : ""}<p class="muted">보관 위치의 빈 수량 ${room}${pool ? `에서 구획을 정하지 않은 예약 ${pool}개를 뺌` : ""}${storage(S, p).some((s) => s.count) ? ". 실사 중인 구획은 제외" : ""}</p></div>
      <div class="scroll" tabindex="0" role="region" aria-label="${nm(p)} 구획별 재고"><table><thead><tr><th scope="col">위치</th><th scope="col" class="bar-cell">수량 구성</th><th scope="col">보유</th><th scope="col">할당</th><th scope="col">보류</th><th scope="col">빈 수량</th><th scope="col"><span class="muted">작업</span></th></tr></thead><tbody>
      ${rows.map((s) => {
        const held = S.holds.find((h) => h.slice === s.id);
        const st = LOCS[s.loc] === "st";
        const act = role === "demo-viewer" || !st ? "" : s.count ? "실사 중" : `${held ? `<button type="button" class="btn" data-release="${held.id}">보류 ${held.qty} 해제</button> ` : ""}${free(s) > 0 ? `<button type="button" class="btn" data-hold="${s.id}">보류하기</button>` : ""}`;
        const form = ui.open && ui.open.hold === s.id ? `<tr class="form-row"><td colspan="7"><form class="form" data-hold-form aria-label="재고 보류">${errHtml()}<div class="form-grid">${field("보류 수량", `<input class="q" name="qty" inputmode="numeric" autocomplete="off" value="${esc(ui.form.qty)}"${bad()}>`)}${field("사유", `<input name="reason" autocomplete="off" value="RECALL_REVIEW">`)}${field("보류 전표 번호", `<input name="doc" autocomplete="off" value="${docNo("H")}">`)}</div><div class="form-actions"><button class="btn go" type="submit">보류하기</button><button class="btn" type="button" data-close>닫기</button><span>보유와 할당은 그대로이고 가용만 줄어듭니다.</span></div></form></td></tr>` : "";
        return `<tr><th scope="row">${ZONES.find(([z]) => z === LOCS[s.loc])[1]} <span class="num">${s.loc}</span></th><td class="bar-cell"><div class="qbar" style="--max:${max}">${segHtml([["free", free(s)], ["alloc", s.alloc], ["hold", s.hold]].filter(([, n]) => n > 0))}</div></td><td class="num">${s.on}</td><td class="num">${s.alloc}</td><td class="num">${s.hold}</td><td class="num">${free(s)}</td><td>${act}</td></tr>${form}`;
      }).join("") || '<tr><td colspan="7" class="muted">보유 재고가 없습니다.</td></tr>'}</tbody></table></div></section>`;
  };
  return `<div class="picks" role="group" aria-label="상품 고르기"><button type="button" class="btn" data-product="" aria-pressed="${!ui.product}">전체</button>${products.map((p) => `<button type="button" class="btn" data-product="${p}" aria-pressed="${ui.product === p}">${nm(p)}</button>`).join("")}</div><div class="stock">${shown.map(block).join("")}</div>`;
}
function exHtml() {
  const open = S.counts.filter((c) => c.status !== "done");
  const op = role === "demo-operator", mgr = role === "demo-manager";
  const card = (c) => {
    const s = sliceOf(S, c.slice), order = ["need", "registered", "approved"].indexOf(c.status);
    const step = (i, name, text) => `<li class="${i < order ? "ok" : i === order ? "now" : ""}"><strong>${name}</strong>${text}</li>`;
    const loss = c.book - c.counted, more = loss - c.short;
    let action = "";
    if (c.status === "need") action = op ? `<form class="form" data-count="${c.id}" aria-label="실사 등록">${ui.open && ui.open.count === c.id ? errHtml() : ""}<div class="form-grid">${field("센 수량", `<input class="q" name="counted" inputmode="numeric" autocomplete="off" value="${ui.open && ui.open.count === c.id ? esc(ui.form.counted) : ""}"${ui.open && ui.open.count === c.id ? bad() : ""}>`)}${field("실사 전표 번호", `<input name="doc" autocomplete="off" value="${docNo("CNT")}">`)}<button class="btn go" type="submit">실사 등록</button></div><p style="margin-top:10px">구획에 실제로 있는 전체 수량을 입력하세요. ${s.alloc + s.hold - c.short}부터 ${s.on}까지 등록할 수 있습니다.</p></form>` : '<p class="muted">작업자가 구획을 세고 등록할 차례입니다.</p>';
    if (c.status === "registered") action = mgr ? `<div class="form-actions"><button type="button" class="btn go" data-approve="${c.id}">감모 ${loss} 승인</button><button type="button" class="btn" data-recount="${c.id}">취소하고 다시 세기</button></div>` : '<p class="muted">등록한 사람과 다른 관리자가 승인할 차례입니다.</p>';
    if (c.status === "approved") action = op ? `<div class="form-actions"><button type="button" class="btn go" data-settle="${c.id}">장부를 실사 수량 ${c.counted}에 맞추기</button></div>` : '<p class="muted">작업자가 확정할 차례입니다.</p>';
    return `<section class="sheet case" aria-labelledby="c${c.id}"><div class="case-top"><h2 id="c${c.id}">위치 ${c.loc}, ${nm(c.p)}</h2><p class="muted">실사가 끝날 때까지 이 구획은 할당과 피킹을 할 수 없습니다.</p></div>
      <dl class="facts"><div><dt>장부</dt><dd>${c.status === "need" ? s.on : c.book}</dd></div><div><dt>신고한 부족</dt><dd>${c.short}</dd></div>${c.status === "need" ? "" : `<div><dt>센 수량</dt><dd>${c.counted}</dd></div><div><dt>감모</dt><dd>${loss}</dd></div>`}</dl>
      ${c.status !== "need" && more > 0 ? `<p class="err">신고한 부족보다 ${more} 더 모자랍니다. 승인하기 전에 확인하세요.</p>` : ""}
      <ol class="sign">${step(0, "등록", c.by || "작업자")}${step(1, "승인", c.approver || "관리자")}${step(2, "확정", "작업자")}</ol>${action}</section>`;
  };
  const failed = S.out.filter((l) => l.fail > 0);
  return `<h2 class="section-title">부족 실사</h2><div class="cases">${open.map(card).join("") || '<p class="sheet blank">실사를 기다리는 구획이 없습니다. 출고 화면의 피킹 단계에서 부족을 신고하면 여기에 나옵니다.</p>'}</div>
    <h2 class="section-title">출고 검수 불합격</h2><div class="cases">${failed.map((l) => `<section class="sheet case"><div class="case-top"><h3>${l.no}, ${nm(l.p)}</h3><p>불합격 <b class="num">${l.fail}</b></p></div>${mgr ? `<div class="form-actions" style="margin-top:0"><button type="button" class="btn" data-dispose="${l.id}:ok">정상으로 처분</button><button type="button" class="btn" data-dispose="${l.id}:bad">파손으로 처분</button></div>` : '<p class="muted">관리자가 처분할 차례입니다.</p>'}</section>`).join("") || '<p class="sheet blank">처분을 기다리는 불합격 수량이 없습니다.</p>'}</div>`;
}

function render() {
  const waiting = jobs().filter((j) => !j.wait);
  const counts = { in: waiting.filter((j) => j.side === "in").length, out: waiting.filter((j) => j.side === "out").length, ex: waiting.filter((j) => j.screen === "ex").length };
  $("#nav").innerHTML = SCREENS.map(([k, name]) => `<a href="#${k}"${k === ui.screen ? ' aria-current="page"' : ""}>${name}${counts[k] ? `<span class="count" aria-label="할 일 ${counts[k]}건">${counts[k]}</span>` : ""}</a>`).join("");
  const title = SCREENS.find(([k]) => k === ui.screen)[1];
  $("#title").textContent = title;
  document.title = `${title} - WMS 화면 시안`;
  const notice = ui.notice ? `<p class="notice" role="status">${ui.notice}</p>` : role === "demo-viewer" ? '<p class="notice">조회 권한입니다. 현황만 볼 수 있습니다.</p>' : "";
  $("#main").innerHTML = notice + { home: homeHtml, in: () => workHtml("in"), out: () => workHtml("out"), stock: stockHtml, ex: exHtml }[ui.screen]();
  drawFloor();
  const current = $(".line[aria-current]"); // 좁은 화면의 가로 목록에서 고른 줄을 보이게 둔다
  if (current) current.parentElement.scrollLeft = current.offsetLeft - current.parentElement.offsetLeft - 40;
}
// 확정한 뒤에만 재고 막대가 새 자리로 움직인다.
function commit(change) {
  const go = () => { change(); render(); };
  if (document.startViewTransition && !matchMedia("(prefers-reduced-motion: reduce)").matches) document.startViewTransition(go); else go();
}
const done = (text) => { ui.open = null; ui.err = null; ui.notice = text; };
const focusForm = () => { const i = $("#main form input"); if (i) { i.focus(); i.select(); } };
const toInt = (v) => (/^\d+$/.test(String(v).trim()) ? Number(v) : NaN);

/* ---------- 이벤트 ---------- */
function route() {
  const [screen, id] = location.hash.slice(1).split("/");
  ui.screen = SCREENS.some(([k]) => k === screen) ? screen : "home";
  if (id && (ui.screen === "in" || ui.screen === "out") && lineOf(S, ui.screen, Number(id))) ui.sel[ui.screen] = Number(id);
  if (!ui.keep) { ui.open = null; ui.err = null; ui.notice = null; }
  ui.keep = false;
  render();
  if (ui.open) focusForm();
}
addEventListener("hashchange", () => { route(); if (!ui.open) scrollTo(0, 0); });
addEventListener("resize", fitFloor);
$("#role").addEventListener("change", (e) => { role = e.target.value; ui.open = null; ui.err = null; ui.notice = null; render(); });
$("#reset").addEventListener("click", () => { S = seed(); ui.open = null; ui.err = null; ui.product = null; ui.notice = "예시 자료를 처음 상태로 되돌렸습니다."; render(); });

$("#main").addEventListener("click", (e) => {
  const b = e.target.closest("button");
  if (!b) return;
  const d = b.dataset;
  if (d.job) {
    const j = JSON.parse(d.job);
    if (j.screen) { location.hash = j.screen; return; }
    ui.sel[j.side] = j.id;
    if (!j.wait) { openForm(j.side, j.id, j.key); ui.keep = true; }
    location.hash = `${j.side}/${j.id}`;
  } else if (d.line) {
    ui.sel[ui.screen] = Number(d.line); ui.open = null; ui.err = null; ui.notice = null;
    render();
    $(`[data-line="${d.line}"]`).focus({ preventScroll: true });
  } else if (d.open) {
    if (ui.open && ui.open.key === d.open) { ui.open = null; render(); return; }
    openForm(ui.screen, ui.sel[ui.screen], d.open); render(); focusForm();
  } else if ("close" in d) {
    ui.open = null; ui.err = null; render();
  } else if ("product" in d) {
    ui.product = d.product ? Number(d.product) : null; ui.open = null; render(); $(`[data-product="${d.product}"]`).focus();
  } else if (d.hold) {
    ui.open = { hold: Number(d.hold) }; ui.err = null; ui.notice = null; ui.form = { qty: free(sliceOf(S, d.hold)) }; render(); focusForm();
  } else if (d.release) {
    const h = S.holds.find((x) => x.id === Number(d.release));
    commit(() => { sliceOf(S, h.slice).hold -= h.qty; S.holds = S.holds.filter((x) => x !== h); done(`보류한 ${h.qty}개를 풀었습니다.`); });
  } else if (d.approve || d.recount || d.settle) {
    const c = S.counts.find((x) => x.id === Number(d.approve || d.recount || d.settle)), s = sliceOf(S, c.slice);
    if (d.approve) commit(() => { c.status = "approved"; c.approver = role; done("실사를 승인했습니다. 작업자가 확정하면 장부가 바뀝니다."); });
    if (d.recount) commit(() => { c.status = "need"; delete c.by; done("실사를 취소했습니다. 새 전표 번호로 다시 세어 등록하세요."); });
    if (d.settle) commit(() => { s.on = c.counted; s.hold -= c.short; s.count = false; c.status = "done"; done(`위치 ${c.loc}의 장부를 실사 수량 ${c.counted}에 맞췄습니다. 이제 이 구획을 다시 쓸 수 있습니다.`); });
  } else if (d.dispose) {
    const [id, kind] = d.dispose.split(":"), l = lineOf(S, "out", Number(id)), n = l.fail;
    commit(() => {
      l.fail = 0;
      if (kind === "ok") { l.pass += n; done(`${l.no} 불합격 ${n}개를 정상으로 처분했습니다. 이제 출고할 수 있습니다.`); return; }
      ["res", "al", "task", "pick"].forEach((k) => { l[k] -= n; });
      const s = at(S, 3, l.p); s.alloc -= n; s.hold += n;
      done(`${l.no} 불합격 ${n}개를 파손으로 처분했습니다. 모자란 ${n}개는 다시 예약해야 합니다.`);
    });
  }
});

$("#main").addEventListener("input", (e) => {
  const o = ui.open;
  if (!o || !A[o.key] || !e.target.closest("[data-form]")) return;
  const { name, value } = e.target;
  ui.form[name] = name === "doc" || name === "date" ? value : toInt(value);
  $("#submit").textContent = submitText(A[o.key], ui.form);
  drawFloor();
  const p = problem(o);
  if (p) $("#say").textContent = p[1];
});

$("#main").addEventListener("submit", (e) => {
  e.preventDefault();
  const f = new FormData(e.target);
  if ("form" in e.target.dataset) {
    const o = ui.open, a = A[o.key], l = lineOf(S, o.side, o.id);
    const typed = e.target.elements.qty.value;
    ui.err = problem(o);
    if (ui.err) { if (Number.isNaN(ui.form.qty)) ui.form.qty = typed; render(); focusForm(); if (typeof ui.form.qty === "string") ui.form.qty = toInt(ui.form.qty); return; }
    const n = ui.form.qty, doc = ui.form.doc;
    commit(() => {
      a.run(S, l, n, ui.form);
      if (a.doc) S.serial[a.doc] += 1;
      const g = nextGap(o.side, l);
      const total = n + (a.fail ? ui.form.fail : 0);
      done(`${l.no} ${a.verb} ${total}${doc ? `, 전표 ${esc(doc)}` : ""} 처리했습니다.${g ? ` 다음은 ${g.name} ${A[g.act].max(l)}입니다.` : ""}`);
    });
  } else if ("holdForm" in e.target.dataset) {
    const s = sliceOf(S, ui.open.hold), n = toInt(f.get("qty"));
    ui.form.qty = f.get("qty");
    if (!(n > 0)) ui.err = ["QTY", "수량은 1 이상의 정수로 입력하세요."];
    else if (n > free(s)) ui.err = ["FREE_QTY", "이 구획의 빈 수량이 부족합니다(보유 - 할당 - 보류)."];
    else if (f.get("reason").trim() === "PICK_SHORTAGE") ui.err = ["RESERVED_REASON", "피킹 부족은 출고 화면에서 신고하세요."];
    else { commit(() => { s.hold += n; S.serial.H += 1; S.holds.push({ id: S.serial.H, slice: s.id, qty: n }); done(`위치 ${s.loc}의 ${nm(s.p)} ${n}개를 보류했습니다.`); }); return; }
    render(); focusForm();
  } else if (e.target.dataset.count) {
    const c = S.counts.find((x) => x.id === Number(e.target.dataset.count)), s = sliceOf(S, c.slice), n = toInt(f.get("counted"));
    ui.open = { count: c.id }; ui.form = { counted: f.get("counted") };
    if (!(n >= s.alloc + s.hold - c.short && n <= s.on)) { ui.err = ["COUNT_VARIANCE", `${s.alloc + s.hold - c.short}부터 ${s.on}까지의 수량만 등록할 수 있습니다.`]; render(); focusForm(); return; }
    commit(() => { Object.assign(c, { status: "registered", counted: n, book: s.on, by: role, ref: f.get("doc") }); S.serial.CNT += 1; done("실사를 등록했습니다. 다른 관리자가 승인하면 확정할 수 있습니다."); });
  }
});

route();
if (document.fonts) document.fonts.ready.then(fitFloor);
