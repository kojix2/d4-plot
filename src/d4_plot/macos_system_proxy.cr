require "uri"

module D4Plot::MacOSSystemProxy
  record Endpoint, host : String, port : Int32

  def self.resolve(uri : URI) : Endpoint?
    {% if flag?(:darwin) %}
      settings = CFNetwork.CFNetworkCopySystemProxySettings
      return if settings.null?
      begin
        resolve(uri, settings)
      ensure
        CoreFoundation.CFRelease(settings)
      end
    {% end %}
  end

  {% if flag?(:darwin) %}
    @[Link(framework: "CoreFoundation")]
    lib CoreFoundation
      fun CFURLCreateWithBytes(allocator : Void*, bytes : UInt8*, length : LibC::Long, encoding : UInt32, base : Void*) : Void*
      fun CFArrayGetCount(array : Void*) : LibC::Long
      fun CFArrayGetValueAtIndex(array : Void*, index : LibC::Long) : Void*
      fun CFDictionaryGetValue(dictionary : Void*, key : Void*) : Void*
      fun CFEqual(left : Void*, right : Void*) : UInt8
      fun CFStringGetCString(string : Void*, buffer : UInt8*, size : LibC::Long, encoding : UInt32) : UInt8
      fun CFNumberGetValue(number : Void*, type : LibC::Long, value : Int32*) : UInt8
      fun CFRelease(object : Void*)
    end

    @[Link(framework: "CFNetwork")]
    lib CFNetwork
      fun CFNetworkCopySystemProxySettings : Void*
      fun CFNetworkCopyProxiesForURL(url : Void*, settings : Void*) : Void*
      $type_key = kCFProxyTypeKey : Void*
      $http_type = kCFProxyTypeHTTP : Void*
      $https_type = kCFProxyTypeHTTPS : Void*
      $host_key = kCFProxyHostNameKey : Void*
      $port_key = kCFProxyPortNumberKey : Void*
    end

    private UTF8   = 0x0800_0100_u32 # kCFStringEncodingUTF8
    private SINT32 =           3_i64 # kCFNumberSInt32Type

    # Let CFNetwork apply the system's proxy exceptions for the destination.
    # Only manual HTTP CONNECT proxies are supported, not PAC or SOCKS.
    def self.resolve(uri : URI, settings : Void*) : Endpoint?
      url = uri.to_s
      target = CoreFoundation.CFURLCreateWithBytes(Pointer(Void).null, url.to_unsafe, url.bytesize.to_i64, UTF8, Pointer(Void).null)
      return if target.null?
      begin
        proxies = CFNetwork.CFNetworkCopyProxiesForURL(target, settings)
        return if proxies.null?
        begin
          return if CoreFoundation.CFArrayGetCount(proxies) == 0
          endpoint(CoreFoundation.CFArrayGetValueAtIndex(proxies, 0_i64))
        ensure
          CoreFoundation.CFRelease(proxies)
        end
      ensure
        CoreFoundation.CFRelease(target)
      end
    end

    private def self.endpoint(proxy : Void*) : Endpoint?
      type = CoreFoundation.CFDictionaryGetValue(proxy, CFNetwork.type_key)
      return if type.null?
      return if CoreFoundation.CFEqual(type, CFNetwork.https_type) == 0 && CoreFoundation.CFEqual(type, CFNetwork.http_type) == 0

      host = CoreFoundation.CFDictionaryGetValue(proxy, CFNetwork.host_key)
      number = CoreFoundation.CFDictionaryGetValue(proxy, CFNetwork.port_key)
      return if host.null? || number.null?
      return if CoreFoundation.CFNumberGetValue(number, SINT32, out port) == 0 || !(1..65_535).includes?(port)
      buffer = Bytes.new(1024)
      return if CoreFoundation.CFStringGetCString(host, buffer.to_unsafe, buffer.size.to_i64, UTF8) == 0
      if name = String.new(buffer.to_unsafe).presence
        Endpoint.new(name, port)
      end
    end
  {% end %}
end
