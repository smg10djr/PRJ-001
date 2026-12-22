require "json"
require "net/http"
require "securerandom"
require "uri"
require "zlib"

module WmsMcp
  # Requests to the WMS server on this PC: GET for the reads, POST only to publish a proposal. The host is fixed and only the port is a setting, so a tool argument can
  # never choose where the token is sent. No proxy and no redirect.
  class Client
    HOST = "localhost".freeze # the same name as the browser address, so the links use the login session of the browser
    API = "/api/v1/mcp".freeze
    TOKEN = /\A[A-Za-z0-9_-]{16,200}\z/
    VIEW_PATH = %r{\A/ui/[a-z0-9_/-]+\z}

    # WMS refuses with these before it looks for the submission, so they do not tell whether an earlier call was stored.
    BEFORE_LOOKUP = %w[UNAUTHORIZED FORBIDDEN DENIED NOT_FOUND].freeze

    # What went wrong, as a code for the model. The message never has a value of the request or the token.
    class Failure < StandardError
      attr_reader :params, :line_no, :fault

      # fault: the server failed (5xx), so another input would not help.
      # unanswered: it is not known whether WMS did the work.
      def initialize(code, params = nil, line_no: nil, fault: false, unanswered: false)
        super(code)
        @params = params
        @line_no = line_no
        @fault = fault
        @unanswered = unanswered
      end

      def unanswered? = @unanswered || @fault || (BEFORE_LOOKUP.include?(message) && line_no.nil?)
    end

    def self.from_env(env)
      token = env["WMS_MCP_TOKEN"].to_s
      port = env.fetch("WMS_MCP_PORT", "3000")
      raise ArgumentError, "WMS_MCP_TOKEN is missing or is not a token made by wms:llm:token" unless TOKEN.match?(token)
      raise ArgumentError, "WMS_MCP_PORT must be a port number" unless /\A\d{1,5}\z/.match?(port) && port.to_i.between?(1, 65_535)

      new(token: token, port: port.to_i)
    end

    def initialize(token:, port:)
      @token = token
      @port = port
      @unanswered = {}
    end

    # path: a fixed path of the tool table. query: validated tool arguments.
    def get(path, query = {})
      with_links(read(request(Net::HTTP::Get, path, query: query.empty? ? nil : URI.encode_www_form(query))))
    end

    # Publishes one proposal. The submission id is made here, one per publication. When the answer was lost, the same
    # input sent again carries the same id, so WMS returns the stored proposal instead of making a second one.
    def publish(path, input)
      id = (@unanswered[input] ||= SecureRandom.uuid)
      answer = read(request(Net::HTTP::Post, path, body: JSON.generate(submission_id: id, input: input)))
      raise Failure.new("WMS_BAD_RESPONSE", unanswered: true) unless answer["proposal_id"]

      @unanswered.delete(input)
      with_links(answer)
    rescue Failure => e
      @unanswered.delete(input) unless e.unanswered?
      raise
    end

    private

    def request(verb, path, query: nil, body: nil)
      uri = URI::HTTP.build(host: HOST, port: @port, path: "#{API}/#{path}", query: query)
      message = verb.new(uri, "Authorization" => "Bearer #{@token}", "Accept" => "application/json")
      message["Content-Type"] = "application/json" if body
      message.body = body
      http = Net::HTTP.new(uri.host, uri.port, nil)
      http.open_timeout = 5
      http.read_timeout = 20
      http.max_retries = 0 # Net::HTTP repeats a GET by itself, which could leave two refusal rows for one call
      http.request(message)
    rescue SystemCallError, SocketError, IOError, Timeout::Error, Net::ProtocolError, Net::HTTPBadResponse
      raise Failure.new("WMS_UNREACHABLE", unanswered: true)
    rescue Zlib::Error
      raise Failure.new("WMS_BAD_RESPONSE", unanswered: true)
    end

    def read(response)
      body = JSON.parse(response.body.to_s.dup.force_encoding(Encoding::UTF_8))
      raise Failure.new("WMS_BAD_RESPONSE", unanswered: true) unless body.is_a?(Hash)
      return body if response.is_a?(Net::HTTPOK) || response.is_a?(Net::HTTPCreated)

      error = body["error"].is_a?(Hash) ? body["error"] : {}
      raise Failure.new(error["code"] || "WMS_BAD_RESPONSE", error["params"], line_no: error["line_no"],
                        fault: response.is_a?(Net::HTTPServerError), unanswered: error["code"].nil?)
    rescue JSON::ParserError, EncodingError
      raise Failure.new("WMS_BAD_RESPONSE", unanswered: true)
    end

    # view_path of the server becomes a full link; anything that is not a WMS screen path is dropped.
    def with_links(value)
      case value
      when Array then value.map { |item| with_links(item) }
      when Hash
        value.each_with_object({}) do |(key, item), out|
          next out[key] = with_links(item) unless key == "view_path"

          out["wms_url"] = "http://#{HOST}:#{@port}#{item}" if VIEW_PATH.match?(item.to_s)
        end
      else value
      end
    end
  end
end
