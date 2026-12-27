# P09 engine connection settings. Everything here is server configuration: nothing comes from a
# request (E1). Secrets are read from the environment and never committed (DP-15).

# The inventory engine (A7 V2.6) lives in app/prj001 and shares this process's Active Record.
require Rails.root.join("..", "prj001", "lib", "business_engine").to_s

Rails.application.configure do
  # AUTH-04 (D14). legacy = the shared token above and the AccessPolicy lambda (unchanged). user = bearer token
  # verified by `verifier`, mapped to an ACTIVE wms_user, authorized by grants. Any other value stops the boot.
  config.x.wms.auth_mode = ENV.fetch("WMS_AUTH_MODE", "legacy")
  unless %w[legacy user].include?(config.x.wms.auth_mode)
    raise "WMS_AUTH_MODE must be legacy or user"
  end
  # Object answering verify(token). Not decided for production (out of scope); nil means every user-mode call is 503.
  config.x.wms.verifier = nil

  # P09-04 stage 2: development and demo login for the browser screens (docs/20-spec/PRJ-001-P09-04-DevLogin-Design.md).
  # Off unless WMS_DEV_LOGIN=1. Boot is refused in production, in legacy mode, or with a secret under 16 characters.
  config.x.wms.password_file = ENV["WMS_PASSWORD_FILE"].presence
  if config.x.wms.password_file
    raise "Password login requires user mode without demo login" unless config.x.wms.auth_mode == "user" && ENV["WMS_DEV_LOGIN"] != "1"
    raise "Missing password file" unless File.file?(config.x.wms.password_file)
  end
  config.x.wms.dev_login = ENV["WMS_DEV_LOGIN"] == "1"
  config.x.wms.dev_login_secret = ENV.fetch("WMS_DEV_LOGIN_SECRET", "")
  config.after_initialize do
    Wms::DevLogin.validate!(enabled: config.x.wms.dev_login, env: Rails.env, auth_mode: config.x.wms.auth_mode,
                            secret: config.x.wms.dev_login_secret)
    # ADR-DEV-026 replaced the demo business day of ADR-DEV-024 M1.
    Rails.logger.warn("[wms] WMS_BUSINESS_DAY is ignored: the earliest OPEN day is the business day (ADR-DEV-026)") if ENV["WMS_BUSINESS_DAY"].present?
  end

  # LLM-01 (ADR-DEV-025): LLM proposals. Off unless WMS_LLM_PROPOSE=1; any unsafe setting stops the boot. The proposals
  # of an earlier server run are void, so every boot gets its own instance id.
  config.x.wms.llm_propose = false
  config.x.wms.llm_instance_id = nil
  config.after_initialize do
    tokens = Wms::LlmPropose.boot(flag: ENV["WMS_LLM_PROPOSE"], tokens: ENV["WMS_LLM_TOKENS"], env: Rails.env,
                                  auth_mode: config.x.wms.auth_mode, dev_login: config.x.wms.dev_login,
                                  adapter: ActiveRecord::Base.connection_db_config.adapter)
    if tokens
      config.x.wms.verifier = Wms::DemoTokenVerifier.new(tokens)
      config.x.wms.llm_instance_id = SecureRandom.uuid
      config.x.wms.llm_propose = true
      # The debug level writes SQL with its values, which would put request keys and inputs in the log (A9).
      Rails.logger.level = [Rails.logger.level, Logger::INFO].max
    end
  end

  # AUTH-04 D17. External identity pairs [issuer, subject] that hold global account authority (ACCOUNT_ADMIN).
  # JSON array in the environment, never committed. Missing or malformed means no global operation is allowed.
  config.x.wms.account_admins = begin
    parsed = JSON.parse(ENV.fetch("WMS_ACCOUNT_ADMINS", "[]"))
    parsed.is_a?(Array) ? parsed : []
  rescue JSON::ParserError
    []
  end

  # Bearer token for /api. Empty means every API call is refused (fail closed).
  config.x.wms.api_token = ENV.fetch("WMS_API_TOKEN", "")

  # Warehouse:owner pairs this server may touch, e.g. "1:1,1:2". Empty means nothing is allowed.
  # Placeholder for the real role/evidence check, which is not connected yet (E1).
  config.x.wms.allowed_scopes = ENV.fetch("WMS_ALLOWED_SCOPES", "")

  # Server business day passed to the engine as business_day: (E1). The engine still checks that
  # the period is OPEN. Tests replace this with a fixed day because the lab data opens 2026-12-15.
  config.x.wms.business_day_provider = -> { BusinessEngine::BusinessDays.current_day }
end
