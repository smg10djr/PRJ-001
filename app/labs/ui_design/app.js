// PRJ-001 WMS 화면 시안. 목록은 AG Grid Community 37, 나머지는 daisyUI 5 컴포넌트다. 수량 규칙은 model.js에 있다.
"use strict";

const NAV = [
  [null, [["home", "현황", "layout-dashboard"]]],
  ["입고", [["in", "반입", "package-open"], ["put", "적치", "forklift"]]],
  ["출고", [["out", "출고", "truck"], ["ex", "예외 처리", "triangle-alert"]]],
  ["재고", [["stock", "재고·가용량", "boxes"], ["hold", "보류", "shield"], ["count", "실사 증빙", "clipboard-check"]]],
  ["관리", [["master", "기준정보", "database"], ["day", "업무일", "calendar-days"], ["audit", "감사 이벤트", "scroll-text"], ["scenario", "시나리오", "workflow"], ["ai", "AI 제안", "sparkles"]]]
];
const USERS = { "demo-operator": "작업자", "demo-manager": "관리자", "demo-viewer": "조회" };
const PAGES = Object.fromEntries(NAV.flatMap(([group, items]) => items.map(([k, name]) => [k, { group, name }])));

let role = "demo-operator";
let ui = { page: "home", tab: "all", sel: null, view: "work", act: null, form: null, err: null, q: "", loc: null, mode: "slice", chart: "out" };
let grid = null;

const $ = (q, root = document) => root.querySelector(q);
const esc = (v) => String(v).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const num = (n) => Number(n).toLocaleString("ko-KR");
const toInt = (v) => (/^\d+$/.test(String(v).trim()) ? Number(v) : NaN);
const can = (key) => role !== "demo-viewer" && (!A[key].manager || role === "demo-manager");
const el = (html) => { const t = document.createElement("template"); t.innerHTML = html.trim(); return t.content.firstChild; };
const sideOf = (page) => (page === "out" ? "out" : "in");

/* ---------- 상태 표시 ---------- */
const TONE = { neutral: ["badge-secondary", "bg-secondary"], info: ["badge-info", "bg-info"], ok: ["badge-success", "bg-success"], warn: ["badge-warning", "bg-warning"], bad: ["badge-error", "bg-error"] };
const badge = (text, tone) => `<span class="badge badge-soft badge-sm border-0 font-medium ${TONE[tone][0]}">${text}</span>`;
function status(side, l) {
  const g = nextGap(side, l);
  if (g) return { text: `${g.name} 대기`, tone: ["예약", "할당", "피킹지시", "도착", "적치지시"].includes(g.name) ? "neutral" : "info" };
  if (side === "out") {
    if (l.fail > 0) return { text: "불합격 처분 대기", tone: "warn" };
    if (eff(l) === 0) return { text: "취소", tone: "neutral" };
    return l.ship >= eff(l) ? { text: "완료", tone: "ok" } : { text: "재고 부족", tone: "bad" };
  }
  return { text: "완료", tone: "ok" };
}
const doneRate = (side, l) => { const goal = side === "out" ? eff(l) : l.plan - l.fail; return goal ? Math.round(((side === "out" ? l.ship : l.stored) / goal) * 100) : 0; };

/* ---------- AG Grid ---------- */
// 색을 테마 변수로 넘겨 밝은 화면과 어두운 화면이 같은 설정을 쓴다.
const tint = (n) => `color-mix(in srgb, var(--color-primary) ${n}%, var(--color-base-100))`;
const THEME = agGrid.themeQuartz.withParams({
  fontFamily: "inherit", fontSize: 13, headerFontSize: 13, headerFontWeight: 500, spacing: 6, accentColor: "var(--color-primary)", foregroundColor: "var(--color-base-content)",
  backgroundColor: "var(--color-base-100)", headerBackgroundColor: "var(--color-base-100)", headerTextColor: "var(--color-muted)", borderColor: "var(--color-base-200)", headerColumnResizeHandleColor: "transparent",
  rowHoverColor: "color-mix(in srgb, var(--color-base-200) 45%, var(--color-base-100))", selectedRowBackgroundColor: tint(9), browserColorScheme: "inherit",
  rowHeight: 44, headerHeight: 42, wrapperBorder: false, wrapperBorderRadius: 0, cellHorizontalPadding: 14
});
const LOCALE = { noRowsToShow: "조건에 맞는 자료가 없습니다." };
const qty = (field, headerName, more = {}) => ({ field, headerName, type: "rightAligned", width: 74, valueFormatter: (p) => (p.value ? num(p.value) : "-"), cellClass: (p) => `ag-right-aligned-cell ${p.value ? "" : "text-muted"}`, ...more });
const goodsCols = [{ field: "code", headerName: "상품 코드", width: 92 }, { field: "name", headerName: "상품", minWidth: 130, flex: 1 }];
const statusCol = { field: "status", headerName: "상태", width: 140, cellRenderer: (p) => (p.data ? badge(p.value, p.data.tone) : "") };
const rateCol = { field: "rate", headerName: "진행", width: 116, cellRenderer: (p) => `<div class="flex h-full items-center gap-2"><progress class="progress progress-primary h-1.5 w-16" value="${p.value}" max="100" aria-label="진행 ${p.value}%"></progress><span class="text-xs text-muted">${p.value}%</span></div>` };
const mixBar = (f, a, h, max) => `<div class="flex h-2.5 w-full gap-0.5" role="img" aria-label="빈 수량 ${f}, 할당 ${a}, 보류 ${h}">${[["bg-chart-free", f], ["bg-chart-alloc", a], ["bg-chart-hold", h]].filter(([, n]) => n > 0).map(([c, n]) => `<i class="${c} rounded-[2px]" style="width:${(n / max) * 100}%"></i>`).join("")}</div>`;

const GRIDS = {
  out: [
    { field: "no", headerName: "출고 지시", width: 126, pinned: "left", cellClass: "font-medium" }, { field: "party", headerName: "납품처", width: 116 }, ...goodsCols,
    statusCol, qty("req", "지시"), qty("res", "예약"), qty("al", "할당"), qty("pick", "피킹"), qty("pass", "검수 합격", { width: 84 }), qty("ship", "출고"), rateCol
  ],
  in: [
    { field: "no", headerName: "예정 문서", width: 126, pinned: "left", cellClass: "font-medium" }, { field: "vendor", headerName: "공급처", width: 112 }, ...goodsCols,
    statusCol, qty("plan", "예정"), qty("arrived", "도착"), qty("pass", "합격"), qty("fail", "불합격"), qty("confirmed", "확정"), qty("stored", "적치"), rateCol
  ],
  put: [
    { field: "no", headerName: "예정 문서", width: 126, pinned: "left", cellClass: "font-medium" }, ...goodsCols, statusCol, { field: "to", headerName: "도착 위치", width: 100 },
    qty("confirmed", "반입 확정", { width: 96 }), qty("tasked", "지시"), qty("stored", "적치"), qty("left", "입고장 잔량", { width: 110 }), rateCol
  ],
  slice: [
    { field: "zone", headerName: "구역", width: 96 }, { field: "loc", headerName: "위치", width: 70, cellClass: "font-medium" }, ...goodsCols,
    qty("on", "보유"), qty("alloc", "할당"), qty("hold", "보류"), qty("free", "빈 수량", { width: 80 }),
    { field: "mix", headerName: "구성", width: 116, sortable: false, cellRenderer: (p) => `<div class="flex h-full items-center">${mixBar(p.data.free, p.data.alloc, p.data.hold, p.data.on)}</div>` },
    { field: "state", headerName: "상태", width: 92, cellRenderer: (p) => (p.value ? badge(p.value, "warn") : "") }
  ],
  product: [
    ...goodsCols, qty("on", "보유"), qty("alloc", "할당"), qty("hold", "보류"), qty("pool", "미할당 예약", { width: 110 }), qty("wait", "가용 전", { width: 92, headerTooltip: "입고장에 있거나 실사 중인 수량" }),
    qty("avail", "가용", { cellClass: (p) => `ag-right-aligned-cell font-semibold ${p.value <= 0 ? "text-error" : ""}`, valueFormatter: (p) => num(p.value) }),
    { field: "mix", headerName: "구성", width: 170, sortable: false, cellRenderer: (p) => `<div class="flex h-full items-center">${mixBar(p.data.on - p.data.alloc - p.data.hold, p.data.alloc, p.data.hold, p.data.on)}</div>` }
  ],
  ex: [
    { field: "kind", headerName: "구분", width: 118, cellClass: "font-medium" }, { field: "ref", headerName: "대상", width: 136 }, ...goodsCols, statusCol,
    qty("book", "장부"), qty("short", "부족·불합격", { width: 108 }), qty("counted", "센 수량", { width: 92 }), qty("loss", "감모"), { field: "by", headerName: "등록자", width: 126 }
  ],
  hold: [
    { field: "doc", headerName: "보류 전표", width: 132, cellClass: "font-medium" }, { field: "loc", headerName: "위치", width: 82 }, ...goodsCols, qty("qty", "보류 수량", { width: 100 }), { field: "reason", headerName: "사유", width: 160 }, { field: "by", headerName: "처리자", width: 130 }
  ]
};
const CASE = { need: ["등록 대기", "info"], registered: ["승인 대기", "warn"], approved: ["확정 대기", "info"], done: ["완료", "ok"] };
const lineRow = (side, l) => { const s = status(side, l); return { ...l, code: code(l.p), name: nm(l.p), status: s.text, tone: s.tone, rate: doneRate(side, l), left: l.confirmed - l.stored }; };
const caseRows = () => [
  ...S.counts.map((c) => ({ id: `c${c.id}`, kind: "부족 실사", ref: `위치 ${c.loc}`, p: c.p, book: c.book, short: c.short, counted: c.status === "need" ? 0 : c.counted, loss: c.status === "need" ? 0 : c.book - c.counted, by: c.by || "", status: CASE[c.status][0], tone: CASE[c.status][1], open: c.status !== "done" })),
  ...S.out.filter((l) => l.fail > 0).map((l) => ({ id: `f${l.id}`, kind: "검수 불합격", ref: l.no, p: l.p, book: 0, short: l.fail, counted: 0, loss: 0, by: "", status: "처분 대기", tone: "warn", open: true }))
].map((r) => ({ ...r, code: code(r.p), name: nm(r.p) }));
const sliceRows = () => S.slices.filter((s) => s.on > 0).sort((a, b) => a.loc - b.loc).map((s) => ({ ...s, zone: zoneName(s.loc), code: code(s.p), name: nm(s.p), free: free(s), state: s.count ? "실사 중" : "" }));
const productRows = () => Object.keys(PRODUCTS).map(Number).map((p) => {
  const all = S.slices.filter((s) => s.p === p), t = (f) => sum(all, f);
  const pool = pooled(S, p), a = avail(S, p), on = t((s) => s.on), alloc = t((s) => s.alloc), hold = t((s) => s.hold);
  return { id: p, p, code: code(p), name: nm(p), on, alloc, hold, pool, avail: a, wait: on - alloc - hold - pool - a };
});

