module Wms
  # 업무별 검토값 모듈이 함께 쓰는 조회, 계산, 비교. extend 해서 쓴다.
  # 검토값은 발행 때 저장하고, 확정 때 엔진 트랜잭션 안에서 다시 계산해 전체를 비교한다.
  module PreviewSupport
    # 화면에 보일 변경 전후. 판정은 전체 비교(old == new)이며 여기서는 사람이 알아볼 항목을 고르고, 나머지가 다르면
    # "그 밖의 기준 값" 한 줄을 더한다. 옛 버전이 저장하지 않은 항목은 비교하지 않는다.
    # 모듈마다 head_values(머리의 항목), COMPARED(묶음별 항목), DERIVED(계산값, 따로 알리지 않음), target(대상 이름)을 정한다.
    def changes(old, new)
      return [] if old == new

      now = head_values(new)
      found = head_values(old).filter_map { |label, value| change(label, nil, value, now[label]) unless value == now[label] }
      rest = false
      self::COMPARED.each do |group, fields|
        old[group].zip(new[group]).each do |a, b|
          differ = a.keys.reject { |key| a[key] == b[key] }
          fields.each { |key, label| found << change(label, target(group, a), a[key], b[key]) if differ.include?(key) }
          rest ||= (differ - fields.keys - self::DERIVED.fetch(group)).any?
        end
      end
      found << change("그 밖의 기준 값", nil, nil, nil) if rest || found.empty?
      found
    end

    # 서버가 옳은지 판단할 수 없어 사람의 확인을 한 번 더 받을 사유 => 화면에 보일 내용. 비어 있으면 바로 확정할 수 있다.
    # 저장하지 않고 화면과 확정 직전에 계산한다. 업무별 사유는 각 모듈이 더한다.
    # no_unit: 원문에 단위가 없던 줄의 번호. 기준단위로 읽은 것이 맞는지 서버는 알 수 없다.
    # same_line: 모든 항목이 같은 줄의 번호 묶음. 메일의 같은 줄이 두 번 옮겨졌을 수 있다.
    def rechecks(input, _preview)
      lines = input["lines"]
      same = lines.each_index.group_by { |i| lines[i] }.values.select { |group| group.size > 1 }
      { no_unit: input[ProposalInput::NO_UNIT], same_line: same.map { |group| group.map(&:next) } }.compact_blank
    end

    # 원문 단위가 기준단위와 다르면 옳은 수량을 알 수 없어 거절한다 (환산표가 없다). "개"는 EA 의 우리말 표기로 본다.
    def check_units!(units, preview)
      arrivals = preview.fetch("arrivals", []).to_h { |a| [a["arrival_line_id"], a["unit"]] }
      preview["lines"].zip(units) do |line, unit|
        base = line["unit"] || arrivals[line["arrival_line_id"]]
        refuse!("UNIT_MISMATCH", line["line_no"]) unless unit.nil? || same_unit?(unit, base)
      end
    end

    private

    def same_unit?(unit, base) = [unit, base].map { |name| name.to_s.unicode_normalize(:nfkc).strip.upcase.sub(/\A개\z/, "EA") }.uniq.one?

    def change(label, target, before, after) = { label: label, target: target, before: before, after: after }

    def check_day!(day)
      status = Sql.value("SELECT status FROM be_period WHERE business_day=?", day)
      refuse!("PERIOD_MISSING") unless status
      refuse!("CLOSED") unless status == "OPEN"
    end

    def ids(lines, key) = lines.filter_map { |line| line[key] }.uniq
    def rows(text, ids, key) = Sql.all(text, ids).index_by { |row| row[key] }
    def products(ids) = rows("SELECT product_id, product_code, name, base_uom FROM product WHERE product_id IN (?)", ids, :product_id)

    # 도착행과 그 문서, 상품, LOT. 검수와 입고 확정의 근거다.
    def arrival_lines(ids)
      rows(<<~SQL, ids, :arrival_line_id)
        SELECT l.arrival_line_id, l.line_no, l.owner_id, l.inbound_line_id, l.arrived_base_qty, l.lot_id, t.lot_no,
               a.arrival_id, a.doc_no, a.warehouse_id, a.dock_location_id, l.actual_product_id AS product_id, p.product_code, p.name, p.base_uom
          FROM arrival_line l JOIN arrival a ON a.arrival_id=l.arrival_id
          LEFT JOIN product p ON p.product_id=l.actual_product_id LEFT JOIN lot t ON t.lot_id=l.lot_id
         WHERE l.arrival_line_id IN (?)
      SQL
    end

    # 검토값에 넣는 도착행의 공통 항목. 없는 도착행이면 번호만 남는다.
    def arrival_facts(id, row)
      row ||= {}
      { "arrival_line_id" => id, "doc_no" => row[:doc_no], "doc_line_no" => row[:line_no], "warehouse_id" => row[:warehouse_id], "owner_id" => row[:owner_id],
        "product_id" => row[:product_id], "product_code" => row[:product_code], "product_name" => row[:name], "unit" => row[:base_uom],
        "lot_id" => row[:lot_id], "lot_no" => row[:lot_no] }
    end

    def sum(lines, key) = lines.sum(BigDecimal(0)) { |line| line[key].to_d }
    def decimal(value) = BigDecimal((value || 0).to_s)
    def refuse!(code, no = nil) = raise(ProposalError.new(code, line_no: no))
  end
end
