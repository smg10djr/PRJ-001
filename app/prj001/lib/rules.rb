module BusinessEngine
  # 순수 수량 규칙. 호출자가 잠금을 잡은 트랜잭션에서 읽은 사실(facts)만 넘기며, 이 모듈은 DB를 읽지 않는다.
  module Rules
    # 규칙 이름 => 사실을 받아 true/false 를 돌려주는 람다 (수량은 BigDecimal 로 비교한다)
    # PASS_LIMIT: 검수 합격 한도 / CUSTODY: 보관 잔량 / FREE_QTY: 가용(보유-할당-보류) /
    # ORDER_LIMIT: 주문 요청량 한도 / AVAILABLE: 필요량 충족 / TASK_LIMIT: 작업 한도
    CHECKS = {
      "PASS_LIMIT" => ->(used:,qty:,passed:) { used+qty <= passed },
      "CUSTODY" => ->(balance:,qty:) { balance >= qty },
      "FREE_QTY" => ->(on_hand:,allocated:,held:,qty:) { on_hand-allocated-held >= qty },
      "ORDER_LIMIT" => ->(issued:,cancelled:,open:,qty:,requested:) { issued+cancelled+open+qty <= requested },
      "AVAILABLE" => ->(available:,needed:) { available >= needed },
      "TASK_LIMIT" => ->(done:,limit:) { done <= limit }
    }.freeze
    # 규칙을 검사하고 위반이면 규칙 이름을 사유 코드로 하여 Error 를 발생시킨다.
    def self.check!(name, **facts)
      raise Error, name unless CHECKS.fetch(name).call(**facts)
      true
    end
  end
end