function rowsFor(page) {
  if (page === "out") return S.out.map((l) => lineRow("out", l));
  if (page === "in") return S.in.map((l) => lineRow("in", l));
  if (page === "put") return S.in.filter((l) => l.confirmed > 0).map((l) => lineRow("in", l));
  if (page === "ex") return caseRows();
  if (page === "hold") return S.holds.map((h) => { const s = sliceOf(S, h.slice); return { ...h, loc: s.loc, p: s.p, code: code(s.p), name: nm(s.p) }; });
  return ui.mode === "slice" ? sliceRows() : productRows();
}
// 탭: [키, 이름, 조건]. 단계 탭은 그 단계에 처리할 수량이 남은 줄을 모은다.
function tabsFor(page) {
  const stage = (side, names) => STEPS[side].filter((s) => s.act && names.includes(s.name)).map((s) => [s.act, `${s.name} 대기`, (r) => { const l = lineOf(S, side, r.id); return (s.want ? s.want(l) : A[s.act].max(l)) > 0; }]);
  if (page === "out") return [["all", "전체", () => true], ...stage("out", STEPS.out.map((s) => s.name)), ["done", "완료", (r) => r.status === "완료"]];
  if (page === "in") return [["all", "전체", () => true], ...stage("in", ["도착", "검수", "반입 확정", "반송"]), ["done", "반입 완료", (r) => r.confirmed + r.fail >= r.plan]];
  if (page === "put") return [["all", "전체", () => true], ...stage("in", ["적치지시", "적치"]), ["done", "완료", (r) => r.left === 0]];
  if (page === "ex") return [["all", "전체", () => true], ["count", "부족 실사", (r) => r.kind === "부족 실사" && r.open], ["fail", "검수 불합격", (r) => r.kind === "검수 불합격"], ["done", "완료", (r) => !r.open]];
  return [["all", "전체", () => true]];
}
function filtered() {
  const rows = rowsFor(ui.page), tab = tabsFor(ui.page).find(([k]) => k === ui.tab) || tabsFor(ui.page)[0];
  const q = ui.q.trim().toLowerCase();
  return rows.filter(tab[2]).filter((r) => !q || [r.no, r.doc, r.ref, r.code, r.name, r.party, r.vendor, r.loc].some((v) => v != null && String(v).toLowerCase().includes(q)))
    .filter((r) => ui.page !== "stock" || ui.mode !== "slice" || !ui.loc || r.zone === ui.loc || r.loc === ui.loc);
}

// 상세 패널이 열리면 패널에 이미 나오는 열을 접어 목록이 잘리지 않게 한다.
// 휴대폰 폭에서도 같은 열을 접는다.
const FOLD = { out: ["code", "res", "al", "pick", "pass", "rate"], in: ["code", "arrived", "pass", "fail", "rate"], put: ["code", "tasked", "left", "rate"], stock: ["zone", "hold", "alloc", "pool", "wait", "code", "mix"], ex: ["code", "book", "counted", "by"], hold: ["code", "by"] };

/* ---------- 틀 ---------- */
const alerts = () => [
  ...S.out.filter((l) => eff(l) > l.res && avail(S, l.p) < eff(l) - l.res).map((l) => ({ page: "out", id: l.id, icon: "boxes", title: `${l.no} 가용 부족`, text: `${nm(l.p)} ${num(eff(l) - l.res)}개 필요, 가용 ${num(avail(S, l.p))}`, tone: "bad" })),
  ...caseRows().filter((r) => r.open).map((r) => ({ page: "ex", id: r.id, icon: r.kind === "부족 실사" ? "clipboard-check" : "triangle-alert", title: `${r.ref} ${r.kind}`, text: `${r.name}, ${r.status}`, tone: "warn" }))
];
const alertItem = (a) => `<a href="#${a.page}/${a.id}" class="flex items-center gap-3 rounded-box px-2 py-2 hover:bg-base-200"><span class="grid size-9 shrink-0 place-items-center rounded-box ${a.tone === "bad" ? "bg-error/10 text-error" : "bg-warning/10 text-warning"}">${icon(a.icon)}</span><span class="min-w-0 text-[13px]"><span class="block truncate font-medium">${a.title}</span><span class="block truncate text-muted">${a.text}</span></span></a>`;
const avatar = (who, size) => `<span class="grid ${size} shrink-0 place-items-center rounded-box bg-primary/8 text-[13px] font-semibold text-info">${USERS[who][0]}</span>`;
function drawNav() {
  const open = (side, f) => S[side].filter((l) => gaps(side, l).some(f)).length;
  const counts = { in: open("in", (s) => !["putTask", "putaway"].includes(s.act)), put: open("in", (s) => ["putTask", "putaway"].includes(s.act)), out: open("out", () => true), ex: caseRows().filter((r) => r.open).length };
  $("#nav").innerHTML = NAV.map(([group, items]) => `${group ? `<p class="px-2.5 pt-4 pb-1.5 text-[13px] text-muted">${group}</p>` : ""}<ul class="flex flex-col gap-0.5">${items.map(([k, name, i]) => `<li><a href="#${k}" class="flex h-8 items-center gap-2.5 rounded-box px-2.5 text-sm hover:bg-base-200 ${k === ui.page ? "bg-base-200 font-medium" : ""}"${k === ui.page ? ' aria-current="page"' : ""}>${icon(i)}<span class="flex-1">${name}</span>${counts[k] ? `<span class="badge badge-soft badge-info badge-sm border-0">${counts[k]}</span>` : ""}</a></li>`).join("")}</ul>`).join("");
  const p = PAGES[ui.page];
  $("#crumb").innerHTML = ["WMS", ...(p.group && p.group !== p.name ? [p.group] : [])].map((t) => `<li>${t}</li>`).join("") + `<li class="text-muted">${p.name}</li>`;
  $("#title").textContent = p.name;
  document.title = `${p.name} - WMS 화면 시안`;
  drawTop();
}
function drawTop() {
  const list = alerts(), bell = $("#bell").open, user = $("#user").open;
  $("#bell").innerHTML = `<summary class="btn btn-ghost btn-sm btn-circle relative" aria-label="알림 ${list.length}건">${icon("bell", "size-4.5")}${list.length ? '<i class="absolute top-1 right-1 size-2 rounded-full bg-error ring-2 ring-base-100"></i>' : ""}</summary>
    <div class="dropdown-content z-40 mt-3 w-80 max-w-[calc(100vw-1.5rem)] rounded-box bg-base-100 p-2 shadow-lg ring-1 ring-base-300 max-sm:fixed max-sm:inset-x-3 max-sm:top-14 max-sm:w-auto"><p class="px-2 pt-1 pb-2 text-sm font-medium">확인 필요 ${list.length}건</p><div class="max-h-80 overflow-y-auto">${list.map(alertItem).join("") || '<p class="px-2 pb-2 text-[13px] text-muted">확인할 것이 없습니다.</p>'}</div></div>`;
  $("#user").innerHTML = `<summary class="btn btn-ghost h-10 gap-2.5 px-1.5 font-normal" aria-label="사용자 ${role}">${avatar(role, "size-8")}<span class="hidden text-left leading-tight sm:block"><span class="block text-[13px] font-medium">${USERS[role]}</span><span class="block text-xs text-muted">${role}</span></span></summary>
    <div class="dropdown-content z-40 mt-2 w-60 rounded-box bg-base-100 p-2 shadow-lg ring-1 ring-base-300"><p class="px-2 pt-1 pb-1.5 text-xs text-muted">시안에서 사용자 바꾸기</p>${Object.entries(USERS).map(([id, name]) => `<button type="button" class="flex w-full cursor-pointer items-center gap-2.5 rounded-box px-2 py-1.5 text-left hover:bg-base-200" data-role="${id}" aria-pressed="${id === role}">${avatar(id, "size-7")}<span class="flex-1 text-[13px] leading-tight">${name}<span class="block text-xs text-muted">${id}</span></span>${id === role ? icon("check") : ""}</button>`).join("")}
    <div class="my-1.5 border-t border-base-200"></div><button type="button" class="flex w-full cursor-pointer items-center gap-2.5 rounded-box px-2 py-2 text-left text-[13px] hover:bg-base-200" data-reset>${icon("rotate-ccw")}예시 자료 처음으로</button></div>`;
  $("#bell").open = bell; $("#user").open = user;
  const dark = document.documentElement.dataset.theme === "wms-dark", b = $("#theme-button");
  b.innerHTML = icon(dark ? "moon" : "sun", "size-4.5");
  b.setAttribute("aria-label", dark ? "밝은 화면으로 바꾸기" : "어두운 화면으로 바꾸기");
  b.title = b.getAttribute("aria-label");
}
function toast(text) {
  const t = el(`<div class="alert alert-success shadow-lg text-sm">${icon("check")}<span>${esc(text)}</span></div>`);
  $("#toast").replaceChildren(t);
  setTimeout(() => t.remove(), 4500);
}

