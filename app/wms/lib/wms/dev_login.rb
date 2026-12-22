module Wms
  # P09-04 stage 2 (docs/20-spec/PRJ-001-P09-04-DevLogin-Design.md, L1~L5). Development and demo login for the
  # browser screens ONLY. It is not production authentication and its results are no evidence for AUTH-05.
  #
  # Who can log in: ACTIVE wms_user rows of the fixed issuer urn:wms:dev, with the server's shared dev secret.
  # Users of any other issuer cannot log in here. There is no auto sign-up. The session holds only user_id and two
  # server times; every request reads the user again, so a disabled user is stopped on the next request.
  module DevLogin
    ISSUER = "urn:wms:dev".freeze
    MIN_SECRET_LENGTH = 16
    IDLE_MS = 30 * 60 * 1000
    ABSOLUTE_MS = 8 * 60 * 60 * 1000
    SESSION_KEYS = %w[wms_uid wms_iat wms_seen].freeze

    class BootRefused < StandardError; end

    class << self
      def enabled? = Rails.configuration.x.wms.dev_login == true

      # Called after boot (config/initializers/wms.rb). A misconfiguration stops the server: dev login on in
      # production, on without user mode (legacy has no grants), or with a weak secret.
      def validate!(enabled:, env:, auth_mode:, secret:)
        return unless enabled

        raise BootRefused, "WMS_DEV_LOGIN must not be on in production" if env.to_s == "production"
        raise BootRefused, "WMS_DEV_LOGIN needs WMS_AUTH_MODE=user" unless auth_mode == "user"
        if secret.to_s.strip.length < MIN_SECRET_LENGTH
          raise BootRefused, "WMS_DEV_LOGIN_SECRET must be at least #{MIN_SECRET_LENGTH} characters"
        end
      end

      # The raw socket address, not the forwarded one: a header cannot make a remote request look local.
      def loopback?(remote_addr)
        IPAddr.new(remote_addr.to_s).loopback?
      rescue IPAddr::Error
        false
      end

      # Returns user_id, or nil for every failure (wrong secret, unknown user, other issuer, DISABLED).
      # Both checks always run so the answer does not tell which one failed.
      def authenticate(subject, secret)
        expected = Rails.configuration.x.wms.dev_login_secret.to_s
        same = ActiveSupport::SecurityUtils.secure_compare(Digest::SHA256.hexdigest(secret.to_s),
                                                           Digest::SHA256.hexdigest(expected))
        user = subject.is_a?(String) ? active_user(subject) : nil
        user && same ? user[:user_id] : nil
      end

      def start_session!(session, user_id, now_ms: Clock.now_ms)
        session["wms_uid"] = user_id
        session["wms_iat"] = now_ms
        session["wms_seen"] = now_ms
      end

      def end_session!(session) = SESSION_KEYS.each { |key| session.delete(key) }

      # The Principal of this browser session, or nil. Checks idle and absolute time, then reads the user again.
      def principal_for(session, request_id:, now_ms: Clock.now_ms)
        uid, iat, seen = session["wms_uid"], session["wms_iat"], session["wms_seen"]
        return nil unless [uid, iat, seen].all?(Integer)
        return nil if now_ms - seen > IDLE_MS || now_ms - iat > ABSOLUTE_MS

        user = Sql.one("SELECT user_id, subject, status FROM wms_user WHERE user_id=? AND issuer=?", uid, ISSUER)
        return nil unless user && user[:status] == "ACTIVE"

        session["wms_seen"] = now_ms
        Principal.new(user_id: user[:user_id], issuer: ISSUER, subject: user[:subject], channel: "UI",
                      request_id: request_id.to_s, credential: "SESSION")
      end

      private

      def active_user(subject)
        user = Sql.one("SELECT user_id, status FROM wms_user WHERE issuer=? AND subject=?", ISSUER, subject)
        user && user[:status] == "ACTIVE" ? user : nil
      end
    end
  end
end
