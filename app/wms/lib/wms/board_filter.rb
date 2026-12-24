module Wms
  # UI-DESIGN-05: 목록·상세 화면의 조회 조건. 열 이름은 조회 모듈이 정한 것만 쓰고 입력값은 바인드로만 넘긴다.
  # 문구 조건은 일부 일치이며 대소문자를 가리지 않는다. 입력의 % _ 는 글자 그대로 찾는다.
  module BoardFilter
    module_function

    # columns: 조건 이름 => 찾을 열 목록(일부 일치) 또는 열 이름 하나(같은 값). 돌려주는 값은 [" AND ...", binds].
    def where(filters, columns)
      binds = []
      sql = filters.filter_map do |name, value|
        target = columns[name]
        next unless target

        if target.is_a?(Array)
          pattern = "%#{value.downcase.gsub(/[!%_]/) { |c| "!#{c}" }}%"
          " AND (#{target.map { |column| "LOWER(#{column}) LIKE ? ESCAPE '!'" }.join(' OR ')})".tap { binds.concat([pattern] * target.size) }
        else
          " AND #{target} = ?".tap { binds << value }
        end
      end.join
      [sql, binds]
    end
  end
end
