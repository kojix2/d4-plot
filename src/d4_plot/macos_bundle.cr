module D4Plot::MacOSBundle
  # OpenSSL reads SSL_CERT_FILE when it creates a TLS context. Set the process
  # default before any clients are created, without replacing an explicit file.
  def self.configure_ca : Nil
    {% if flag?(:darwin) %}
      unless ENV.has_key?("SSL_CERT_FILE")
        if path = ca_file(Process.executable_path)
          ENV["SSL_CERT_FILE"] = path
        end
      end
    {% end %}
  end

  def self.ca_file(executable : String?) : String?
    return unless executable
    macos = Path.new(executable).parent
    contents = macos.parent
    return unless macos.absolute? && macos.basename == "MacOS" &&
                  contents.basename == "Contents" && contents.parent.extension == ".app"

    path = (contents / "Resources" / "cacert.pem").to_s
    path if File.file?(path)
  end
end
