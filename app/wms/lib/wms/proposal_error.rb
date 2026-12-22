module Wms
  # LLM 제안의 거절 (ADR-DEV-025). 메시지는 고정 코드다. BusinessEngine::Error 를 상속해야 게이트웨이와
  # ErrorMapper 가 데이터베이스 장애가 아닌 업무 응답으로 다룬다.
  class ProposalError < BusinessEngine::Error
    attr_reader :line_no

    def initialize(code, line_no: nil)
      @line_no = line_no
      super(code)
    end
  end
end
