import { Controller } from "@hotwired/stimulus"

// UI-DESIGN-02: list of a list-and-panel screen (inbound, putaway, outbound, holds, exceptions, stock). Replaces the server-rendered table with an AG Grid; a row opens the detail
// panel by visiting its path. Without the library the table and its links stay. The search conditions are a GET form; the server filters the rows.
export default class extends Controller {
  static targets = ["grid", "table"]

  connect() {
    // A list with no rows renders no grid: there is nothing to replace.
    if (this.api || !this.hasGridTarget) return
    // A Turbo visit from another screen can connect before the library in the new <head> has loaded.
    if (!window.agGrid) {
      document.querySelector("script[src*=ag-grid]")?.addEventListener("load", () => { if (this.element.isConnected) this.connect() }, { once: true })
      return
    }

    const rows = JSON.parse(this.gridTarget.dataset.rows)
    if (!rows.length) return
    const selected = this.gridTarget.dataset.selected
    const wide = window.matchMedia("(min-width: 40rem)").matches
    this.gridTarget.hidden = false
    this.tableTarget.hidden = true
    this.api = window.agGrid.createGrid(this.gridTarget, {
      theme: this.theme(),
      columnDefs: this.columns(JSON.parse(this.gridTarget.dataset.columns), Boolean(selected) || !wide, wide),
      rowData: rows,
      getRowId: ({ data }) => String(data.id),
      defaultColDef: { sortable: true, resizable: true, suppressHeaderMenuButton: true },
      localeText: { noRowsToShow: "조건에 맞는 자료가 없습니다." },
      animateRows: false,
      rowSelection: { mode: "singleRow", checkboxes: false },
      onFirstDataRendered: ({ api }) => {
        const node = selected && api.getRowNode(selected)
        if (node) { node.setSelected(true); api.ensureNodeVisible(node) }
      },
      onRowClicked: ({ data }) => this.open(data.path),
      onCellKeyDown: ({ data, event }) => { if (event.key === "Enter") this.open(data.path) }
    })
  }

  disconnect() {
    this.api?.destroy()
    this.api = null
    if (!this.hasGridTarget) return
    this.gridTarget.replaceChildren()
    this.gridTarget.hidden = true
    this.tableTarget.hidden = false
  }

  open(path) {
    window.Turbo.visit(path)
  }

  theme() {
    const calm = document.body.classList.contains("look-calm") // UI-DESIGN-09
    return window.agGrid.themeQuartz.withParams({
      fontFamily: "inherit", fontSize: 13, headerFontSize: 13, headerFontWeight: 500, spacing: 6, browserColorScheme: "inherit",
      accentColor: "var(--color-primary)", foregroundColor: "var(--color-base-content)", backgroundColor: "var(--color-base-100)",
      headerBackgroundColor: "var(--color-base-100)", headerTextColor: "var(--color-muted)", borderColor: "var(--color-base-200)",
      headerColumnResizeHandleColor: "transparent", rowHoverColor: "color-mix(in srgb, var(--color-base-200) 45%, var(--color-base-100))",
      selectedRowBackgroundColor: "color-mix(in srgb, var(--color-primary) 9%, var(--color-base-100))",
      rowHeight: calm ? 52 : 44, headerHeight: 42, wrapperBorder: false, wrapperBorderRadius: 0, cellHorizontalPadding: calm ? 16 : 14
    })
  }

