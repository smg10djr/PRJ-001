# One message for the state of a read screen (empty result, bad input, refusal, fault, or "enter a query"). The text
# is fixed per state and per error code: no value of the request and no exception text is echoed.
class ScreenStateComponent < ApplicationComponent
  MESSAGES = {
    "FIELDS" => "창고와 화주를 입력하세요.",
    "ID" => "번호는 1 이상의 정수로 입력하세요.",
    "LIMIT" => "건수는 1에서 한도 사이의 정수로 입력하세요.",
    "STATUS" => "상태 값이 올바르지 않습니다.",
    "PURPOSE" => "목적 값이 올바르지 않습니다.",
    "KIND" => "종류 값이 올바르지 않습니다.",
    "DATE" => "날짜는 2026-12-18 형식으로 입력하세요.",
    "RANGE" => "기간은 시작이 끝보다 앞서야 하고 31일을 넘을 수 없습니다.",
    "UNKNOWN_PARAM" => "알 수 없는 조건이 있습니다."
  }.freeze
  DENIED = "이 창고·화주를 조회할 권한이 없습니다.".freeze
  FAULT = "처리 중 오류가 발생했습니다. 잠시 뒤 다시 시도하세요.".freeze
  INITIAL = "조건을 입력하고 조회하세요.".freeze
  EMPTY = "조건에 맞는 내용이 없습니다.".freeze
  DOM_ID = "screen-state".freeze

  def initialize(state:, error_code: nil, initial: INITIAL)
    super()
    @state = state.to_sym
    @error_code = error_code
    @initial = initial
  end

  attr_reader :state, :error_code

  # Nothing to say for a list: the table is the content.
  def render? = state != :list

  def notice_state = { initial: :info, empty: :empty }.fetch(state, :error)

  def code
    { invalid: error_code, denied: "DENIED" }[state]
  end

  def message
    case state
    when :initial then @initial
    when :empty then EMPTY
    when :denied then DENIED
    when :invalid then MESSAGES.fetch(error_code.to_s, "조건이 올바르지 않습니다.")
    else FAULT
    end
  end
end