const segment = (key, items, now, label) => `<div class="flex gap-1 rounded-box bg-base-200 p-1" role="group" aria-label="${label}">${items.map(([k, n]) => `<button type="button" class="cursor-pointer rounded-field px-3.5 py-1 text-xs ${now === k ? "bg-base-100 font-medium shadow-sm" : "text-muted"}" data-${key}="${k}" aria-pressed="${now === k}">${n}</button>`).join("")}</div>`;

/* ---------- 목록 화면 ---------- */
function drawList() {
  const tabs = tabsFor(ui.page), rows = rowsFor(ui.page), stock = ui.page === "stock";
  const add = { out: "출고 지시 등록", in: "반입예정 등록" }[ui.page];
  $("#main").innerHTML = `<div class="flex min-h-0 flex-1 gap-5 px-3 pb-3 sm:px-6 sm:pb-6"><div class="flex min-w-0 flex-1 overflow-hidden rounded-box border border-base-content/20 bg-base-100 shadow-sm">
    ${stock ? '<aside id="tree" class="hidden w-48 shrink-0 overflow-y-auto border-r border-base-200 py-3 xl:block" aria-label="구역과 위치"></aside>' : ""}
    <section class="flex min-w-0 flex-1 flex-col">
      <div class="flex flex-wrap items-center gap-3 px-4 pt-4 pb-3">
        ${stock ? segment("mode", [["slice", "구획별"], ["product", "상품별"]], ui.mode, "보기") : ""}
        <label class="input input-sm w-full sm:w-72"><span class="text-muted">${icon("search")}</span><input type="search" id="q" placeholder="${{ out: "지시 번호, 납품처, 상품", in: "예정 문서, 공급처, 상품", put: "예정 문서, 상품" }[ui.page] || "위치, 상품"}" value="${esc(ui.q)}" aria-label="목록 검색"></label>
        <span class="text-[13px] text-muted" id="total"></span>
        <div class="flex-1"></div>
        ${stock ? `<ul class="hidden gap-4 text-xs text-muted lg:flex">${[["bg-chart-free", "빈 수량"], ["bg-chart-alloc", "할당"], ["bg-chart-hold", "보류"]].map(([c, n]) => `<li class="flex items-center gap-1.5"><i class="size-2.5 rounded-[2px] ${c}"></i>${n}</li>`).join("")}</ul>` : ""}
        ${add ? `<button type="button" class="btn btn-sm btn-primary" data-new${role === "demo-viewer" ? " disabled" : ""}>${icon("plus")}${add}</button>` : ""}
      </div>
      ${tabs.length > 1 ? `<div role="tablist" class="tabs tabs-border tabs-sm shrink-0 flex-nowrap overflow-x-auto overflow-y-hidden [scrollbar-width:none] border-b border-base-200 px-2">${tabs.map(([k, n, f]) => { const c = rows.filter(f).length; return `<button type="button" role="tab" class="tab shrink-0 flex-nowrap gap-1.5 whitespace-nowrap ${ui.tab === k ? "tab-active font-semibold" : "text-muted"}" aria-selected="${ui.tab === k}" data-tab="${k}">${n}<span class="text-xs ${ui.tab === k ? "text-info" : "text-muted"}">${c}</span></button>`; }).join("")}</div>` : '<div class="border-b border-base-200"></div>'}
      <div id="grid" class="min-h-0 flex-1"></div>
    </section></div>
    <aside id="panel" class="hidden" aria-label="상세"></aside>
  </div>`;
  if (grid) grid.destroy();
  grid = agGrid.createGrid($("#grid"), {
    theme: THEME, localeText: LOCALE, columnDefs: GRIDS[stock ? ui.mode : ui.page], rowData: filtered(), getRowId: (p) => String(p.data.id),
    defaultColDef: { sortable: true, resizable: true, suppressHeaderMenuButton: true }, animateRows: false,
    rowSelection: { mode: "singleRow", checkboxes: false, enableClickSelection: "enableSelection" },
    onSelectionChanged: (e) => { const r = e.api.getSelectedRows()[0]; if (r && String(r.id) !== String(ui.sel)) select(r.id); },
    onFirstDataRendered: syncSelection
  });
  $("#total").textContent = `${num(filtered().length)}건`;
  if (stock) drawTree();
  drawPanel();
}
function syncSelection() {
  if (!grid) return;
  const node = ui.sel != null && grid.getRowNode(String(ui.sel));
  if (node) { node.setSelected(true, true); grid.ensureNodeVisible(node); } else grid.deselectAll();
}
// 처리한 뒤 목록, 탭 건수, 메뉴 건수를 함께 갱신한다. 표는 다시 만들지 않는다.
function refresh() {
  drawNav();
  if (ui.page === "home") { drawHome(); return; }
  if (!grid) return;
  grid.setGridOption("rowData", filtered());
  $("#total").textContent = `${num(filtered().length)}건`;
  const rows = rowsFor(ui.page);
  tabsFor(ui.page).forEach(([k, , f]) => { const t = $(`[data-tab="${k}"] span`); if (t) t.textContent = rows.filter(f).length; });
  if (ui.page === "stock") drawTree();
  syncSelection();
  drawPanel();
}
function drawTree() {
  const rows = sliceRows();
  const item = (key, label, n, deep) => `<li><button type="button" class="flex w-full cursor-pointer items-center justify-between py-1.5 pr-4 text-[13px] ${deep ? "pl-9" : "pl-4 font-medium"} ${ui.loc === key ? "bg-primary/10 text-info" : "hover:bg-base-200"}" data-loc="${key ?? ""}" aria-pressed="${ui.loc === key}"><span>${label}</span><span class="text-xs text-muted">${n}</span></button></li>`;
  $("#tree").innerHTML = `<ul>${item(null, "전체 구역", rows.length)}${ZONES.map(([, z]) => { const own = rows.filter((r) => r.zone === z); return item(z, z, own.length) + [...new Set(own.map((r) => r.loc))].map((loc) => item(loc, `위치 ${loc}`, own.filter((r) => r.loc === loc).length, true)).join(""); }).join("")}</ul>`;
}

/* ---------- 상세 패널 ---------- */
function select(id) {
  ui.sel = id; ui.view = "work"; ui.err = null; ui.act = null; ui.form = null;
  if (["out", "in", "put"].includes(ui.page)) {
    const side = sideOf(ui.page), l = lineOf(S, side, Number(id)), own = gaps(side, l).filter((s) => s.act === ui.tab)[0] || nextGap(side, l);
    if (own && can(own.act)) open(own.act);
  }
  history.replaceState(null, "", `#${ui.page}/${id}`);
  drawPanel();
}
function open(key) { ui.act = key; ui.err = null; ui.form = newForm(sideOf(ui.page), Number(ui.sel), key); }
function drawPanel() {
  const box = $("#panel");
  if (!box) return;
  const html = ui.sel == null ? "" : { out: linePanel, in: linePanel, put: linePanel, stock: stockPanel, ex: casePanel, hold: holdPanel }[ui.page]();
  box.className = html ? "fixed inset-0 z-20 flex flex-col overflow-hidden bg-base-100 lg:static lg:z-auto lg:w-[400px] lg:shrink-0 lg:rounded-box lg:border lg:border-base-content/20 lg:shadow-sm" : "hidden";
  box.innerHTML = html;
  if (grid) grid.setColumnsVisible(FOLD[ui.page].filter((c) => grid.getColumn(c)), !html && innerWidth >= 640);
  if (grid) grid.setColumnsVisible(["party", "vendor"].filter((c) => grid.getColumn(c)), innerWidth >= 640);
}
const panelHead = (title, sub, tag = "") => `<div class="flex items-start gap-3 px-5 pt-4 pb-3"><div class="min-w-0 flex-1"><div class="flex flex-wrap items-center gap-2"><h2 class="text-[17px] font-semibold">${title}</h2>${tag}</div><p class="mt-0.5 text-[13px] text-muted">${sub}</p></div><button type="button" class="btn btn-ghost btn-sm btn-square" data-close aria-label="상세 닫기">${icon("x")}</button></div>`;
const facts = (list) => `<dl class="grid grid-cols-3 divide-x *:first:pl-5 divide-base-200 border-y border-base-200">${list.map(([k, v, cls = ""]) => `<div class="px-4 py-2.5"><dt class="text-xs text-muted">${k}</dt><dd class="mt-0.5 text-base font-semibold ${cls}">${v}</dd></div>`).join("")}</dl>`;
const errorBox = () => (ui.err ? `<div class="alert alert-error alert-soft mb-3 items-start py-2 text-[13px]" role="alert" id="err">${icon("triangle-alert")}<div>${ui.err[1]} <span class="opacity-70">${ui.err[0]}</span></div></div>` : "");
const field = (label, inner, wide) => `<label class="flex flex-col gap-1 ${wide ? "col-span-2" : ""}"><span class="text-xs text-muted">${label}</span>${inner}</label>`;
const input = (name, value, more = "") => `<input name="${name}" class="input input-sm w-full ${ui.err && name === "qty" ? "input-error" : ""}" autocomplete="off" value="${esc(value)}" ${ui.err && name === "qty" ? 'aria-invalid="true" aria-describedby="err"' : ""} ${more}>`;
const qtyInput = (name, value, more = "") => `<span class="input input-sm w-full ${ui.err && name === "qty" ? "input-error" : ""}"><input name="${name}" class="text-right font-semibold" inputmode="numeric" autocomplete="off" value="${esc(value)}" ${ui.err && name === "qty" ? 'aria-invalid="true" aria-describedby="err"' : ""} ${more}><span class="text-xs text-muted">EA</span></span>`;

