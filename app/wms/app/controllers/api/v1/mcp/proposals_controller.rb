module Api
  module V1
    module Mcp
      # LLM-01, LLM-04 (ADR-DEV-025): publish and read a proposal. Only the MCP credential, only from this machine, and no
      # engine command: the work is registered when the proposer confirms it in the browser. One path per proposed command. The internal request key and the
      # stored input are never in a response.
      class ProposalsController < BaseController
        include StrictRequest

        FIELDS = %w[submission_id input].freeze

        # POST /api/v1/mcp/proposals/... : 201 for a new proposal, 200 for the same submission sent again
        def create_inbound = publish("INBOUND_REGISTER")
        def create_arrival = publish("ARRIVAL_REGISTER")
        def create_inspection = publish("INSPECTION_REGISTER")
        def create_receipt = publish("RECEIPT_CONFIRM")

        # GET /api/v1/mcp/proposals/:id
        def show = render(json: present(Wms::Proposals.find(principal, params[:id])))

        private

        def publish(action)
          body = parse_object
          reject_unknown!(body.keys, FIELDS)
          reject!("FIELDS") unless body.size == FIELDS.size && body["input"].is_a?(Hash)
          reject_unknown!(input_names(body["input"], Wms::ProposalInput.line_fields(action)), Wms::ProposalInput.fields(action))
          row, created = Wms::Proposals.publish(principal, action: action, submission_id: body["submission_id"], input: body["input"])
          render json: present(row), status: created ? :created : :ok
        end

        # StrictRequest reads with JSON.parse, where the last of two equal keys wins. Here two equal keys are refused.
        def parse_object
          body = Wms::StrictJson.parse(request.raw_post.to_s)
          reject!("BAD_JSON") unless body.is_a?(Hash)
          body
        rescue JSON::ParserError
          reject!("BAD_JSON")
        end

        def input_names(input, line_fields)
          lines = input["lines"].is_a?(Array) ? input["lines"].grep(Hash) : []
          input.keys + lines.flat_map { |line| line.keys - line_fields }.map { |name| "lines[].#{name}" }
        end

        def present(row)
          status, reason = Wms::Proposals.effective(row)
          clip(proposal_id: row[:proposal_id], status: status, reason: reason, action: row[:action_code],
            expires_at: Time.at(0, row[:expires_at], :millisecond).utc.iso8601(3),
            summary: summary(row), view_path: "/ui/proposals/#{row[:proposal_id]}")
        end

        # line_count is always the full number; a list has at most ROWS entries and
        # more_(name of the list) is there only when something was left out.
        def summary(row)
          full = Wms::ProposalKind.fetch(row[:action_code]).preview.summary(JSON.parse(row[:preview_json]))
          full.each_with_object({}) do |(name, value), out|
            out[name] = value.is_a?(Array) ? value.first(ROWS) : value
            out[:"more_#{name}"] = true if value.is_a?(Array) && value.size > ROWS
          end
        end
      end
    end
  end
end
