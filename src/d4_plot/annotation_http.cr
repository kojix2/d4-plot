require "base64"
require "http/client"
require "./proxy_environment"
require "./windows_bundle"

module D4Plot
  module AnnotationHTTP
    alias Getter = Proc(URI, String, String)

    class Cancelled < Exception; end

    class Cancellation
      @signal = Channel(Nil).new

      def cancel : Nil
        @signal.close
      end

      def cancelled? : Bool
        @signal.closed?
      end

      def check! : Nil
        raise Cancelled.new if cancelled?
      end

      def watch(socket : TCPSocket, &)
        check!
        finished = Channel(Nil).new
        stopped = Channel(Nil).new
        spawn do
          select
          when @signal.receive?
            # Interrupt TCP reads without closing the SSL object from another fiber.
            socket.close
          when finished.receive?
          end
        ensure
          stopped.close
        end

        begin
          yield
        ensure
          finished.close
          stopped.receive?
        end
      end
    end

    alias RequestGetter = Proc(URI, String, Cancellation, String)

    private CONNECT_TIMEOUT    = 3.seconds
    private IO_TIMEOUT         = 10.seconds
    private MAX_RESPONSE_BYTES = 8 * 1024 * 1024

    def self.get(uri : URI, source : String) : String
      get(uri, source, Cancellation.new)
    end

    def self.get(uri : URI, source : String, cancellation : Cancellation) : String
      cancellation.check!
      host = uri.host || raise ArgumentError.new("Public annotation URL has no host")
      tls = uri.scheme == "https"
      port = uri.port || (tls ? 443 : 80)
      proxy = ProxyEnvironment.proxy_for(uri) if tls
      peer = (proxy.try(&.host) || host).lchop('[').rchop(']')

      Socket::Addrinfo.tcp(peer, proxy.try(&.port) || port, timeout: CONNECT_TIMEOUT) do |address|
        cancellation.check!
        socket = TCPSocket.new(address.family)
        begin
          cancellation.watch(socket) do
            # Return connection failures to Addrinfo so it can try the next address.
            error = socket.connect(address, timeout: CONNECT_TIMEOUT) { |ex| ex }
            cancellation.check!
            if error
              error
            else
              socket.read_timeout = IO_TIMEOUT
              socket.write_timeout = IO_TIMEOUT
              connect_proxy(socket, proxy, host, port) if proxy
              io = if tls
                     OpenSSL::SSL::Socket::Client.new(socket, context: WindowsBundle.annotation_tls_context,
                       sync_close: true, hostname: host.lchop('[').rchop(']').rchop('.'))
                   else
                     socket
                   end
              return read_response(io, uri, host, port, source, cancellation)
            end
          end
        ensure
          socket.close
        end
      end
      raise IO::Error.new("Could not connect to #{peer}")
    rescue ex
      cancellation.check!
      raise ex
    end

    private def self.connect_proxy(socket, proxy, host, port) : Nil
      authority = "#{host}:#{port}"
      headers = proxy.headers.dup
      headers["Host"] = authority
      if (username = proxy.username) && (password = proxy.password)
        headers["Proxy-Authorization"] = "Basic #{Base64.strict_encode("#{username}:#{password}")}"
      end
      HTTP::Request.new("CONNECT", authority, headers).to_io(socket)
      socket.flush
      response = HTTP::Client::Response.from_io(socket, ignore_body: true)
      raise IO::Error.new("HTTPS proxy returned HTTP #{response.status_code}") unless response.success?
    end

    private def self.read_response(io, uri, host, port, source, cancellation) : String
      client = HTTP::Client.new(io, host, port)
      headers = HTTP::Headers{"Host" => (uri.port ? "#{host}:#{port}" : host), "Connection" => "close"}
      client.exec("GET", uri.request_target, headers) do |response|
        raise "#{source} API returned HTTP #{response.status_code}" unless response.success?
        buffer = IO::Memory.new
        chunk = Bytes.new(16 * 1024)
        while (count = response.body_io.read(chunk)) > 0
          cancellation.check!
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
