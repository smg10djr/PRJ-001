module Api
  module V1
    module Mcp
      # LLM-01 (ADR-DEV-025): publish and read a proposal. Only the MCP credential, only from this machine, and no engine
      # command: the arrival is registered when the proposer confirms it in the browser. The internal request key and the
      # stored input are never in a response.
      class ProposalsController < Api::BaseController
        include StrictRequest

        FIELDS = %w[submission_id input].freeze

        # Before the authentication: a closed feature looks like a path that does not exist.
        prepend_before_action :require_open!

        # POST /api/v1/mcp/proposals/arrivals : 201 for a new proposal, 200 for the same submission sent again
        def create_arrival
          body = parse_object
          reject_unknown!(body.keys, FIELDS)
          reject!("FIELDS") unless body.size == FIELDS.size && body["input"].is_a?(Hash)
          reject_unknown!(input_names(body["input"]), Wms::ArrivalInput::FIELDS)
          row, created = Wms::Proposals.publish(principal, submission_id: body["submission_id"], input: body["input"])
          render json: present(row), status: created ? :created : :ok
        end

        # GET /api/v1/mcp/proposals/:id
        def show = render(json: present(Wms::Proposals.find(principal, params[:id])))

        private

        def accepted_credential = "MCP"

        def require_open!
          render_error(404, "NOT_FOUND") unless Wms::LlmPropose.enabled? && Wms::DevLogin.loopback?(request.remote_addr)
        end

        # StrictRequest reads with JSON.parse, where the last of two equal keys wins. Here two equal keys are refused.
        def parse_object
          body = Wms::StrictJson.parse(request.raw_post.to_s)
          reject!("BAD_JSON") unless body.is_a?(Hash)
          body
        rescue JSON::ParserError
          reject!("BAD_JSON")
        end

        def input_names(input)
          lines = input["lines"].is_a?(Array) ? input["lines"].grep(Hash) : []
          input.keys + lines.flat_map { |line| line.keys - Wms::ArrivalInput::LINE_FIELDS }.map { |name| "lines[].#{name}" }
        end

        def present(row)
          status, reason = Wms::Proposals.effective(row)
          { proposal_id: row[:proposal_id], status: status, reason: reason, action: row[:action_code],
            expires_at: Time.at(0, row[:expires_at], :millisecond).utc.iso8601(3),
            summary: Wms::ArrivalPreview.summary(JSON.parse(row[:preview_json])), view_path: "/ui/proposals/#{row[:proposal_id]}" }
        end
      end
    end
  end
end
