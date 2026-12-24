import { Controller } from "@hotwired/stimulus"

// Replaces the server-rendered <table> with an AG Grid Community grid (ADR-DEV-020). The table stays when the
// library is not loaded, and comes back when the grid is destroyed. connect() never creates a second grid for the
// same element (Turbo cache restore, reconnect), and disconnect() destroys the grid it made.
export default class extends Controller {
  static targets = ["grid", "table"]
  static values = { columns: Array, rows: Array }

  connect() {
    if (this.api || !window.agGrid) return

    this.gridTarget.replaceChildren()
    this.api = window.agGrid.createGrid(this.gridTarget, {
      theme: window.agGrid.themeQuartz.withParams({
        fontFamily: "inherit", fontSize: 13, spacing: 6, browserColorScheme: "inherit",
        accentColor: "var(--color-primary)", foregroundColor: "var(--color-base-content)",
        backgroundColor: "var(--color-base-100)", headerBackgroundColor: "var(--color-base-200)",
        borderColor: "var(--color-base-300)", headerHeight: 42, rowHeight: 44
      }),
      columnDefs: this.columnsValue.map((column) => this.columnDef(column)),
      rowData: this.rowsValue,
      defaultColDef: { sortable: true, filter: true, resizable: true, flex: 1, minWidth: 90 },
      domLayout: "autoHeight",
      suppressCellFocus: false
    })
    this.gridTarget.hidden = false
    this.tableTarget.hidden = true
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