function linePanel() {
  const side = sideOf(ui.page), l = lineOf(S, side, Number(ui.sel));
  if (!l) return "";
  const s = status(side, l);
  const views = [["work", "작업"], ["stock", "재고"], ["log", "이력"]];
  const body = { work: () => workView(side, l), stock: () => stockView(l.p), log: () => logView(side, l) }[ui.view]();
  return `${panelHead(l.no, `${side === "out" ? l.party : l.vendor}`, badge(s.text, s.tone))}
    <div class="flex items-center gap-2 px-5 pb-3 text-sm"><span class="font-medium">${nm(l.p)}</span><span class="text-muted">${code(l.p)}</span></div>
    ${facts(side === "out" ? [["지시", num(l.req)], ["출고", num(l.ship)], ["상품 가용", num(avail(S, l.p)), avail(S, l.p) <= 0 ? "text-error" : ""]] : [["예정", num(l.plan)], ["반입 확정", num(l.confirmed)], ["적치", num(l.stored)]])}
    <div role="tablist" class="tabs tabs-border tabs-sm border-b border-base-200 px-3">${views.map(([k, n]) => `<button type="button" role="tab" class="tab ${ui.view === k ? "tab-active font-semibold" : "text-muted"}" aria-selected="${ui.view === k}" data-view="${k}">${n}</button>`).join("")}</div>
    <div class="min-h-0 flex-1 overflow-y-auto px-5 py-4">${body}</div>`;
}
function workView(side, l) {
  const goal = side === "out" ? eff(l) : l.plan;
  let prev = goal;
  const steps = STEPS[side].filter((s) => !s.only || s.only(l));
  const holder = steps.filter((s) => ui.act && (s.act === ui.act || (s.back || []).includes(ui.act)) && A[s.act].max(l) > 0).pop() || steps.find((s) => ui.act && (s.act === ui.act || (s.back || []).includes(ui.act)));
  const list = steps.map((s) => {
    const cur = s.cur(l), fail = s.fail ? s.fail(l) : 0, max = s.act ? A[s.act].max(l) : 0, want = s.want ? s.want(l) : max;
    const target = s.name === "반송" ? l.fail : prev;
    if (s.name !== "반송") prev = cur;
    const full = target > 0 && cur + fail >= target, here = holder === s;
    const right = here ? "" : max > 0 ? (can(s.act) ? `<button type="button" class="btn btn-xs" data-act="${s.act}">${A[s.act].verb}</button>` : "") : want > 0 ? '<span class="text-xs text-error">가용 부족</span>' : "";
    return `<li class="step ${full ? "step-primary" : max > 0 ? "step-now" : ""}" data-content="${full ? "✓" : ""}"><div class="pb-3 pt-0.5">
      <div class="flex min-h-6 items-center gap-2 text-[13.5px]"><span class="${max > 0 || full ? "font-medium" : "text-muted"}">${s.name}</span><span class="ml-auto">${target || cur ? `<span class="font-semibold">${num(cur)}</span><span class="text-muted"> / ${num(target)}</span>` : '<span class="text-muted">-</span>'}</span><span class="flex w-18 justify-end">${right}</span></div>
      ${fail ? `<p class="text-xs text-warning">불합격 ${num(fail)}</p>` : ""}${here ? formHtml(side, l, s) : ""}</div></li>`;
  }).join("");
  const cancel = side === "out" && can("orderCancel") && A.orderCancel.max(l) > 0;
  return `${ui.act === "orderCancel" ? formHtml(side, l, null) : ""}<ul class="steps steps-vertical flow w-full overflow-visible">${list}</ul>
    ${role === "demo-viewer" ? '<p class="mt-2 text-[13px] text-muted">조회 권한이라 처리할 수 없습니다.</p>' : ""}
    ${cancel && ui.act !== "orderCancel" ? '<div class="mt-2 border-t border-base-300 pt-3"><button type="button" class="btn btn-sm btn-ghost text-error" data-act="orderCancel">주문 취소</button></div>' : ""}`;
}
function formHtml(side, l, step) {
  const key = ui.act, a = A[key], f = ui.form, max = a.max(l);
  const back = step ? [step.act, ...(step.back || [])].filter((k) => k !== key && can(k) && A[k].max(l) > 0) : [];
  const bads = ["unreserve", "deallocate", "taskCancel", "shortage", "pickReturn", "orderCancel"].includes(key);
  return `<form class="mt-2 rounded-box border border-base-300 p-3.5" data-form aria-label="${a.verb}">
    <div class="mb-3 flex items-baseline justify-between"><h3 class="font-semibold">${a.verb}</h3><span class="text-xs text-muted">처리 가능 ${num(max)}</span></div>${errorBox()}
    <div class="grid grid-cols-2 gap-x-3 gap-y-2.5">
      ${field(a.fail ? "합격 수량" : "수량", qtyInput("qty", f.qty, a.whole ? "readonly" : ""), !a.fail && !a.doc)}
      ${a.fail ? field("불합격 수량", qtyInput("fail", f.fail)) : ""}
      ${a.doc ? field(a.docLabel, input("doc", f.doc, "required")) : ""}
      ${a.slice ? field("할당할 구획", `<select name="slice" class="select select-sm w-full">${usable(S, l.p).map((s) => `<option value="${s.id}"${s.id === f.slice ? " selected" : ""}>위치 ${s.loc}, 빈 수량 ${num(free(s))}</option>`).join("") || "<option value=\"\">쓸 수 있는 구획이 없습니다</option>"}</select>`, true) : ""}
      ${a.to ? field("도착 위치", `<select name="to" class="select select-sm w-full">${[...new Set(S.slices.filter((s) => zoneOf(s.loc) === "st").map((s) => s.loc))].sort().map((x) => `<option${x === f.to ? " selected" : ""}>${x}</option>`).join("")}</select>`) : ""}
      ${a.doc ? field("적용일", input("date", f.date, "required"), !a.to) : ""}
    </div>
    <div id="effect">${effectHtml(side, l)}</div>
    <div class="mt-3 flex flex-wrap items-center gap-2"><button type="submit" class="btn btn-sm ${bads ? "btn-error" : "btn-primary"}">${a.verb} 처리</button>
      ${back.length ? `<span class="ml-auto flex gap-1">${back.map((k) => `<button type="button" class="btn btn-ghost btn-xs text-muted" data-act="${k}">${A[k].verb}</button>`).join("")}</span>` : ""}</div>
  </form>`;
}
// 처리하면 바뀌는 구획의 수량을 앞뒤로 보여 준다.
function effectHtml(side, l) {
  const f = ui.form;
  if (problem(side, l.id, ui.act, f)) return "";
  const next = structuredClone(S);
  A[ui.act].run(next, lineOf(next, side, l.id), f.qty, f);
  const rows = next.slices.map((s) => [sliceOf(S, s.id) || { on: 0, alloc: 0, hold: 0 }, s]).filter(([a, b]) => ["on", "alloc", "hold"].some((k) => a[k] !== b[k]));
  const cell = (a, b) => (a === b ? `<td class="text-right text-muted">${num(a)}</td>` : `<td class="text-right"><span class="text-muted">${num(a)}</span> <span aria-label="에서">→</span> <span class="font-semibold">${num(b)}</span></td>`);
  return `<div class="mt-3 border-t border-base-300 pt-2.5"><p class="text-[13px]">${A[ui.act].say(l, f.qty, f)}</p>${rows.length ? `<table class="table table-xs mt-1.5"><thead><tr><th scope="col" class="pl-0">구획</th><th scope="col" class="text-right">보유</th><th scope="col" class="text-right">할당</th><th scope="col" class="text-right pr-0">보류</th></tr></thead><tbody>${rows.map(([a, b]) => `<tr><th scope="row" class="pl-0 font-normal">${zoneName(b.loc)} ${b.loc}</th>${cell(a.on, b.on)}${cell(a.alloc, b.alloc)}${cell(a.hold, b.hold)}</tr>`).join("")}</tbody></table>` : ""}</div>`;
}
function stockView(p) {
  const rows = S.slices.filter((s) => s.p === p && s.on > 0).sort((a, b) => a.loc - b.loc);
  return `<table class="table table-sm"><thead><tr><th scope="col" class="pl-0">구획</th><th scope="col" class="text-right">보유</th><th scope="col" class="text-right">할당</th><th scope="col" class="text-right">보류</th><th scope="col" class="text-right pr-0">빈 수량</th></tr></thead><tbody>${rows.map((s) => `<tr><th scope="row" class="pl-0 font-normal">${zoneName(s.loc)} ${s.loc}${s.count ? ' <span class="text-xs text-warning">실사 중</span>' : ""}</th><td class="text-right">${num(s.on)}</td><td class="text-right">${num(s.alloc)}</td><td class="text-right">${num(s.hold)}</td><td class="pr-0 text-right font-medium">${num(free(s))}</td></tr>`).join("") || '<tr><td colspan="5" class="pl-0 text-muted">보유 재고가 없습니다.</td></tr>'}</tbody></table>`;
}
function logView(side, l) {
  const rows = S.log.filter((e) => e.side === side && e.id === l.id).reverse();
  return rows.length ? `<ol class="divide-y divide-base-300">${rows.map((e) => `<li class="flex items-baseline gap-3 py-2 text-[13px]"><span class="w-10 text-muted">${e.time}</span><span class="min-w-0 flex-1"><span class="font-medium">${e.verb}</span> ${num(e.qty)}<br><span class="text-xs text-muted">${[esc(e.doc), e.by].filter(Boolean).join(", ")}</span></span></li>`).join("")}</ol>` : '<p class="text-[13px] text-muted">아직 처리한 내용이 없습니다.</p>';
}
function stockPanel() {
  const slice = ui.mode === "slice" ? sliceOf(S, ui.sel) : null, p = slice ? slice.p : Number(ui.sel), r = productRows().find((x) => x.p === p);
  const minus = (n) => (n ? `-${num(n)}` : "0");
  const line = (k, v, strong) => `<div class="flex justify-between py-1.5 text-[13px] ${strong ? "border-t border-base-300 font-semibold" : ""}"><dt class="${strong ? "" : "text-muted"}">${k}</dt><dd>${v}</dd></div>`;
  const hold = slice && zoneOf(slice.loc) === "st" && !slice.count && free(slice) > 0 && role !== "demo-viewer";
  return `${panelHead(nm(p), code(p))}${facts([["보유", num(r.on)], ["할당", num(r.alloc)], ["가용", num(r.avail), r.avail <= 0 ? "text-error" : ""]])}
    <div class="min-h-0 flex-1 overflow-y-auto px-5 py-4">
      <h3 class="mb-1 font-semibold">가용량 계산</h3><dl class="mb-5">${line("보유", num(r.on))}${line("할당", minus(r.alloc))}${line("보류", minus(r.hold))}${line("구획을 정하지 않은 예약", minus(r.pool))}${line("입고장에 있거나 실사 중", minus(r.wait))}${line("가용", num(r.avail), true)}</dl>
      <h3 class="mb-1 font-semibold">구획별 재고</h3>${stockView(p)}
      ${hold ? `<form class="mt-5 rounded-box border border-base-300 p-3.5" data-holdform><div class="mb-3 flex items-baseline justify-between"><h3 class="font-semibold">위치 ${slice.loc} 보류</h3><span class="text-xs text-muted">빈 수량 ${num(free(slice))}</span></div>${errorBox()}<div class="grid grid-cols-2 gap-x-3 gap-y-2.5">${field("수량", qtyInput("qty", ui.form ? ui.form.qty : ""))}${field("보류 전표 번호", input("doc", docNo("HD"), "required"))}${field("사유", input("reason", "RECALL_REVIEW", "required"), true)}</div><button type="submit" class="btn btn-sm mt-3">보류 처리</button></form>` : ""}
    </div>`;
}
function holdPanel() {
  const h = S.holds.find((x) => x.id === Number(ui.sel));
  if (!h) return "";
  const s = sliceOf(S, h.slice);
  return `${panelHead(h.doc, `${nm(s.p)} ${code(s.p)}`)}${facts([["위치", s.loc], ["보류", num(h.qty)], ["구획 보유", num(s.on)]])}<div class="px-5 py-4"><p class="mb-4 text-[13px]">해제하면 ${num(h.qty)}개가 다시 가용에 들어갑니다. 사유는 ${esc(h.reason)}입니다.</p>${role === "demo-viewer" ? "" : '<button type="button" class="btn btn-sm btn-primary" data-release>보류 해제</button>'}</div>`;
}
function casePanel() {
  const id = Number(String(ui.sel).slice(1));
  if (String(ui.sel)[0] === "f") {
    const l = lineOf(S, "out", id);
    if (!l.fail) return "";
    return `${panelHead(l.no, `${l.party}, ${nm(l.p)}`, badge("처분 대기", "warn"))}${facts([["피킹", num(l.pick)], ["합격", num(l.pass)], ["불합격", num(l.fail), "text-warning"]])}<div class="px-5 py-4">${role === "demo-manager" ? `<p class="mb-3 text-[13px]">정상이면 합격으로 바꿔 출고할 수 있고, 파손이면 재고를 막고 모자란 수량을 다시 예약합니다.</p><div class="flex gap-2"><button type="button" class="btn btn-sm btn-primary" data-dispose="ok">정상 처분</button><button type="button" class="btn btn-sm" data-dispose="bad">파손 처분</button></div>` : '<p class="text-[13px] text-muted">관리자가 처분합니다.</p>'}</div>`;
  }
  const c = S.counts.find((x) => x.id === id), s = sliceOf(S, c.slice), at = ["need", "registered", "approved", "done"].indexOf(c.status);
  const op = role === "demo-operator", mgr = role === "demo-manager", loss = c.book - c.counted, more = loss - c.short, low = s.alloc + s.hold - c.short;
  const action = {
    need: op ? `<form class="rounded-box border border-base-300 p-3.5" data-countform>${errorBox()}<div class="grid grid-cols-2 gap-3">${field("센 수량", qtyInput("qty", ui.form ? ui.form.qty : ""))}${field("실사 전표 번호", input("doc", docNo("CNT"), "required"))}</div><p class="mt-2 text-xs text-muted">구획에 실제로 있는 전체 수량입니다. ${num(low)}부터 ${num(s.on)}까지 등록할 수 있습니다.</p><button type="submit" class="btn btn-sm btn-primary mt-3">실사 등록</button></form>` : '<p class="text-[13px] text-muted">작업자가 구획을 세고 등록합니다.</p>',
    registered: `${more > 0 ? `<div class="alert alert-warning alert-soft mb-3 py-2 text-[13px]">${icon("triangle-alert")}<span>신고한 부족보다 ${num(more)} 더 모자랍니다.</span></div>` : ""}${mgr ? `<div class="flex gap-2"><button type="button" class="btn btn-sm btn-primary" data-count="approve">감모 ${num(loss)} 승인</button><button type="button" class="btn btn-sm" data-count="again">취소하고 다시 세기</button></div>` : '<p class="text-[13px] text-muted">등록한 사람과 다른 관리자가 승인합니다.</p>'}`,
    approved: op ? `<button type="button" class="btn btn-sm btn-primary" data-count="settle">장부를 실사 수량으로 확정</button>` : '<p class="text-[13px] text-muted">작업자가 확정합니다.</p>',
    done: '<p class="text-[13px] text-muted">끝난 실사입니다. 이 구획을 다시 쓸 수 있습니다.</p>'
  }[c.status];
  const step = (i, n, who) => `<li class="step ${i < at ? "step-primary" : ""}" data-content="${i < at ? "✓" : i + 1}"><span class="text-[13px] ${i === at ? "font-semibold" : ""}">${n}<br><span class="text-xs font-normal text-muted">${who}</span></span></li>`;
  return `${panelHead(`위치 ${c.loc} 부족 실사`, `${nm(c.p)} ${code(c.p)}`, badge(...CASE[c.status]))}${facts([["장부", num(c.status === "need" ? s.on : c.book)], ["신고한 부족", num(c.short)], ["센 수량", c.status === "need" ? "-" : num(c.counted)]])}<div class="min-h-0 flex-1 overflow-y-auto px-5 py-4"><ul class="steps mb-5 w-full">${step(0, "등록", c.by || "작업자")}${step(1, "승인", c.approver || "관리자")}${step(2, "확정", "작업자")}</ul>${action}</div>`;
}

