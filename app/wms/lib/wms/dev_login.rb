module Wms
  # Shared browser session lifecycle. The local demo secret and personal bcrypt
  # credentials are mutually exclusive. Both resolve existing active WMS accounts.
  module DevLogin
    ISSUER = "urn:wms:dev".freeze
    MIN_SECRET_LENGTH = 16
    IDLE_MS = 30 * 60 * 1000
    ABSOLUTE_MS = 8 * 60 * 60 * 1000
    SESSION_KEYS = %w[wms_uid wms_iat wms_seen wms_credential].freeze

    class BootRefused < StandardError; end

    def self.dummy_hash
      @dummy_hash ||= BCrypt::Password.create(SecureRandom.hex(24), cost: 12).to_s.freeze
    end

    class << self
      def personal? = Rails.configuration.x.wms.password_file.present?

      def passwords
        JSON.parse(File.read(Rails.configuration.x.wms.password_file, encoding: "UTF-8"))
      end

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
        if personal?
          return unless subject.is_a?(String) && secret.is_a?(String) && secret.bytesize.between?(1, 72)

          dummy = dummy_hash
          hash = passwords[subject]
          match = BCrypt::Password.new(hash || dummy).is_password?(secret)
          if hash && match
            yield Digest::SHA256.hexdigest(hash) if block_given?
            return active_user(subject)&.fetch(:user_id)
          end

          return nil
        end
        expected = Rails.configuration.x.wms.dev_login_secret.to_s
        same = ActiveSupport::SecurityUtils.secure_compare(Digest::SHA256.hexdigest(secret.to_s),
                                                           Digest::SHA256.hexdigest(expected))
        user = subject.is_a?(String) ? active_user(subject) : nil
        user && same ? user[:user_id] : nil
      end

      def start_session!(session, user_id, credential: nil, now_ms: Clock.now_ms)
        session["wms_credential"] = credential if credential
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

        if personal?
          hash = passwords[user[:subject]]
          return unless hash && session["wms_credential"] == Digest::SHA256.hexdigest(hash)
        elsif session["wms_credential"]
          return nil
        end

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
