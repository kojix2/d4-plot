require "./spec_helper"
require "file_utils"
require "../src/d4_plot/macos_bundle"

describe D4Plot::MacOSBundle do
  it "finds the same CA file for both executables in a relocated app bundle" do
    root = File.tempname("relocated D4 Plot")
    contents = File.join(root, "Moved D4 Plot.app", "Contents")
    ca_bundle = File.join(contents, "Resources", "cacert.pem")
    FileUtils.mkdir_p(File.dirname(ca_bundle))
    File.write(ca_bundle, "fixture")

    {"d4-plot", "d4-plot-server"}.each do |name|
      D4Plot::MacOSBundle.ca_file(File.join(contents, "MacOS", name)).should eq(ca_bundle)
    end
  ensure
    FileUtils.rm_rf(root) if root
  end

  it "leaves OpenSSL defaults alone outside a bundle or when its CA file is missing" do
    root = File.tempname("unbundled D4 Plot")
    FileUtils.mkdir_p(File.join(root, "Resources"))
    File.write(File.join(root, "Resources", "cacert.pem"), "unrelated file")

    D4Plot::MacOSBundle.ca_file(nil).should be_nil
    D4Plot::MacOSBundle.ca_file(File.join(root, "bin", "d4-plot")).should be_nil
    D4Plot::MacOSBundle.ca_file("d4-plot.app/Contents/MacOS/d4-plot").should be_nil
    D4Plot::MacOSBundle.ca_file(File.join(root, "d4-plot.app", "Contents", "MacOS", "d4-plot")).should be_nil
  ensure
    FileUtils.rm_rf(root) if root
  end
end
