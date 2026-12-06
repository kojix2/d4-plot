require "openssl"

module D4Plot::WindowsBundle
  # Load the packaged roots in addition to OpenSSL's defaults and Windows' root
  # store. Resolve them beside the executable, independent of the working directory.
  # Load directly rather than changing the process environment, which may not
  # update the C runtime's copy used by OpenSSL on Windows.
  def self.annotation_tls_context(executable : String? = Process.executable_path) : OpenSSL::SSL::Context::Client
    context = OpenSSL::SSL::Context::Client.new
    {% if flag?(:win32) %}
      if ENV["SSL_CERT_FILE"]?.nil? && executable
        directory = Path.new(executable).parent
        if directory.absolute?
          path = (directory / "cacert.pem").to_s
          context.ca_certificates = path if File.file?(path)
        end
      end
    {% end %}
    context
  end
end
