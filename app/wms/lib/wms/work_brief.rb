module Wms
  module WorkBrief
    module_function

    def call(inbound:, outbound:, alerts:, **)
      inbound_steps = inbound.fetch(:stages)
      [
        next_step("반입", "/ui/inbound", inbound_steps.slice(:arrival, :inspection, :receipt)),
        next_step("적치", "/ui/putaway", inbound_steps.slice(:task, :execute)),
        next_step("출고", "/ui/outbound", outbound.fetch(:stages)),
        { name: "재고", view_path: alerts.empty? ? "/ui/stock" : "/ui/exceptions",
          advice: alerts.empty? ? "확인할 예외가 없습니다" : "#{alerts.first[:title]} · #{alerts.first[:text]}" }
      ]
    end

    def next_step(name, path, stages)
      step = stages.values.reverse.find { |row| row[:lines].positive? }
      { name: name, view_path: path, advice: step ? "#{step[:name]} 대기 #{step[:lines]}줄을 확인하세요" : "대기 중인 작업이 없습니다" }
    end
  end
end
