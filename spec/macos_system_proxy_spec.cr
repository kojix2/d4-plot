require "./spec_helper"
require "../src/d4_plot/macos_system_proxy"

{% if flag?(:darwin) %}
  @[Link(framework: "CoreFoundation")]
  private lib ProxySpecCoreFoundation
    fun CFDataCreate(allocator : Void*, bytes : UInt8*, length : LibC::Long) : Void*
    fun CFPropertyListCreateWithData(allocator : Void*, data : Void*, options : LibC::ULong, format : Void*, error : Void*) : Void*
    fun CFRelease(object : Void*)
  end

  private def with_proxy_settings(enabled : Int32, &)
    xml = <<-XML
      <?xml version="1.0" encoding="UTF-8"?>
      <plist version="1.0"><dict>
        <key>HTTPSEnable</key><integer>#{enabled}</integer>
        <key>HTTPSProxy</key><string>proxy.example</string>
        <key>HTTPSPort</key><integer>8080</integer>
        <key>ExceptionsList</key><array><string>*.example.test</string></array>
      </dict></plist>
      XML
    null = Pointer(Void).null
    data = ProxySpecCoreFoundation.CFDataCreate(null, xml.to_unsafe, xml.bytesize.to_i64)
    raise "Could not create proxy settings data" if data.null?
    begin
      settings = ProxySpecCoreFoundation.CFPropertyListCreateWithData(null, data, 0, null, null)
      raise "Could not parse proxy settings" if settings.null?
      begin
        yield settings
      ensure
        ProxySpecCoreFoundation.CFRelease(settings)
      end
    ensure
      ProxySpecCoreFoundation.CFRelease(data)
    end
  end

  describe D4Plot::MacOSSystemProxy do
    it "uses the manual HTTPS proxy and honors macOS proxy exceptions" do
      with_proxy_settings(1) do |settings|
        D4Plot::MacOSSystemProxy.resolve(URI.parse("https://api.genome.ucsc.edu"), settings)
          .should eq(D4Plot::MacOSSystemProxy::Endpoint.new("proxy.example", 8080))
        D4Plot::MacOSSystemProxy.resolve(URI.parse("https://internal.example.test"), settings).should be_nil
      end
    end

    it "does not use a disabled system proxy" do
      with_proxy_settings(0) do |settings|
        D4Plot::MacOSSystemProxy.resolve(URI.parse("https://api.genome.ucsc.edu"), settings).should be_nil
      end
    end
  end
{% end %}
