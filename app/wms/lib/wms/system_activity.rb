module Wms
  # Development login must not mutate the business DB. Keep only the latest two bounded log segments.
  module SystemActivity
    LOCK = Mutex.new
    LIMIT = 1_048_576
    module_function

    def path(kind)
      prefix = Rails.root.join("log/wms").to_s
      if Rails.env.test?
        prefix = Sql.conn.pool.db_config.database.to_s
        prefix = Rails.root.join("tmp", File.basename(prefix)).to_s if Sql.conn.adapter_name == "PostgreSQL"
      end
      "#{prefix}.#{kind}.jsonl"
    end

    def record(kind, uid, event)
      row = { time: Clock.now_ms, user_id: uid, event: event }
      LOCK.synchronize do
        file = path(kind)
        File.rename(file, "#{file}.1") if File.size?(file).to_i >= LIMIT
        File.open(file, "a:utf-8", 0600) { |out| out.puts(JSON.generate(row)) }
      end
    rescue SystemCallError, IOError => e
      Rails.logger.warn("[wms] activity unavailable #{e.class}")
    end

    def latest(kind)
      file = path(kind)
      lines = LOCK.synchronize do
        ["#{file}.1", file].flat_map { |name| File.exist?(name) ? File.readlines(name, encoding: "UTF-8") : [] }.last(1000)
      end
      lines.reverse.filter_map do |line|
        row = JSON.parse(line, symbolize_names: true)
        row if row.is_a?(Hash) && row[:time].is_a?(Integer) && row[:event].is_a?(String)
      rescue JSON::ParserError
        nil
      end
    end
  end
end