  // The server names the columns. With the panel open (or on a narrow screen) the columns it marks "fold" are hidden:
  // the panel already shows them.
  columns(list, fold, wide) {
    const calm = document.body.classList.contains("look-calm")
    return list.map(({ field, header, type, width, fold: folds, narrow, pinned, tones }) => {
      const column = { field, headerName: header, width, hide: Boolean((folds && fold) || (narrow && !wide)) }
      if (pinned) Object.assign(column, { pinned: "left", cellClass: "font-medium" })
      if (type === "flex") Object.assign(column, { minWidth: 90, flex: 1 })
      // UI-DESIGN-09: the bars take the free width, not the product names, so the numbers stay next to the names.
      if (calm && wide && type === "flex") column.cellRenderer = ({ value, data }) => this.product(value, data.code)
      if (calm && !fold && type === "flex" && list.some((c) => c.type === "mix")) Object.assign(column, { flex: undefined, width: 180 })
      if (calm && type === "mix") Object.assign(column, { flex: 1, minWidth: 72 })
      if (type === "zone") column.cellRenderer = ({ value }) => this.badge(value, tones[value])
      if (type === "text") column.valueFormatter = ({ value }) => value || "-"
      if (type === "status") Object.assign(column, { getQuickFilterText: () => "", cellRenderer: ({ value, data }) => (value ? this.badge(value, data.tone) : "") })
      if (type === "rate") Object.assign(column, { getQuickFilterText: () => "", cellRenderer: ({ value }) => this.progress(value) })
      if (type === "mix") Object.assign(column, { sortable: false, cellRenderer: ({ value }) => this.mix(value) })
      if (type === "avail") {
        Object.assign(column, {
          type: "rightAligned",
          comparator: (a, b) => Number(a) - Number(b),
          valueFormatter: ({ value }) => Number(value).toLocaleString("en-US", { maximumFractionDigits: 3 }),
          cellClass: ({ value }) => `ag-right-aligned-cell font-semibold ${Number(value) > 0 ? "" : "text-error"}`
        })
      }
      // A quantity that may be unknown: 0 is a value, only a missing one is "-".
      if (type === "count") {
        Object.assign(column, {
          type: "rightAligned",
          comparator: (a, b) => Number(a ?? -1) - Number(b ?? -1),
          valueFormatter: ({ value }) => (value == null ? "-" : Number(value).toLocaleString("en-US", { maximumFractionDigits: 3 })),
          cellClass: ({ value }) => `ag-right-aligned-cell ${value == null ? "text-muted" : ""}`
        })
      }
      if (type === "qty") {
        Object.assign(column, {
          type: "rightAligned",
          comparator: (a, b) => Number(a) - Number(b),
          valueFormatter: ({ value }) => (Number(value) ? Number(value).toLocaleString("en-US", { maximumFractionDigits: 3 }) : "-"),
          cellClass: ({ value }) => `ag-right-aligned-cell ${Number(value) ? "" : "text-muted"}`
        })
      }
      return column
    })
  }

  badge(text, tone) {
    const badge = document.createElement("span")
    badge.className = `badge badge-soft badge-sm border-0 ${{ ok: "badge-success", info: "badge-info", warn: "badge-warning", bad: "badge-error", staging: "badge-staging" }[tone] || "badge-neutral"}`
    badge.textContent = text
    return badge
  }

  // There are no product pictures: a tile with the first letter, coloured by the product code.
  product(name, code) {
    const box = document.createElement("div")
    box.className = "flex h-full items-center gap-2.5"
    const tile = document.createElement("span")
    tile.className = "product-tile"
    tile.dataset.tile = [...String(code)].reduce((sum, letter) => sum * 31 + letter.codePointAt(0), 7) % 6
    tile.setAttribute("aria-hidden", "true")
    tile.textContent = [...String(name)][0]
    const text = document.createElement("span")
    text.className = "truncate font-medium"
    text.textContent = name
    box.append(tile, text)
    return box
  }

  // Share of free, allocated and held, in that order. The numbers are in the columns next to it.
  mix(parts) {
    const box = document.createElement("div")
    box.className = "flex h-full items-center gap-0.5"
    const total = parts.reduce((sum, part) => sum + Number(part), 0)
    parts.forEach((part, i) => {
      if (Number(part) <= 0) return
      const bar = document.createElement("i")
      bar.className = `h-2 rounded-[2px] ${["bg-chart-free", "bg-chart-alloc", "bg-chart-hold"][i]}`
      bar.style.width = `${(Number(part) * 100) / total}%`
      box.append(bar)
    })
    return box
  }

  progress(value) {
    const box = document.createElement("div")
    box.className = "flex h-full items-center gap-2"
    const bar = document.createElement("progress")
    bar.className = "progress progress-primary h-1.5 w-16"
    bar.max = 100
    bar.value = value
    bar.setAttribute("aria-label", `진행 ${value}%`)
    const text = document.createElement("span")
    text.className = "text-xs text-muted"
    text.textContent = `${value}%`
    box.append(bar, text)
    return box
  }
}
