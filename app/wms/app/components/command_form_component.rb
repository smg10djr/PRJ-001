# MVP S1 (ADR-DEV-024 M2): POST form of one engine command screen. A hidden request_key travels with the form (E3).
# With an error the message sits inside the form and every input points at it (aria-describedby, aria-invalid).
# The component only renders what it is given; the command runs in the controller through Wms::EngineGateway.
class CommandFormComponent < ApplicationComponent
  Field = Data.define(:name, :label, :value, :required, :hint, :options, :hidden, :lookup) do
    # options: [[label, value], ...] makes a select. lookup: { url:, text: } makes a LookupFieldComponent. The commands name every date "..._date".
    def type = name.end_with?("_date") ? "date" : "text"
  end

  def initialize(id:, title:, action:, request_key:, fields:, submit: "등록", error: nil, locked: false, compact: false, note: nil, danger: false)
    super()
    @id = id
    @title = title
    @action = action
    @request_key = request_key
    @fields = fields.map { |f| Field.new(name: f[:name], label: f[:label], value: f[:value], required: f.fetch(:required, true), hint: f[:hint], options: f[:options], hidden: f.fetch(:hidden, false), lookup: f[:lookup]) }
    @submit = submit
    @error = error # nil or { code:, message: }
    @locked = locked # true: the user has no grant for this command
    @compact = compact # true: the narrow form of a detail panel or dialog
    @note = note
    @danger = danger # true: the command takes something back or cancels it
  end

  attr_reader :id, :title, :action, :request_key, :fields, :submit, :error, :locked, :compact, :note, :danger

  def input_id(field) = "#{id}_#{field.name}"
  def hint_id(field) = "#{id}_#{field.name}_hint"
  def error_id = "#{id}_error"

  def describedby(field)
    ids = []
    ids << hint_id(field) if field.hint
    ids << error_id if error
    ids.join(" ").presence
  end
end
