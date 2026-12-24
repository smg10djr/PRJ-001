import { Controller } from "@hotwired/stimulus"

// UI-DESIGN-02: list of the inbound screen. Replaces the server-rendered table with an AG Grid; a row opens the detail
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
      columnDefs: this.columns(Boolean(selected) || !wide, wide),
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

  // With the panel open (or on a narrow screen) the columns the panel already shows are folded away.
  columns(fold, wide) {
    const quantity = (field, headerName, hide = false) => ({
      field, headerName, hide, width: 66, type: "rightAligned",
      comparator: (a, b) => Number(a) - Number(b),
      getQuickFilterText: () => "",
      valueFormatter: ({ value }) => (Number(value) ? Number(value).toLocaleString("en-US", { maximumFractionDigits: 3 }) : "-"),
      cellClass: ({ value }) => `ag-right-aligned-cell ${Number(value) ? "" : "text-muted"}`
    })
    return [
      { field: "doc", headerName: "예정 문서", width: 110, pinned: "left", cellClass: "font-medium" },
      { field: "vendor", headerName: "공급처", width: 96, hide: !wide, valueFormatter: ({ value }) => value || "-" },
      { field: "code", headerName: "상품 코드", width: 96, hide: fold },
      { field: "name", headerName: "상품", minWidth: 90, flex: 1 },
      { field: "status", headerName: "상태", width: 132, getQuickFilterText: () => "", cellRenderer: ({ value, data }) => this.badge(value, data.tone) },
      quantity("plan", "예정"), quantity("arrived", "도착", fold), quantity("passed", "합격", fold), quantity("failed", "불합격", fold),
      quantity("confirmed", "확정"), quantity("stored", "적치"),
      { field: "rate", headerName: "진행", width: 116, hide: fold, getQuickFilterText: () => "", cellRenderer: ({ value }) => this.progress(value) }
    ]
  }

  badge(text, tone) {
    const badge = document.createElement("span")
    badge.className = `badge badge-soft badge-sm border-0 ${{ ok: "badge-success", info: "badge-info" }[tone] || "badge-neutral"}`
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
