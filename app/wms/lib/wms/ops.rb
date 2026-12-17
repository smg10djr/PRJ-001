module Wms
  # D18/D19. Operations log and alarm channel, separate from AUTH_AUDIT. Business rejections and system faults land
  # here and never become DENIED rows. Only fixed codes, class names and ids are logged: no token, request body,
  # exception message or personal data. Each event is also published through ActiveSupport::Notifications
  # (wms.business_rejection, wms.system_fault, wms.alarm) so an operations hook or a test can subscribe.
  module Ops
    CODE = /\A[A-Z0-9_:]{1,60}\z/
    TOKEN = /\A[A-Za-z0-9_:.-]{1,80}\z/ # ids and class names: letters, digits and a few separators only

    def self.business_rejection(trace:, action:, code:)
      emit("wms.business_rejection", :info, trace: trace, action: safe(action), code: safe(code))
    end

    # BUSY exhausted, DB error, storage failure. Only the exception class is kept.
    def self.system_fault(trace:, action:, error:, attempts: nil)
      emit("wms.system_fault", :error, trace: trace, action: safe(action), error_class: error.class.name,
                                       busy: Busy.busy?(error), attempts: attempts)
    end

    def self.alarm(event, **fields)
      emit("wms.alarm", :error, { event: safe(event) }.merge(fields.transform_values { |v| v.is_a?(Integer) ? v : (TOKEN.match?(v.to_s) ? v.to_s : "UNKNOWN") }))
    end

    def self.safe(value) = CODE.match?(value.to_s) ? value.to_s : "UNKNOWN"

    # Reporting must never replace the failure being reported: a broken log device or subscriber is swallowed here
    # (the last resort is stderr), so the caller still raises its first refusal or fault (D19).
    def self.emit(name, level, payload)
      begin
        Rails.logger.public_send(level, "[wms][#{name}] #{payload.compact.map { |k, v| "#{k}=#{v}" }.join(' ')}")
      rescue StandardError => e
        last_resort(name, e)
      end
      begin
        ActiveSupport::Notifications.instrument(name, payload)
      rescue StandardError => e
        last_resort(name, e)
      end
      nil
    end

    def self.last_resort(name, error)
      warn "[wms][#{name}] report delivery failed: #{error.class}"
    rescue StandardError
      nil
    end
    private_class_method :last_resort
    private_class_method :emit
  end
end
