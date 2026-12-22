require "json"
require "net/http"
require "uri"
require "zlib"

module WmsMcp
  # GET requests to the WMS server on this PC. The host is fixed and only the port is a setting, so a tool argument can
  # never choose where the token is sent. No proxy and no redirect.
  class Client
    HOST = "localhost".freeze # the same name as the browser address, so the links use the login session of the browser
    API = "/api/v1/mcp".freeze
    TOKEN = /\A[A-Za-z0-9_-]{16,200}\z/
    VIEW_PATH = %r{\A/ui/[a-z0-9_/-]+\z}

    # What went wrong, as a code for the model. The message never has a value of the request or the token.
    class Failure < StandardError
      attr_reader :params, :fault

      # fault: the server failed (5xx), so another input would not help.
      def initialize(code, params = nil, fault: false)
        super(code)
        @params = params
        @fault = fault
      end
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
    end

    # path: a fixed path of the tool table. query: validated tool arguments.
    def get(path, query = {})
      uri = URI::HTTP.build(host: HOST, port: @port, path: "#{API}/#{path}", query: query.empty? ? nil : URI.encode_www_form(query))
      with_links(read(request(uri)))
    end

    private

    def request(uri)
      http = Net::HTTP.new(uri.host, uri.port, nil)
      http.open_timeout = 5
      http.read_timeout = 20
      http.max_retries = 0 # Net::HTTP repeats a GET by itself, which could leave two refusal rows for one call
      http.request(Net::HTTP::Get.new(uri, "Authorization" => "Bearer #{@token}", "Accept" => "application/json"))
    rescue SystemCallError, SocketError, IOError, Timeout::Error, Net::ProtocolError, Net::HTTPBadResponse
      raise Failure, "WMS_UNREACHABLE"
    rescue Zlib::Error
      raise Failure, "WMS_BAD_RESPONSE"
    end

    def read(response)
      body = JSON.parse(response.body.to_s.dup.force_encoding(Encoding::UTF_8))
      raise Failure, "WMS_BAD_RESPONSE" unless body.is_a?(Hash)
      return body if response.is_a?(Net::HTTPOK)

      error = body["error"].is_a?(Hash) ? body["error"] : {}
      raise Failure.new(error["code"] || "WMS_BAD_RESPONSE", error["params"], fault: response.is_a?(Net::HTTPServerError))
    rescue JSON::ParserError, EncodingError
      raise Failure, "WMS_BAD_RESPONSE"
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
