module Wms
  # MST-01: 화면에서 위치를 번호 대신 위치코드로 부른다. 코드가 없는 위치는 번호로 부른다.
  # 목록과 상세에 나온 위치를 load 로 한 번에 읽어 두면 줄마다 읽지 않는다 (SQL-08).
  class PlaceNames
    KEYS = %i[location_id to_location_id].freeze
    # 위치코드, 없으면 번호인 SQL 식. 표시와 조회 조건 "위치"에 함께 쓴다. column 은 조회 모듈이 정한 열 이름이다.
    def self.sql(column) = "COALESCE((SELECT x.location_code FROM location x WHERE x.location_id=#{column}), CAST(#{column} AS TEXT))"

    def initialize = @codes = {}

    def load(*nodes)
      ids = nodes.flat_map { |node| ids_in(node) }.uniq - @codes.keys
      return self if ids.empty?

      codes = ids.each_slice(500).flat_map { |part| Sql.all("SELECT location_id, location_code FROM location WHERE location_id IN (#{(['?'] * part.size).join(',')})", *part) }
                 .to_h { |row| [row[:location_id], row[:location_code]] }
      ids.each { |id| @codes[id] = codes[id] || id.to_s }
      self
    end

    def code(id) = id && (@codes[id] || load({ location_id: id }).code(id))

    private

    def ids_in(node)
      case node
      when Array then node.flat_map { |child| ids_in(child) }
      when Hash then node.flat_map { |key, value| KEYS.include?(key) ? [value].compact : ids_in(value) }
      else []
      end
    end
  end
end
