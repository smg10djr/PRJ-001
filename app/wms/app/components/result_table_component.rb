# Result list of a read screen. Always renders a real <table> (caption, scoped column headers, right-aligned
# numbers). With `grid: true` the table also carries the data for the ag-grid Stimulus controller, which replaces it
# with an AG Grid and puts it back when the grid is torn down; without JavaScript the table stays (progressive
# enhancement). Cell values come from the rows as given: the caller passes only fields that may be shown.
class ResultTableComponent < ApplicationComponent
  Column = Data.define(:key, :label, :numeric, :link) # link: key of the row that holds the path of the cell

  def initialize(caption:, columns:, rows:, grid: false)
    super()
    @caption = caption
    @columns = columns.map { |c| Column.new(key: c[:key], label: c[:label], numeric: c.fetch(:numeric, false), link: c[:link]) }
    @rows = rows
    @grid = grid
  end

  attr_reader :caption, :columns, :rows, :grid

  def cell(row, column)
    value = row[column.key]
    value.nil? ? "" : value.to_s
  end

  # The cell in the HTML table. The grid shows plain text only.
  def cell_content(row, column)
    path = column.link && row[column.link]
    path ? link_to(cell(row, column), path, class: "link link-primary") : cell(row, column)
  end

  def cell_class(column) = column.numeric ? "text-right tabular-nums" : nil

  # JSON for the grid controller: the same cells as the table, so both always show the same rows.
  def column_defs_json
    columns.map { |c| { field: c.key.to_s, headerName: c.label, numeric: c.numeric } }.to_json
  end

  def rows_json
    rows.map { |row| columns.to_h { |c| [c.key.to_s, cell(row, c)] } }.to_json
  end
end