/* ---------- 현황 ---------- */
const stagesOf = (side) => STEPS[side].filter((s) => s.act && s.act !== "giveback").map((s) => {
  const waits = S[side].map((l) => (s.want ? s.want(l) : A[s.act].max(l))).filter((n) => n > 0);
  return { name: s.name, page: ["putTask", "putaway"].includes(s.act) ? "put" : side, act: s.act, lines: waits.length, wait: sum(waits, (n) => n), done: sum(S[side], (l) => s.cur(l) + (s.fail ? s.fail(l) : 0)) };
});
const cardHead = (name, title, right = "") => `<div class="flex min-h-8 flex-wrap items-center gap-2.5 px-5 pt-5 pb-3">${icon(name, "size-4.5")}<h2 class="flex-1 font-medium">${title}</h2>${right}</div>`;
const legend = (items) => `<ul class="flex flex-wrap gap-x-4 gap-y-1 text-xs text-muted">${items.map(([c, n]) => `<li class="flex items-center gap-1.5"><i class="size-2.5 rounded-[2px] ${c}"></i>${n}</li>`).join("")}</ul>`;
// 단계 막대: 바탕은 문서 수량 전체, 아래는 처리한 수량, 위는 지금 기다리는 수량
function stageChart() {
  const side = ui.chart, rows = stagesOf(side), goal = sum(S[side], side === "out" ? eff : (l) => l.plan), wait = sum(rows, (r) => r.wait);
  return `<div class="flex flex-wrap items-start justify-between gap-3 px-6 pt-5"><h2 class="font-medium">단계별 처리 현황</h2>
      ${segment("chart", [["in", "입고"], ["out", "출고"]], side, "입고와 출고")}</div>
    <div class="px-6"><p class="flex items-baseline gap-2.5"><span class="text-3xl font-semibold">${num(wait)}</span><span class="text-sm text-muted">개가 다음 처리를 기다립니다</span></p><p class="mt-0.5 text-[13px] text-muted">${side === "out" ? "출고 지시" : "반입예정"} ${num(goal)}개 기준</p></div>
    <div class="flex gap-1 px-4 pt-6 sm:gap-2">${rows.map((r) => `<button type="button" class="tooltip group flex min-w-0 flex-1 cursor-pointer flex-col items-center" data-go="${r.page}:${r.act}" data-tip="처리 ${num(r.done)}, 대기 ${num(r.wait)} (${r.lines}줄)" aria-label="${r.name}: 처리 ${num(r.done)}개, 대기 ${num(r.wait)}개. 목록 열기"><span class="flex h-44 w-8 flex-col justify-end gap-0.5 overflow-hidden rounded-lg bg-base-200/70 group-hover:bg-base-300"><i class="rounded-[2px] bg-chart-wait" style="height:${(r.wait / goal) * 100}%"></i><i class="rounded-[2px] bg-chart-done" style="height:${(r.done / goal) * 100}%"></i></span><span class="mt-2.5 text-xs text-muted">${r.name}</span><span class="text-[13px] font-medium">${r.wait ? num(r.wait) : "-"}</span></button>`).join("")}</div>
    <div class="mt-auto flex justify-center px-5 pt-4 pb-5">${legend([["bg-chart-done", "처리한 수량"], ["bg-chart-wait", "대기 수량(아래 숫자)"]])}</div>`;
}
// 30분마다 처리한 건수
function hourChart() {
  const slot = (t) => { const [h, m] = t.split(":").map(Number); return h * 2 + (m >= 30 ? 1 : 0); };
  const used = S.log.filter((e) => e.side), first = slot(S.log[0].time), last = slot(S.log[S.log.length - 1].time);
  const bins = Array.from({ length: last - first + 1 }, (_, i) => ({ time: `${String(Math.floor((first + i) / 2)).padStart(2, "0")}:${(first + i) % 2 ? "30" : "00"}`, in: 0, out: 0 }));
  used.forEach((e) => { bins[slot(e.time) - first][e.side] += 1; });
  const top = Math.max(5, Math.ceil(Math.max(...bins.flatMap((b) => [b.in, b.out])) / 5) * 5), marks = [top, (top * 2) / 3, top / 3, 0].map(Math.round);
  const path = (k) => bins.map((b, i) => `${i ? "V" : "M0,"}${100 - (b[k] / top) * 100}H${i + 1}`).join("");
  const stat = (k, n) => `<div class="px-6 text-center first:pl-0"><p class="text-[13px] text-muted">${n}</p><p class="text-lg font-semibold">${num(used.filter((e) => e.side === k).length)}건</p></div>`;
  return `<div class="flex items-center justify-between px-6 pt-5"><h2 class="font-medium">시간대별 처리 건수</h2><span class="text-xs text-muted">30분 단위</span></div>
    <div class="flex divide-x divide-base-200 px-6 pt-4">${stat("in", "입고")}${stat("out", "출고")}</div>
    <div class="flex min-h-44 flex-1 gap-2 px-6 pt-5"><div class="flex flex-col justify-between text-right text-[11px] leading-none text-muted" aria-hidden="true">${marks.map((m) => `<span>${m}</span>`).join("")}</div>
      <div class="relative flex-1"><div class="absolute inset-0 flex flex-col justify-between" aria-hidden="true">${marks.map(() => '<i class="border-t border-base-200"></i>').join("")}</div>
        <svg class="absolute inset-0 size-full overflow-visible" viewBox="0 0 ${bins.length} 100" preserveAspectRatio="none" fill="none" stroke-width="2" role="img" aria-label="30분마다 처리한 입고와 출고 건수"><path d="${path("in")}" class="stroke-base-content/45" vector-effect="non-scaling-stroke"/><path d="${path("out")}" class="stroke-primary" vector-effect="non-scaling-stroke"/></svg>
        <div class="absolute inset-0 flex">${bins.map((b, i) => `<span class="tooltip ${i > bins.length / 2 ? "tooltip-left" : "tooltip-right"} h-full flex-1 hover:bg-base-content/5" data-tip="${b.time}부터 입고 ${b.in}건, 출고 ${b.out}건"></span>`).join("")}</div></div></div>
    <div class="flex pt-2 pr-6 pl-11 text-[11px] text-muted" aria-hidden="true">${bins.map((b) => `<span class="flex-1">${b.time.endsWith("00") ? b.time : ""}</span>`).join("")}</div>
    <div class="flex justify-center px-5 pt-3 pb-5">${legend([["bg-primary", "출고"], ["bg-base-content/45", "입고"]])}</div>`;
}
function drawHome() {
  if (grid) { grid.destroy(); grid = null; }
  const list = alerts(), goal = sum(S.out, eff), shipped = sum(S.out, (l) => l.ship);
  const total = (side) => S[side].filter((l) => gaps(side, l).length || (side === "out" && l.fail)).length;
  const busy = (side) => stagesOf(side).filter((r) => r.lines).sort((a, b) => b.lines - a.lines).slice(0, 2).map((r) => `${r.name} ${r.lines}줄`).join(", ") || "기다리는 줄 없음";
  const short = list.filter((a) => a.tone === "bad").length, kinds = list.length ? `가용 부족 ${short}, 예외 ${list.length - short}` : "모두 처리했습니다";
  const kpi = [["처리할 반입", total("in"), badge(`전체 ${S.in.length}줄`, "neutral"), busy("in"), "package-open", "in"], ["처리할 출고", total("out"), badge(`전체 ${S.out.length}줄`, "neutral"), busy("out"), "truck", "out"], ["출고 확정", shipped, badge(`${goal ? Math.round((shipped / goal) * 100) : 0}%`, "ok"), `지시 ${num(goal)}개 중`, "check", "out"], ["확인 필요", list.length, list.length ? badge("조치 필요", "bad") : "", kinds, "triangle-alert", "ex"]];
  const zones = ZONES.map(([z, name]) => { const own = S.slices.filter((s) => zoneOf(s.loc) === z); return { name, on: sum(own, (s) => s.on), alloc: sum(own, (s) => s.alloc), hold: sum(own, (s) => s.hold) }; });
  const zmax = Math.max(...zones.map((z) => z.on), 1), card = "flex flex-col rounded-box border border-base-content/20 bg-base-100 shadow-sm";
  $("#main").innerHTML = `<div class="min-h-0 flex-1 overflow-x-hidden overflow-y-auto px-3 pb-6 sm:px-6"><div class="grid grid-cols-1 gap-5 xl:grid-cols-12">
    <dl class="grid grid-cols-2 gap-3 sm:gap-5 xl:col-span-12 xl:grid-cols-4">${kpi.map(([k, v, b, s, i]) => `<div class="flex items-start justify-between gap-2 rounded-box border border-base-content/20 bg-base-100 p-4 shadow-sm sm:p-5"><div class="min-w-0"><dt class="text-sm text-muted">${k}</dt><dd><span class="mt-1.5 flex flex-wrap items-center gap-x-2.5"><span class="text-2xl font-semibold">${num(v)}</span>${b}</span><span class="mt-1 block text-[13px] text-muted">${s}</span></dd></div><span class="hidden size-9 shrink-0 place-items-center rounded-box bg-base-200 sm:grid">${icon(i, "size-5")}</span></div>`).join("")}</dl>
    <section class="${card} xl:col-span-7">${stageChart()}</section>
    <section class="${card} xl:col-span-5">${hourChart()}</section>
    <section class="${card} xl:col-span-7">${cardHead("boxes", "구역별 재고", legend([["bg-chart-free", "빈 수량"], ["bg-chart-alloc", "할당"], ["bg-chart-hold", "보류"]]))}
      <div class="overflow-x-auto pb-2"><table class="table table-sm"><thead><tr><th scope="col" class="pl-5">구역</th><th scope="col" class="w-2/5"><span class="sr-only">구성</span></th><th scope="col" class="text-right">보유</th><th scope="col" class="text-right">할당</th><th scope="col" class="text-right">보류</th><th scope="col" class="pr-5 text-right">빈 수량</th></tr></thead><tbody>${zones.map((z) => `<tr><th scope="row" class="py-3 pl-5 font-normal whitespace-nowrap">${z.name}</th><td class="min-w-32" title="빈 수량 ${num(z.on - z.alloc - z.hold)}, 할당 ${num(z.alloc)}, 보류 ${num(z.hold)}">${mixBar(z.on - z.alloc - z.hold, z.alloc, z.hold, zmax)}</td><td class="text-right font-medium">${num(z.on)}</td><td class="text-right">${num(z.alloc)}</td><td class="text-right">${num(z.hold)}</td><td class="pr-5 text-right">${num(z.on - z.alloc - z.hold)}</td></tr>`).join("")}</tbody></table></div></section>
    <section class="${card} xl:col-span-5 xl:row-span-2">${cardHead("bell", "확인 필요", '<a href="#ex" class="btn btn-sm btn-ghost border-base-300">예외 처리로</a>')}<div class="flex flex-col gap-1 px-3 pb-4">${list.map(alertItem).join("") || '<p class="px-2 py-3 text-[13px] text-muted">확인할 것이 없습니다.</p>'}</div></section>
    <section class="${card} xl:col-span-7">${cardHead("scroll-text", "최근 처리")}<div class="overflow-x-auto pb-2"><table class="table table-sm"><thead><tr>${["시각", "작업", "문서", "상품", "수량", "처리자"].map((h, i) => `<th scope="col" class="${i === 0 ? "pl-5" : ""} ${i === 4 ? "text-right" : ""}">${h}</th>`).join("")}<th scope="col" class="pr-5"><span class="sr-only">열기</span></th></tr></thead><tbody>${S.log.slice(-7).reverse().map((e) => `<tr class="whitespace-nowrap"><td class="pl-5 text-muted">${e.time}</td><td class="font-medium">${e.verb}</td><td>${e.no}</td><td>${nm(e.p)}</td><td class="text-right">${num(e.qty)}</td><td class="text-muted">${e.by}</td><td class="pr-5 text-right">${e.side ? `<a href="#${e.side}/${e.id}" class="btn btn-ghost btn-xs btn-square" aria-label="${e.no} 열기">${icon("eye")}</a>` : ""}</td></tr>`).join("")}</tbody></table></div></section>
  </div></div>`;
}

