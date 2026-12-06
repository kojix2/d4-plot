require "spec"
require "../src/d4_plot/windows_bundle"

{% if flag?(:win32) %}
  private def with_windows_bundle(&)
    previous = ENV["SSL_CERT_FILE"]?
    directory = File.tempname("D4 Plot ", nil)
    pem = File.join(directory, "cacert.pem")
    Dir.mkdir(directory)
    ENV.delete("SSL_CERT_FILE")
    yield File.join(directory, "d4-plot.exe"), pem
  ensure
    ENV["SSL_CERT_FILE"] = previous
    File.delete(pem) if pem && File.file?(pem)
    Dir.delete(directory) if directory && Dir.exists?(directory)
  end

  describe D4Plot::WindowsBundle do
    it "loads the bundled CA file beside the executable into OpenSSL" do
      with_windows_bundle do |executable, pem|
        File.write(pem, "invalid certificate data")
        expect_raises(OpenSSL::Error, /SSL_CTX_load_verify_locations/) do
          D4Plot::WindowsBundle.annotation_tls_context(executable)
        end
        ENV["SSL_CERT_FILE"]?.should be_nil
      end
    end

    it "preserves an explicit CA file" do
      with_windows_bundle do |executable, pem|
        File.write(pem, "invalid certificate data")
        ENV["SSL_CERT_FILE"] = "custom.pem"
        D4Plot::WindowsBundle.annotation_tls_context(executable).verify_mode.should eq(OpenSSL::SSL::VerifyMode::PEER)
        ENV["SSL_CERT_FILE"]?.should eq("custom.pem")
      end
    end

    it "keeps the system defaults when the CA file is absent" do
      with_windows_bundle do |executable, _|
        D4Plot::WindowsBundle.annotation_tls_context(executable).verify_mode.should eq(OpenSSL::SSL::VerifyMode::PEER)
        ENV["SSL_CERT_FILE"]?.should be_nil
      end
    end
  end
{% end %}
