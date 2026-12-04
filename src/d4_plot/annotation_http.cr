require "http/client"
require "./proxy_environment"

module D4Plot
  module AnnotationHTTP
    alias Getter = Proc(URI, String, String)

    private MAX_RESPONSE_BYTES = 8 * 1024 * 1024

    def self.get(uri : URI, source : String) : String
      client = HTTP::Client.new(uri)
      client.connect_timeout = 3.seconds
      client.read_timeout = 10.seconds
      if proxy = ProxyEnvironment.proxy_for(uri)
        client.proxy = proxy
        # http_proxy authenticates CONNECT, but also adds this header to the
        # tunneled request. Keep proxy credentials away from the origin.
        client.before_request { |request| request.headers.delete("Proxy-Authorization") }
      end
      client.exec("GET", uri.request_target) do |response|
        raise "#{source} API returned HTTP #{response.status_code}" unless response.success?
        buffer = IO::Memory.new
        chunk = Bytes.new(16 * 1024)
        while (count = response.body_io.read(chunk)) > 0
          raise "Public annotation response is too large" if buffer.size + count > MAX_RESPONSE_BYTES
          buffer.write(chunk[0, count])
        end
        buffer.to_s
      end
    ensure
      client.try(&.close)
    end
  end
end