/* ---------- 전체 검색 ---------- */
function openSearch() {
  $("#modal").innerHTML = `<div class="modal-box max-w-lg p-0"><label class="flex items-center gap-3 border-b border-base-200 px-5 py-4"><span class="text-muted">${icon("search")}</span><input id="find" type="search" class="flex-1 bg-transparent outline-none" placeholder="화면, 문서 번호, 상품, 위치" autocomplete="off" aria-label="전체 검색"></label><div id="found" class="max-h-96 overflow-y-auto p-2"></div></div><form method="dialog" class="modal-backdrop"><button>닫기</button></form>`;
  $("#modal").showModal();
  drawFound("");
  $("#find").focus();
}
function drawFound(q) {
  const key = q.trim().toLowerCase(), hit = (...v) => !key || v.some((x) => String(x).toLowerCase().includes(key));
  const groups = [["화면", NAV.flatMap(([g, items]) => items.filter(([, n]) => hit(n, g || "")).map(([k, n, i]) => [k, i, n, g || ""]))]];
  if (key) groups.push(
    ["출고", S.out.filter((l) => hit(l.no, l.party, nm(l.p), code(l.p))).map((l) => [`out/${l.id}`, "truck", l.no, `${l.party}, ${nm(l.p)}`])],
    ["반입", S.in.filter((l) => hit(l.no, l.vendor, nm(l.p), code(l.p))).map((l) => [`in/${l.id}`, "package-open", l.no, `${l.vendor}, ${nm(l.p)}`])],
    ["재고", sliceRows().filter((s) => hit(`위치 ${s.loc}`, s.name, s.code)).map((s) => [`stock/${s.id}`, "boxes", `위치 ${s.loc}`, `${s.name}, 보유 ${num(s.on)}`])]);
  $("#found").innerHTML = groups.filter(([, r]) => r.length).map(([g, r]) => `<p class="px-3 pt-2 pb-1 text-xs text-muted">${g}</p>${r.slice(0, key ? 5 : 20).map(([href, i, t, sub]) => `<a href="#${href}" class="flex items-center gap-3 rounded-box px-3 py-2 text-sm hover:bg-base-200 focus:bg-base-200" data-cancel>${icon(i)}<span class="font-medium">${t}</span><span class="truncate text-[13px] text-muted">${sub}</span></a>`).join("")}`).join("") || '<p class="px-3 py-6 text-center text-[13px] text-muted">찾은 것이 없습니다. 문서 번호나 상품 이름으로 찾아보세요.</p>';
}

