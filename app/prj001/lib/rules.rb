module BusinessEngine
  # Pure quantity rules. Callers provide facts from their locked transaction.
  module Rules
    CHECKS = {
      "PASS_LIMIT" => ->(used:,qty:,passed:) { used+qty <= passed },
      "CUSTODY" => ->(balance:,qty:) { balance >= qty },
      "FREE_QTY" => ->(on_hand:,allocated:,held:,qty:) { on_hand-allocated-held >= qty },
      "ORDER_LIMIT" => ->(issued:,cancelled:,open:,qty:,requested:) { issued+cancelled+open+qty <= requested },
      "AVAILABLE" => ->(available:,needed:) { available >= needed },
      "TASK_LIMIT" => ->(done:,limit:) { done <= limit }
    }.freeze
    def self.check!(name, **facts)
      raise Error, name unless CHECKS.fetch(name).call(**facts)
      true
    end
  end
end
