module Wms
  # 중복 키가 있는 JSON 을 거절하는 파서. JSON.parse 는 같은 키가 두 번 오면 뒤의 값을 조용히 쓰므로,
  # 사람이 본 값과 서버가 읽은 값이 달라질 수 있다 (ADR-DEV-025). 오류는 모두 JSON::ParserError 다.
  module StrictJson
    class UniqueHash < Hash
      def []=(key, value)
        raise JSON::ParserError, "duplicate key" if key?(key)

        super
      end
    end

    def self.parse(text)
      utf8 = text.dup.force_encoding(Encoding::UTF_8)
      raise JSON::ParserError, "encoding" unless utf8.valid_encoding?

      plain(JSON.parse(utf8, object_class: UniqueHash))
    end

    # 이후 코드가 일반 Hash 로 다루도록 되돌린다.
    def self.plain(value)
      case value
      when UniqueHash then value.each_with_object({}) { |(k, v), h| h[k] = plain(v) }
      when Array then value.map { |v| plain(v) }
      else value
      end
    end
    private_class_method :plain
  end
end