/* ---------- 새 문서 ---------- */
function openNew() {
  const side = ui.page, out = side === "out", no = `${out ? "SO" : "PO"}-1215-${String(S[side].length + 1).padStart(3, "0")}`;
  $("#modal").innerHTML = `<div class="modal-box max-w-md p-0"><form id="newform"><div class="flex items-center justify-between border-b border-base-300 px-5 py-3"><h2 class="font-semibold">${out ? "출고 지시 등록" : "반입예정 등록"}</h2><button type="button" class="btn btn-ghost btn-sm btn-square" data-cancel aria-label="닫기">${icon("x")}</button></div>
    <div class="grid grid-cols-2 gap-3 px-5 py-4"><div class="col-span-2" id="newerr"></div>
      ${field(out ? "출고 지시 번호" : "예정 문서 번호", `<input name="no" class="input input-sm w-full" required value="${no}">`, true)}
      ${field(out ? "납품처" : "공급처", `<select name="party" class="select select-sm w-full">${(out ? PARTIES : VENDORS).map((x) => `<option>${x}</option>`).join("")}</select>`, true)}
      ${field("상품", `<select name="p" class="select select-sm w-full">${Object.keys(PRODUCTS).map((p) => `<option value="${p}">${code(p)} ${nm(p)}</option>`).join("")}</select>`)}
      ${field("수량", '<span class="input input-sm w-full"><input name="qty" class="text-right font-semibold" inputmode="numeric" autocomplete="off"><span class="text-xs text-muted">EA</span></span>')}</div>
    <div class="flex justify-end gap-2 border-t border-base-200 px-5 py-3"><button type="button" class="btn btn-sm btn-ghost border-base-300" data-cancel>닫기</button><button type="submit" class="btn btn-sm btn-primary">등록</button></div></form></div><form method="dialog" class="modal-backdrop"><button>닫기</button></form>`;
  $("#modal").showModal();
}
$("#modal").addEventListener("click", (e) => { if (e.target.closest("[data-cancel]")) $("#modal").close(); });
$("#modal").addEventListener("input", (e) => { if (e.target.id === "find") drawFound(e.target.value); });
$("#modal").addEventListener("keydown", (e) => { if (e.target.id === "find" && e.key === "Enter") { e.preventDefault(); const a = $("#found a"); if (a) a.click(); } });
$("#modal").addEventListener("submit", (e) => {
  if (e.target.id !== "newform") return;
  e.preventDefault();
  const f = new FormData(e.target), side = ui.page, n = toInt(f.get("qty")), no = f.get("no").trim();
  const err = S[side].some((l) => l.no === no) ? "이미 쓴 문서 번호입니다." : !/^[A-Za-z0-9_-]{1,40}$/.test(no) ? "문서 번호는 영문, 숫자, _, -로 40자까지 입력합니다." : !(n > 0) ? "수량은 1 이상의 정수로 입력하세요." : "";
  if (err) { $("#newerr").innerHTML = `<div class="alert alert-error alert-soft py-2 text-[13px]" role="alert">${err}</div>`; return; }
  const id = Math.max(...S[side].map((l) => l.id)) + 1, p = Number(f.get("p"));
  S[side].push(side === "out" ? { id, no, p, party: f.get("party"), req: n, cancel: 0, res: 0, al: 0, task: 0, pick: 0, pass: 0, fail: 0, ship: 0, from: {} } : { id, no, p, vendor: f.get("party"), plan: n, arrived: 0, pass: 0, fail: 0, confirmed: 0, returned: 0, tasked: 0, stored: 0, to: 201 });
  record(role, side === "out" ? "출고 지시" : "반입예정", no, p, n, "", side, id);
  $("#modal").close(); ui.tab = "all"; ui.q = ""; drawNav(); drawList(); select(id); syncSelection(); toast(`${no} 등록을 마쳤습니다.`);
});

/* ---------- 이벤트 ---------- */
function route() {
  const [page, id] = location.hash.slice(1).split("/");
  const next = PAGES[page] ? page : "home";
  if (next !== ui.page || !ui.ready) Object.assign(ui, { tab: ui.keepTab || "all", q: "", loc: null, mode: "slice" });
  Object.assign(ui, { page: next, sel: null, act: null, form: null, err: null, keepTab: null, ready: true });
  $("#nav-toggle").checked = false;
  drawNav();
  if (next === "home") drawHome();
  else if (GRIDS[next] || next === "stock") {
    if (id && !rowsFor(next).some((r) => String(r.id) === id)) ui.sel = null; else if (id) ui.sel = id;
    drawList();
    if (ui.sel != null) { select(ui.sel); syncSelection(); }
  } else { if (grid) { grid.destroy(); grid = null; } $("#main").innerHTML = `<div class="grid flex-1 place-items-center p-6 text-center"><div><p class="font-medium">${PAGES[next].name}</p><p class="mt-1 text-[13px] text-muted">이번 시안에서 그리지 않은 화면입니다. 목록과 상세 구성은 출고 화면과 같습니다.</p></div></div>`; }
}
addEventListener("hashchange", route);
function setRole(next) {
  role = next; drawTop();
  if (ui.page !== "home" && (GRIDS[ui.page] || ui.page === "stock")) { const keep = ui.sel; drawList(); if (keep != null) { select(keep); syncSelection(); } }
}
$("#user").addEventListener("click", (e) => {
  const b = e.target.closest("button");
  if (!b) return;
  $("#user").open = false;
  if (b.dataset.role) setRole(b.dataset.role); else { seed(); route(); toast("예시 자료를 처음 상태로 되돌렸습니다."); }
});
$("#bell").addEventListener("click", (e) => { if (e.target.closest("a")) $("#bell").open = false; });
document.addEventListener("click", (e) => ["#bell", "#user"].forEach((q) => { if (!e.target.closest(q)) $(q).open = false; }));
document.addEventListener("keydown", (e) => {
  if (e.key === "Escape") ["#bell", "#user"].forEach((q) => { if ($(q).open) { $(q).open = false; $(`${q} summary`).focus(); } });
  if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "k") { e.preventDefault(); if (!$("#modal").open) openSearch(); }
});
$("#search-button").addEventListener("click", openSearch);
$("#theme-button").addEventListener("click", () => {
  const next = document.documentElement.dataset.theme === "wms-dark" ? "wms" : "wms-dark";
  document.documentElement.dataset.theme = next;
  try { localStorage.setItem("wms-theme", next); } catch (e) { /* 저장하지 못해도 이번 화면에는 적용된다 */ }
  drawTop();
});
// 넓은 화면에서는 옆 메뉴를 접고 펴며, 좁은 화면에서는 메뉴를 위에 겹쳐 연다.
$("#menu-button").addEventListener("click", () => {
  if (innerWidth >= 1024) { $("#shell").classList.toggle("lg:drawer-open"); $("#nav-toggle").checked = false; } else $("#nav-toggle").checked = !$("#nav-toggle").checked;
  menuState();
});
const menuState = () => $("#menu-button").setAttribute("aria-expanded", String(innerWidth >= 1024 ? $("#shell").classList.contains("lg:drawer-open") : $("#nav-toggle").checked));

