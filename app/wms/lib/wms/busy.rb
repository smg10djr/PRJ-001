module Wms
  # Recognises a SQLite BUSY failure. The engine re-raises database errors as its own error (for
  # example DB_ERROR inside a receipt line), so look through the cause chain.
  module Busy
    MAX_DEPTH = 6

    def self.busy?(error)
      depth = 0
      while error && depth < MAX_DEPTH
        return true if error.is_a?(SQLite3::BusyException)

        error = error.cause
        depth += 1
      end
      false
    end
  end
end
