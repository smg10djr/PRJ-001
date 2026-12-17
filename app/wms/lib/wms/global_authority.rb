module Wms
  # D17. Global account authority (ACCOUNT_ADMIN). It is NOT a stored role and never a grant row:
  # a user holds it only while (a) the server configuration lists the user's external identity pair
  # (issuer, subject) and (b) the matching wms_user row is ACTIVE right now. It covers account management only
  # (create/disable/enable, USER_ADMIN grants); it gives no business permission. Anything missing, malformed or
  # inactive means "not global" (fail closed). The request body, ordinary grants and BOOTSTRAP history play no part.
  #
  # Configuration: Rails.configuration.x.wms.account_admins, an Array of [issuer, subject] pairs, or an object
  # answering call with such an Array (a stand-in in tests). Production values come from the environment
  # (WMS_ACCOUNT_ADMINS, a JSON array) and are never committed.
  module GlobalAuthority
    module_function

    def configured_pairs
      raw = Rails.configuration.x.wms.account_admins
      raw = raw.call if raw.respond_to?(:call)
      return [] unless raw.is_a?(Array)

      raw.select { |p| p.is_a?(Array) && p.size == 2 && p.all? { |v| v.is_a?(String) && !v.strip.empty? } }
         .reject { |issuer, _| issuer == UserAdmin::RESERVED_ISSUER }.uniq
    rescue StandardError
      [] # a broken stand-in or setting is never authority
    end

    def configured?(issuer, subject) = configured_pairs.include?([issuer, subject])

    # The current ACTIVE user holding global authority, read from the database every time.
    def account_admin?(user_id)
      user = Grants.user(user_id)
      !!user && user[:status] == "ACTIVE" && configured?(user[:issuer], user[:subject])
    end

    # ACTIVE users that hold global authority right now (for the last-administrator guard and for operations).
    def active_admin_ids
      configured_pairs.filter_map do |issuer, subject|
        Sql.value("SELECT user_id FROM wms_user WHERE issuer=? AND subject=? AND status='ACTIVE'", issuer, subject)
      end
    end

    # Counts only, never identity values: how many configured pairs exist and how many resolve to an ACTIVE user.
    def status = { configured: configured_pairs.size, active: active_admin_ids.size }
  end
end
