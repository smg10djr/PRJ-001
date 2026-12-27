# GET form of a read screen: one labelled input per field. With an input error the fields point at the message
# (aria-describedby, aria-invalid) so a screen reader reads the reason with the field.
class QueryFormComponent < ApplicationComponent
  Field = Data.define(:name, :label, :value, :required, :hint, :checkbox, :options, :type, :lookup) # lookup: see LookupFieldComponent. options: [[label, value], ...] makes a select

  def initialize(action:, fields:, invalid: false)
    super()
    @action = action
    @fields = fields.map { |f| Field.new(name: f[:name], label: f[:label], value: f[:value], required: f.fetch(:required, false), hint: f[:hint], checkbox: f.fetch(:checkbox, false), options: f[:options], type: f.fetch(:type, "text"), lookup: f[:lookup]) }
    @invalid = invalid
  end

  attr_reader :action, :fields, :invalid

  def input_id(field) = "f_#{field.name}"
  def hint_id(field) = "h_#{field.name}"

  def describedby(field)
    ids = []
    ids << hint_id(field) if field.hint
    ids << ScreenStateComponent::DOM_ID if invalid
    ids.join(" ").presence
  end
end
