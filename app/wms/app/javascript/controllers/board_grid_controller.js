import { Controller } from "@hotwired/stimulus"

// UI-DESIGN-02: list of a list-and-panel screen (inbound, outbound). Replaces the server-rendered table with an AG Grid; a row opens the detail
// panel by visiting its path. Without the library the table and its links stay. The search filters the loaded rows.
export default class extends Controller {
  static targets = ["grid", "table", "query", "total"]

  connect() {
    if (this.api) return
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
      quickFilterText: this.queryTarget.value,
      rowSelection: { mode: "singleRow", checkboxes: false },
      onModelUpdated: ({ api }) => { this.totalTarget.textContent = `${api.getDisplayedRowCount()}건` },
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
    this.gridTarget.replaceChildren()
    this.gridTarget.hidden = true
    this.tableTarget.hidden = false
  }

  search() {
    this.api?.setGridOption("quickFilterText", this.queryTarget.value)
  }

  // Keeps the search text across the page visit.
  open(path) {
    const url = new URL(path, window.location.href)
    if (this.queryTarget.value) url.searchParams.set("q", this.queryTarget.value)
    window.Turbo.visit(url.pathname + url.search)
  }

  theme() {
    return window.agGrid.themeQuartz.withParams({
      fontFamily: "inherit", fontSize: 13, headerFontSize: 13, headerFontWeight: 500, spacing: 6, browserColorScheme: "inherit",
      accentColor: "var(--color-primary)", foregroundColor: "var(--color-base-content)", backgroundColor: "var(--color-base-100)",
      headerBackgroundColor: "var(--color-base-100)", headerTextColor: "var(--color-muted)", borderColor: "var(--color-base-200)",
      headerColumnResizeHandleColor: "transparent", rowHoverColor: "color-mix(in srgb, var(--color-base-200) 45%, var(--color-base-100))",
      selectedRowBackgroundColor: "color-mix(in srgb, var(--color-primary) 9%, var(--color-base-100))",
      rowHeight: 44, headerHeight: 42, wrapperBorder: false, wrapperBorderRadius: 0, cellHorizontalPadding: 14
    })
  }

  // The server names the columns. With the panel open (or on a narrow screen) the columns it marks "fold" are hidden:
  // the panel already shows them.
  columns(list, fold, wide) {
    return list.map(({ field, header, type, width, fold: folds, narrow, pinned }) => {
      const column = { field, headerName: header, width, hide: Boolean((folds && fold) || (narrow && !wide)) }
      if (pinned) Object.assign(column, { pinned: "left", cellClass: "font-medium" })
      if (type === "flex") Object.assign(column, { minWidth: 90, flex: 1 })
      if (type === "text") column.valueFormatter = ({ value }) => value || "-"
      if (type === "status") Object.assign(column, { getQuickFilterText: () => "", cellRenderer: ({ value, data }) => this.badge(value, data.tone) })
      if (type === "rate") Object.assign(column, { getQuickFilterText: () => "", cellRenderer: ({ value }) => this.progress(value) })
      if (type === "qty") {
        Object.assign(column, {
          type: "rightAligned",
          comparator: (a, b) => Number(a) - Number(b),
          getQuickFilterText: () => "",
          valueFormatter: ({ value }) => (Number(value) ? Number(value).toLocaleString("en-US", { maximumFractionDigits: 3 }) : "-"),
          cellClass: ({ value }) => `ag-right-aligned-cell ${Number(value) ? "" : "text-muted"}`
        })
      }
      return column
    })
  }

  badge(text, tone) {
    const badge = document.createElement("span")
    badge.className = `badge badge-soft badge-sm border-0 ${{ ok: "badge-success", info: "badge-info", warn: "badge-warning", bad: "badge-error" }[tone] || "badge-neutral"}`
    badge.textContent = text
    return badge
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
