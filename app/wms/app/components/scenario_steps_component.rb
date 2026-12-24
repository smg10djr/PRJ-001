# SCN-01: the steps of one scenario in the order the engine runs them. Each step shows what it does, the values it
# receives with their origin, and the values it returns to the later steps.
class ScenarioStepsComponent < ApplicationComponent
  KINDS = { check: ["확인", "badge-info"], record: ["기록", "badge-neutral"], stock: ["수량 변경", "badge-warning"] }.freeze

  # shared: Action code => [{ name:, path: }] of the other scenarios that use the same Action.
  def initialize(steps:, shared: {})
    super()
    @steps = steps
    @shared = shared
  end

  attr_reader :steps, :shared

  def render? = steps.any?
  def kind_label(step) = KINDS.fetch(step.kind).first
  def kind_class(step) = KINDS.fetch(step.kind).last
end
