module Wms
  # The only code that calls the engine. It does not open a transaction (E2: the engine rejects an
  # outer one with OUTER_TRANSACTION) and it builds authorize and business_day itself (E1).
  # BUSY is retried a few times with the same input, hence the same request_key (E4). Business
  # rule failures are never retried.
  module EngineGateway
    MAX_ATTEMPTS = 3
    BACKOFF_SECONDS = 0.05

    def self.receipt_confirm(input)
      authorize = AccessPolicy.authorizer
      business_day = BusinessDay.current
      with_busy_retry do
        BusinessEngine::Executor.call("RECEIPT_CONFIRM", input, authorize: authorize, business_day: business_day)
      end
    end

    def self.with_busy_retry
      attempts = 0
      begin
        attempts += 1
        yield
      rescue StandardError => e
        raise unless Busy.busy?(e) && attempts < MAX_ATTEMPTS

        sleep(BACKOFF_SECONDS * attempts)
        retry
      end
    end
  end
end