function finish(text) { ui.act = null; ui.form = null; ui.err = null; const page = ui.page; refresh(); if (["out", "in", "put"].includes(page)) select(ui.sel); toast(text); }
$("#main").addEventListener("click", (e) => {
  const go = e.target.closest("[data-go]");
  if (go) { e.preventDefault(); const [page, act] = go.dataset.go.split(":"); ui.keepTab = act; ui.ready = false; location.hash = page; return; }
  const b = e.target.closest("button");
  if (!b) return;
  const d = b.dataset;
  if (d.chart) { ui.chart = d.chart; drawHome(); $(`[data-chart="${d.chart}"]`).focus(); }
  else if (d.tab) { ui.tab = d.tab; ui.sel = null; drawList(); $(`[data-tab="${d.tab}"]`).focus(); }
  else if (d.mode) { ui.mode = d.mode; ui.sel = null; ui.loc = null; drawList(); }
  else if ("loc" in d) { ui.loc = d.loc === "" ? null : /^\d+$/.test(d.loc) ? Number(d.loc) : d.loc; ui.mode = "slice"; ui.sel = null; drawList(); }
  else if ("new" in d) openNew();
  else if ("close" in d) { ui.sel = null; history.replaceState(null, "", `#${ui.page}`); drawPanel(); grid.deselectAll(); }
  else if (d.view) { ui.view = d.view; drawPanel(); $(`[data-view="${d.view}"]`).focus(); }
  else if (d.act) { open(d.act); drawPanel(); const i = $("#panel form input"); if (i) { i.focus(); i.select(); } }
  else if ("release" in d) { const h = S.holds.find((x) => x.id === Number(ui.sel)), s = sliceOf(S, h.slice); s.hold -= h.qty; S.holds = S.holds.filter((x) => x !== h); record(role, "보류 해제", `위치 ${s.loc}`, s.p, h.qty, ""); ui.sel = null; finish(`${h.doc} 보류를 해제했습니다.`); }
  else if (d.count) {
    const c = S.counts.find((x) => `c${x.id}` === ui.sel), s = sliceOf(S, c.slice);
    if (d.count === "approve") { c.status = "approved"; c.approver = role; record(role, "실사 승인", `실사 ${c.id}`, c.p, c.counted, ""); finish("실사를 승인했습니다. 작업자가 확정하면 장부가 바뀝니다."); }
    if (d.count === "again") { c.status = "need"; delete c.by; record(role, "실사 취소", `실사 ${c.id}`, c.p, c.counted, ""); finish("실사를 취소했습니다. 새 전표 번호로 다시 등록하세요."); }
    if (d.count === "settle") { s.on = c.counted; s.hold -= c.short; s.count = false; c.status = "done"; record(role, "실사 확정", `실사 ${c.id}`, c.p, c.counted, docNo("CC")); S.serial.CC += 1; finish("장부를 실사 수량으로 맞췄습니다."); }
  } else if (d.dispose) {
    const l = lineOf(S, "out", Number(ui.sel.slice(1))), n = l.fail;
    l.fail = 0;
    if (d.dispose === "ok") l.pass += n; else { ["res", "al", "task", "pick"].forEach((k) => { l[k] -= n; }); const s = at(S, STAGING, l.p); s.alloc -= n; s.hold += n; }
    record(role, d.dispose === "ok" ? "정상 처분" : "파손 처분", l.no, l.p, n, docNo("CD"), "out", l.id); S.serial.CD += 1; ui.sel = null;
    finish(d.dispose === "ok" ? `${l.no} 불합격 ${n}개를 정상으로 처분했습니다.` : `${l.no} 불합격 ${n}개를 파손으로 처분했습니다. 그만큼 다시 예약해야 합니다.`);
  }
});
$("#main").addEventListener("input", (e) => {
  if (e.target.id === "q") { ui.q = e.target.value; grid.setGridOption("rowData", filtered()); $("#total").textContent = `${num(filtered().length)}건`; return; }
  if (!e.target.closest("[data-form]")) return;
  const { name, value } = e.target, side = sideOf(ui.page), l = lineOf(S, side, Number(ui.sel));
  ui.form[name] = name === "doc" || name === "date" ? value : toInt(value);
  const p = problem(side, l.id, ui.act, ui.form);
  $("#effect").innerHTML = p ? `<p class="mt-3 border-t border-base-300 pt-2.5 text-[13px] text-error">${p[1]}</p>` : effectHtml(side, l);
});
$("#main").addEventListener("submit", (e) => {
  e.preventDefault();
  const f = new FormData(e.target), d = e.target.dataset;
  const fail = (err, value) => { ui.err = err; ui.form = { ...(ui.form || {}), qty: value }; drawPanel(); const i = $('#panel [name="qty"]'); i.focus(); i.select(); };
  if ("form" in d) {
    const side = sideOf(ui.page), id = Number(ui.sel), key = ui.act, l = lineOf(S, side, id), p = problem(side, id, key, ui.form);
    if (p) { const typed = f.get("qty"); fail(p, typed); ui.form.qty = toInt(typed); return; }
    const total = ui.form.qty + (A[key].fail ? ui.form.fail : 0);
    execute(side, id, key, ui.form, role);
    finish(`${l.no} ${A[key].verb} ${num(total)}개를 처리했습니다.`);
  } else if ("holdform" in d) {
    const s = sliceOf(S, ui.sel), n = toInt(f.get("qty"));
    if (!(n > 0)) return fail(["QTY", "수량은 1 이상의 정수로 입력하세요."], f.get("qty"));
    if (n > free(s)) return fail(["FREE_QTY", "이 구획의 빈 수량이 부족합니다(보유 - 할당 - 보류)."], f.get("qty"));
    if (f.get("reason").trim() === "PICK_SHORTAGE") return fail(["RESERVED_REASON", "피킹 부족은 출고 화면에서 신고하세요."], f.get("qty"));
    s.hold += n; S.holds.push({ id: Math.max(0, ...S.holds.map((h) => h.id)) + 1, slice: s.id, qty: n, reason: f.get("reason").trim(), doc: f.get("doc").trim(), by: role }); S.serial.HD += 1;
    record(role, "보류", `위치 ${s.loc}`, s.p, n, f.get("doc").trim()); finish(`위치 ${s.loc}의 ${nm(s.p)} ${num(n)}개를 보류했습니다.`);
  } else if ("countform" in d) {
    const c = S.counts.find((x) => `c${x.id}` === ui.sel), s = sliceOf(S, c.slice), n = toInt(f.get("qty")), low = s.alloc + s.hold - c.short;
    if (!(n >= low && n <= s.on)) return fail(["COUNT_VARIANCE", `${num(low)}부터 ${num(s.on)}까지의 수량만 등록할 수 있습니다.`], f.get("qty"));
    Object.assign(c, { status: "registered", counted: n, book: s.on, by: role, ref: f.get("doc") }); S.serial.CNT += 1;
    record(role, "실사 등록", `실사 ${c.id}`, c.p, n, f.get("doc").trim()); finish("실사를 등록했습니다. 다른 관리자가 승인하면 확정할 수 있습니다.");
  }
});
$("#brand").innerHTML = `${icon("warehouse", "size-6")}<span>WMS</span>`;
$("#menu-button").innerHTML = icon("menu", "size-5");
$("#search-button").innerHTML = `${icon("search")}<span class="hidden sm:inline">검색</span><kbd class="kbd kbd-sm ml-auto hidden sm:inline-flex">Ctrl K</kbd>`;
$("#site").innerHTML = `<div class="flex items-center gap-3 rounded-box bg-base-200 px-3 py-2.5"><span class="grid size-8 place-items-center rounded-box bg-base-100">${icon("warehouse")}</span><span class="text-[13px] leading-tight"><span class="font-medium">창고 W1, 화주 A사</span><span class="mt-0.5 block text-xs text-muted">업무일 2026-12-15</span></span></div>`;
menuState();
route();
