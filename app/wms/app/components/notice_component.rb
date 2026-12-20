# Example shared component (ADR-DEV-020: ViewComponent from the first shared screen). Shows one of three
# states: :empty (nothing to show), :info (normal), :error (reason code + message). The component only
# renders what it is given; data lookup and stock decisions stay in services and the engine.
class NoticeComponent < ApplicationComponent
  STATES = %i[empty info error].freeze

  def initialize(state:, message: nil, code: nil)
    raise ArgumentError, "unknown state: #{state.inspect}" unless STATES.include?(state)

    super()
    @state = state
    @message = message
    @code = code
  end

  attr_reader :state, :code

  def message
    @message.presence || (state == :empty ? "표시할 내용이 없습니다." : "")
  end

  def css_class
    { empty: "alert", info: "alert alert-info", error: "alert alert-error" }.fetch(state)
  end

  def role
    state == :error ? "alert" : "status"
  end
end
