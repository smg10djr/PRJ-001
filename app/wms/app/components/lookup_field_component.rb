# UI-LOOKUP-01: an input with a magnifier. Enter or the button opens the lookup window of the layout (lookup_controller.js); the row chosen there
# puts its name in the box and its number in the field that is sent. A text without a chosen row is not sent: the browser asks to choose.
# The number is in a text input with `hidden`, not type=hidden, so that the tabs keep and restore it with the name.
class LookupFieldComponent < ApplicationComponent
  # submit: choosing a row sends the form at once (a search box that stands alone).
  def initialize(id:, name:, label:, value:, url:, text: nil, required: false, placeholder: "코드나 명칭", css: "w-full", submit: false, describedby: nil, invalid: false)
    super()
    @id = id
    @name = name
    @label = label
    @value = value
    @url = url
    @text = text
    @required = required
    @placeholder = placeholder
    @css = css
    @submit = submit
    @describedby = describedby
    @invalid = invalid
  end

  attr_reader :id, :name, :label, :value, :url, :text, :required, :placeholder, :css, :submit, :describedby, :invalid
end
