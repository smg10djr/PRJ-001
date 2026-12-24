# SCN-01: the scenarios of one part of the business, one row each: what it is for, its steps in order and the screen
# that runs it. A definition that differs from the approved one shows its reason code in place of the steps.
class ScenarioGroupComponent < ApplicationComponent
  # rows: [{ scenario:, path:, screen: { name:, path: } or nil }]
  def initialize(name:, rows:)
    super()
    @name = name
    @rows = rows
  end

  attr_reader :name, :rows
end
