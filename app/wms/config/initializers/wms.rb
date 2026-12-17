# P09 engine connection settings. Everything here is server configuration: nothing comes from a
# request (E1). Secrets are read from the environment and never committed (DP-15).

# The inventory engine (A7 V2.6) lives in app/prj001 and shares this process's Active Record.
require Rails.root.join("..", "prj001", "lib", "business_engine").to_s

Rails.application.configure do
  # Bearer token for /api. Empty means every API call is refused (fail closed).
  config.x.wms.api_token = ENV.fetch("WMS_API_TOKEN", "")

  # Warehouse:owner pairs this server may touch, e.g. "1:1,1:2". Empty means nothing is allowed.
  # Placeholder for the real role/evidence check, which is not connected yet (E1).
  config.x.wms.allowed_scopes = ENV.fetch("WMS_ALLOWED_SCOPES", "")

  # Server business day passed to the engine as business_day: (E1). The engine still checks that
  # the period is OPEN. Tests replace this with a fixed day because the lab data opens 2026-12-15.
  config.x.wms.business_day_provider = -> { Time.zone.today.iso8601 }
end
