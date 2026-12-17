module Wms
  # The business day the engine checks against its period table (E1). Always server-side.
  module BusinessDay
    def self.current
      Rails.configuration.x.wms.business_day_provider.call.to_s
    end
  end
end
