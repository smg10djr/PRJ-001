module Wms
  module MonthClose
    module_function

    def call(user_id, last)
      db = Sql.conn
      raise BusinessEngine::Error, "STOCK_MISMATCH" unless BusinessEngine::QuantityClose.enabled?(db)
      raise BusinessEngine::Error, "OUTER_TRANSACTION" if db.transaction_open?

      ActiveRecord::Base.uncached do
        db.transaction do
          Sql.value("SELECT user_id FROM wms_user WHERE user_id=? FOR SHARE", user_id)
          Sql.all("SELECT grant_id FROM scope_grant WHERE user_id=? AND revoked_at IS NULL ORDER BY grant_id FOR SHARE", user_id)
          raise BusinessEngine::Error, "DENIED" unless Grants.every_pair?(user_id, "DAY_CLOSE")

          result = BusinessEngine::QuantityClose.new(db).month!(last)
          unless result == :verified
            Sql.insert("sys_event", actor_id: user_id, operation: "month_close", target: last.iso8601, occurred_at: Clock.now_ms)
          end
        end
      end
    end
  end
end
