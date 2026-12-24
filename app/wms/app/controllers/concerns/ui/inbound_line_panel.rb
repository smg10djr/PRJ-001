module Ui
  # UI-DESIGN-04: 예정 줄의 상세 패널은 반입·적치 화면이 같다(시안). 각 화면은 자기가 처리하지 않는 단계에 다른 화면 링크를 붙인다.
  module InboundLinePanel
    extend ActiveSupport::Concern

    private

    def panel_title = @detail[:doc_no]
    def panel_subtitle = [@detail[:vendor] || "공급처 미지정", "#{@detail[:type_name]} 반입", "예정 줄 #{@detail[:inbound_line_id]}"].join(" · ")
    def panel_facts = [["예정", @detail[:plan]], ["반입 확정", @detail[:confirmed]], ["적치", @detail[:stored]]]

    def line_steps
      d = @detail
      steps = [{ key: "revise", name: "예정", done: d[:plan], goal: d[:plan], full: true }, { key: "arrival", name: "도착", done: d[:arrived], goal: d[:plan] },
               { key: "inspection", name: "검수", done: d[:passed] + d[:failed], goal: d[:arrived], note: ("불합격 #{Wms::Qty.short(d[:failed])}" if d[:failed].positive?) },
               { key: "receipt", name: "반입 확정", done: d[:confirmed], goal: d[:passed] }]
      steps << { key: "custody_return", name: "반송", done: d[:returned], goal: d[:failed] } if d[:failed].positive? || @act == "custody_return"
      steps + [{ key: "task", name: "적치지시", done: d[:tasked], goal: d[:confirmed] }, { key: "execute", name: "적치", done: d[:stored], goal: d[:tasked] }]
    end
  end
end
