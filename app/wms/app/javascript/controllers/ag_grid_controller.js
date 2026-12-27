import { Controller } from "@hotwired/stimulus"

// Replaces the server-rendered <table> with an AG Grid Community grid (ADR-DEV-020). The table stays when the
// library is not loaded, and comes back when the grid is destroyed. connect() never creates a second grid for the
// same element (Turbo cache restore, reconnect), and disconnect() destroys the grid it made.
export default class extends Controller {
  static targets = ["grid", "table", "query", "state", "reset", "count", "selection"]
  static values = { columns: Array, rows: Array, admin: Boolean, pick: Boolean }

  connect() {
    if (this.api || !window.agGrid) return

    this.gridTarget.replaceChildren()
    this.api = window.agGrid.createGrid(this.gridTarget, {
      theme: window.agGrid.themeQuartz.withParams({
        fontFamily: "inherit", fontSize: 13, spacing: 6, browserColorScheme: "inherit",
        accentColor: "var(--color-primary)", foregroundColor: "var(--color-base-content)",
        backgroundColor: "var(--color-base-100)", headerBackgroundColor: "var(--color-base-100)",
        headerTextColor: "var(--color-muted)", headerFontWeight: 500, headerColumnResizeHandleColor: "transparent",
        borderColor: "var(--color-base-200)", wrapperBorder: false, wrapperBorderRadius: 0, headerHeight: 42, rowHeight: 48
      }),
      columnDefs: this.columnsValue.map((column) => this.columnDef(column)),
      rowData: this.rowsValue,
      defaultColDef: { sortable: true, filter: true, resizable: true, flex: 1, minWidth: 90 },
      domLayout: "autoHeight",
      suppressCellFocus: false,
      ...(this.adminValue ? this.adminOptions() : {})
    })
    this.gridTarget.hidden = false
    this.tableTarget.hidden = true
    // A restored page keeps the search text and the pressed tab, so the new grid must apply them again.
    if (this.adminValue && (this.queryTarget.value || this.chosenState)) this.filter()
  }

  // Keep forms, CSRF tokens and links server-rendered. The fallback checkboxes are the
  // only controls submitted by the two independent transfer forms.
  adminOptions() {
    const table = this.tableTarget.querySelector("table")
    const headers = Array.from(table.querySelectorAll("th[data-field]"))
    const offset = this.pickValue ? 1 : 0
    const rowData = Array.from(table.tBodies[0].rows, (tr) => {
      const record = { tr }
      headers.forEach(({ dataset }, i) => { record[dataset.field] = tr.cells[i + offset].textContent.trim() })
      return record
    })
    const columnDefs = headers.map((th) => ({
      field: th.dataset.field, headerName: th.textContent, tooltipField: th.dataset.field,
      minWidth: ["time", "path", "subject", "role"].includes(th.dataset.field) ? 170 : ["position", "state"].includes(th.dataset.field) ? 90 : 105
    }))
    const actions = table.querySelector("th[data-actions]")
    if (actions) {
      columnDefs.push({
        headerName: actions.textContent, sortable: false, filter: false, flex: 0, width: Number(actions.dataset.actions),
        cellRenderer: ({ data }) => data.tr.cells[data.tr.cells.length - 1].firstElementChild.cloneNode(true)
      })
    }
    const options = {
      rowData, columnDefs,
      getRowClass: ({ data }) => data.tr.dataset.current === "true" ? "sys-current" : undefined,
      isExternalFilterPresent: () => Boolean(this.chosenState),
      doesExternalFilterPass: ({ data }) => data.state === this.chosenState,
      onFilterChanged: ({ api }) => {
        this.countTarget.textContent = api.getDisplayedRowCount() + "건"
        if (this.pickValue) api.deselectAll()
      },
      localeText: { noRowsToShow: "표시할 항목이 없습니다.", noMatchingRows: "검색 결과가 없습니다." },
      pagination: rowData.length > 20, paginationPageSize: 20, paginationPageSizeSelector: false
    }
    if (this.pickValue) {
      options.rowSelection = { mode: "multiRow", selectAll: "filtered", enableClickSelection: true, enableSelectionWithoutKeys: true }
      options.onSelectionChanged = ({ api }) => {
        const selected = new Set(api.getSelectedRows())
        rowData.forEach((row) => { row.tr.querySelector("input").checked = selected.has(row) })
        this.selectionTarget.textContent = "선택 " + selected.size + "건"
      }
    }
    return options
  }

  get chosenState() {
    return this.stateTargets.find((tab) => tab.getAttribute("aria-pressed") === "true")?.dataset.state || ""
  }

  choose({ currentTarget }) {
    this.press(currentTarget.dataset.state)
    this.filter()
  }

  press(state) {
    this.stateTargets.forEach((tab) => tab.setAttribute("aria-pressed", tab.dataset.state === state))
  }

  filter() {
    const query = this.queryTarget.value.trim()
    const chosen = this.chosenState
    if (this.hasResetTarget) this.resetTarget.hidden = !query && !chosen
    if (this.api) {
      this.api.setGridOption("quickFilterText", query)
      this.api.onFilterChanged()
      return
    }
    const table = this.tableTarget.querySelector("table")
    const state = table.querySelector("[data-field=state]")?.cellIndex
    let count = 0
    for (const row of table.tBodies[0].rows) {
      row.hidden = !row.textContent.toLowerCase().includes(query.toLowerCase()) ||
        Boolean(chosen && row.cells[state].textContent !== chosen)
      if (!row.hidden) count++
      else if (this.pickValue) row.querySelector("input").checked = false
    }
    this.countTarget.textContent = count + "건"
  }

  reset() {
    this.queryTarget.value = ""
    this.press("")
    this.api?.setFilterModel(null)
    this.filter()
  }

  disconnect() {
    if (this.api) {
      this.api.destroy()
      this.api = null
    }
    this.gridTarget.replaceChildren()
    this.gridTarget.hidden = true
    this.tableTarget.hidden = false
  }

  // Quantities arrive as strings like "12.500" (no float on the server); sort and filter them as numbers.
  columnDef(column) {
    const def = { field: column.field, headerName: column.headerName }
    if (column.numeric) {
      def.type = "rightAligned"
      def.comparator = (a, b) => parseFloat(a) - parseFloat(b)
      def.filter = "agNumberColumnFilter"
      def.filterValueGetter = (params) => parseFloat(params.data[column.field])
    }
    return def
  }
}
