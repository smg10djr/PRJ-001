module Api
  module V1
    module Mcp
      # Common gate of the local MCP paths (ADR-DEV-025): only while proposals are on, only from this machine, only with
      # the MCP credential. A response is limited: every text has at most TEXT_MAX characters.
      class BaseController < Api::BaseController
        ROWS = 20
        TEXT_MAX = 120

        # Before the authentication: a closed feature looks like a path that does not exist.
        prepend_before_action :require_open!

        private

        def accepted_credential = "MCP"

        def require_open!
          render_error(404, "NOT_FOUND") unless Wms::LlmPropose.enabled? && Wms::DevLogin.loopback?(request.remote_addr)
        end

        def clip(value)
          case value
          when Hash then value.transform_values { |v| clip(v) }
          when Array then value.map { |v| clip(v) }
          when String then value.length > TEXT_MAX ? "#{value[0, TEXT_MAX - 1]}…" : value
          else value
          end
        end
      end
    end
  end
end
