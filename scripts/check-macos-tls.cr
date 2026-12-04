require "http/client"
require "http/server"
require "../src/d4_plot/macos_bundle"

private HOST = "127.0.0.1"
private BODY = "macOS bundle TLS probe"

private def check_request(probe : String, port : Int32, work : String, *, success : Bool, ca_file : String? = nil) : Nil
  output = IO::Memory.new
  error = IO::Memory.new
  status = Process.run(probe, ["--connect", port.to_s],
    env: {"SSL_CERT_FILE" => ca_file, "SSL_CERT_DIR" => File.join(work, "empty-ca-dir")},
    output: output, error: error)
  if success
    return if status.success? && output.to_s == "#{BODY}\n"
  else
    return if !status.success? && error.to_s.includes?("certificate verify failed")
  end
  raise "Expected TLS #{success ? "success" : "certificate rejection"}, got exit #{status.exit_code}\n#{output}#{error}"
end

private def check_bundle(work : String) : Nil
  contents = File.join(work, "Relocated D4 Plot.app", "Contents")
  probe = File.join(contents, "MacOS", "tls-probe")
  context = OpenSSL::SSL::Context::Server.new
  context.certificate_chain = File.join(work, "server.pem")
  context.private_key = File.join(work, "server.key")
  server = HTTP::Server.new { |request| request.response.print(BODY) }
  port = server.bind_tls(HOST, context).port
  spawn { server.listen }

  check_request(probe, port, work, success: false)
  File.copy(File.join(work, "ca.pem"), File.join(contents, "Resources", "cacert.pem"))
  check_request(probe, port, work, success: true)
  check_request(probe, port, work, success: false, ca_file: File.join(work, "missing.pem"))
  puts "Packaged macOS TLS passed: absent CA rejected, bundled CA accepted, explicit override preserved."
ensure
  server.try(&.close)
end

if ARGV.first? == "--connect"
  D4Plot::MacOSBundle.configure_ca
  HTTP::Client.new(HOST, ARGV[1].to_i, tls: true) do |client|
    client.connect_timeout = 3.seconds
    client.read_timeout = 3.seconds
    response = client.get("/")
    raise "Unexpected HTTP status: #{response.status_code}" unless response.success?
    puts response.body
  end
else
  Log.setup(:none)
  check_bundle(ARGV[0])
end
