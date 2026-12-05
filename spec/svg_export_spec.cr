require "./spec_helper"
require "file_utils"
require "xml"
require "../src/d4_plot/svg_export"

describe D4Plot::SvgExport do
  it "does not silently overwrite a file after adding the SVG extension" do
    File.tempfile("d4-plot-image", ".svg") do |file|
      file.close
      D4Plot::SvgExport.destination(file.path).should eq(file.path)
      chosen_path = file.path[0, file.path.size - 4]
      expect_raises(Exception, D4Plot.t("app.image_exists", name: File.basename(file.path))) do
        D4Plot::SvgExport.destination(chosen_path)
      end
      File.read(file.path).should be_empty
    end
  end

  it "saves the full plot, annotations, and XML-safe labels from a snapshot" do
    File.tempfile("d4-plot", ".svg") do |file|
      file.close
      region = D4Plot::Region.new("chr&1", 1_u32, 20_u32)
      first = D4Plot::TrackLayer.new(D4Plot::TrackSource.new("/tmp/sample2.d4", "A < B", {"chr&1" => 20_u32}, 1.0))
      second = D4Plot::TrackLayer.new(D4Plot::TrackSource.new("/tmp/sample10.d4", "C & D", {"chr&1" => 20_u32}, 1.0))
      first_view = D4Plot::SampledView.new(region, [{5_u32, 2.0}, {15_u32, 4.0}])
      first.view = first_view
      second.view = D4Plot::SampledView.new(region, [{5_u32, 6.0}, {15_u32, 8.0}])
      feature = D4Plot::AnnotationFeature.new("chr&1", 2_u32, 9_u32, "gene", "G<&>", "+")
      annotation_track = D4Plot::AnnotationTrack.features([feature])
      export = D4Plot::SvgExport.new(file.path, [] of String, region, [first, second], annotation_track,
        D4Plot::PlotSettings.new, 20_u32, 800, 220.0, false, first.source.key)

      first_view.points[0] = {5_u32, 99.0}
      export.write
      contents = File.read(file.path)
      document = XML.parse(contents)
      root = document.root || raise "SVG root is missing"
      root["width"].should eq("800")
      root["height"].should eq(D4Plot::StackGeometry.new(800.0, 220.0, 2).height(D4Plot::AnnotationRenderer::MAX_HEIGHT).to_s)
      contents.should contain("sample2.d4 / A &lt; B")
      contents.should contain("sample10.d4 / C &amp; D")
      contents.should contain("G&lt;&amp;&gt;")
      contents.should contain("chr&amp;1")
      contents.should contain("plot-112")
      contents.should contain("plot-332")
      contents.should contain("L82.000 180.741")
      contents.should contain(" | Auto Y (this track)")
    end
  end

  it "exports one legend label per visible repeat class across families" do
    File.tempfile("d4-plot-repeat-legend", ".svg") do |file|
      file.close
      region = D4Plot::Region.new("chr1", 10_u32, 100_u32)
      source = D4Plot::PublicIntervalKind::Repeats.source_for("hg38") || raise "Missing RepeatMasker source"
      repeats = D4Plot::PublicIntervalTrack.new(source, [
        D4Plot::PublicInterval.new("chr1", 5_u32, 20_u32, "AluY", "SINE / Alu", "+", 0x548482, "SINE"),
        D4Plot::PublicInterval.new("chr1", 22_u32, 30_u32, "MIR", "SINE / MIR", "-", 0x548482, "SINE"),
        D4Plot::PublicInterval.new("chr1", 120_u32, 140_u32, "L1", "LINE / L1", "+", 0x596f94, "LINE"),
      ])
      D4Plot::SvgExport.new(file.path, [] of String, region, [] of D4Plot::TrackLayer, nil,
        D4Plot::PlotSettings.new, 200_u32, 800, 220.0, false, nil, intervals: [repeats]).write
      document = XML.parse(File.read(file.path))
      labels = document.xpath_nodes("//*[local-name()='text']").map(&.content)
      labels.count("SINE").should eq(1)
      labels.should_not contain("LINE")
    end
  end

  it "identifies projected hs1 cCREs in the SVG and retains the ENCODE legend" do
    File.tempfile("d4-plot-hs1-ccres", ".svg") do |file|
      file.close
      region = D4Plot::Region.new("chr1", 1_u32, 100_u32)
      feature = D4Plot::PublicInterval.new("chr1", 20_u32, 30_u32, "P", "Promoter", nil, 0xff0000, "Promoter")
      source = D4Plot::PublicIntervalKind::Regulatory.source_for("hs1") || raise "Missing hs1 cCRE source"
      track = D4Plot::PublicIntervalTrack.new(source, [feature])
      D4Plot::SvgExport.new(file.path, [] of String, region, [] of D4Plot::TrackLayer, nil,
        D4Plot::PlotSettings.new, 100_u32, 800, 220.0, false, nil, intervals: [track]).write
      labels = XML.parse(File.read(file.path)).xpath_nodes("//*[local-name()='text']").map(&.content)
      labels.should contain("Regulatory elements · ENCODE cCRE (UCSC) · hg38 → hs1")
      labels.should contain("Promoter")
    end
  end

  it "exports public genes and local annotations in separate labelled rows" do
    File.tempfile("d4-plot-two-annotations", ".svg") do |file|
      file.close
      region = D4Plot::Region.new("chr1", 1_u32, 100_u32)
      local = D4Plot::AnnotationTrack.features([D4Plot::AnnotationFeature.new("chr1", 20_u32, 30_u32, "gene", "LOCAL", "+")])
      gene = D4Plot::GeneModel.new("chr1", 10_u32, 50_u32, "PUBLIC", "+", [{10_u32, 15_u32}, {40_u32, 50_u32}])
      public_track = D4Plot::GeneTrack.new([gene])
      D4Plot::SvgExport.new(file.path, [] of String, region, [] of D4Plot::TrackLayer, local,
        D4Plot::PlotSettings.new, 100_u32, 800, 220.0, false, nil, public_track, "Public genes · hg38").write
      contents = File.read(file.path)
      contents.should contain("Public genes · hg38")
      contents.should contain("Local annotations")
      contents.should contain("PUBLIC")
      contents.should contain("LOCAL")
      contents.should contain("<path d=\"M")
      root = XML.parse(contents).root || raise "SVG has no root element"
      root["height"].should eq(D4Plot::StackGeometry.new(800.0, 220.0, 0).height(2 * D4Plot::AnnotationRenderer::MAX_HEIGHT).to_s)
    end
  end

  it "uses round decimal Y-axis labels within fixed limits on every track" do
    File.tempfile("d4-plot-y-axis", ".svg") do |file|
      file.close
      chromosomes = {"chr" => 20_u32}
      region = D4Plot::Region.new("chr", 1_u32, 20_u32)
      tracks = [900.0, 2100.0].map_with_index do |value, index|
        layer = D4Plot::TrackLayer.new(D4Plot::TrackSource.new("/tmp/sample#{index}.d4", "signal", chromosomes, 1.0))
        layer.view = D4Plot::SampledView.new(region, [{10_u32, value}])
        layer
      end
      settings = D4Plot::PlotSettings.new
      settings.y_min = 123.0
      settings.y_max = 2378.0
      D4Plot::SvgExport.new(file.path, [] of String, region, tracks, nil,
        settings, 20_u32, 800, 220.0, true, nil).write

      document = XML.parse(File.read(file.path))
      axis_labels = document.xpath_nodes("//*[local-name()='text' and @x='72.000']").map(&.content)
      axis_labels.should eq(["500", "1,000", "1,500", "2,000"] * 2)
    end
  end

  it "keeps SVG geometry finite for extreme but finite scaled signals" do
    File.tempfile("d4-plot-extreme", ".svg") do |file|
      file.close
      region = D4Plot::Region.new("chr", 1_u32, 2_u32)
      layer = D4Plot::TrackLayer.new(D4Plot::TrackSource.new("/tmp/extreme.d4", "signal", {"chr" => 2_u32}, 1.0))
      view = D4Plot::SampledView.new(region, [{1_u32, -1.0e308}, {2_u32, 1.0e308}])
      layer.view = view
      D4Plot::SvgExport.new(file.path, [] of String, region, [layer], nil,
        D4Plot::PlotSettings.new, 2_u32, 800, 220.0, false, nil).write

      contents = File.read(file.path).downcase
      contents.should_not contain("nan")
      contents.should_not contain("inf")
      view.mean.finite?.should be_true
    end
  end

  it "exports the same exact endpoints and round interior X ticks in either unit mode" do
    File.tempfile("d4-plot-x-axis", ".svg") do |file|
      file.close
      region = D4Plot::Region.new("chr1", 1_003_421_u32, 1_081_286_u32)
      source = D4Plot::TrackSource.new("/tmp/sample.d4", "signal", {"chr1" => 2_000_000_u32}, 1.0)
      layer = D4Plot::TrackLayer.new(source)
      layer.view = D4Plot::SampledView.new(region, [{1_040_000_u32, 10.0}])
      settings = D4Plot::PlotSettings.new

      [false, true].each do |scaled|
        settings.x_axis_scaled_units = scaled
        D4Plot::SvgExport.new(file.path, [] of String, region, [layer], nil,
          settings, 2_000_000_u32, 900, 220.0, false, nil).write
        document = XML.parse(File.read(file.path))
        labels = document.xpath_nodes("//*[local-name()='text' and @text-anchor='middle']").map(&.content)
        expected = if scaled
                     ["1,003,421 bp", "1.02 Mb", "1.04 Mb", "1.06 Mb", "1,081,286 bp"]
                   else
                     ["1,003,421", "1,020,000", "1,040,000", "1,060,000", "1,081,286"]
                   end
        labels.should eq(expected)
      end
    end
  end

  it "refuses to overwrite an input file through a hard link" do
    File.tempfile("d4-plot-svg-source") do |file|
      file.puts("keep source")
      file.close
      destination = "#{file.path}.svg"
      begin
        File.link(file.path, destination)
        region = D4Plot::Region.new("chr1", 1_u32, 10_u32)
        export = D4Plot::SvgExport.new(destination, [file.path], region, [] of D4Plot::TrackLayer,
          nil, D4Plot::PlotSettings.new, 10_u32, 800, 220.0, false, nil)
        expect_raises(Exception, D4Plot.t("app.export_conflict")) { export.write }
        File.read(file.path).should eq("keep source\n")
      ensure
        File.delete(destination) if File.exists?(destination)
      end
    end
  end

  it "writes a snapshot after a source file has been removed" do
    File.tempfile("d4-plot-svg") do |file|
      destination = file.path
      file.close
      source = File.tempname("d4-plot-removed-source")
      begin
        File.write(source, "removed source")
        File.delete(source)
        region = D4Plot::Region.new("chr1", 1_u32, 10_u32)

        D4Plot::SvgExport.new(destination, [source], region, [] of D4Plot::TrackLayer,
          nil, D4Plot::PlotSettings.new, 10_u32, 800, 220.0, false, nil).write
        File.read(destination).should contain("<svg")
      ensure
        File.delete?(source)
      end
    end
  end

  it "publishes through a same-directory temporary file without leaving it behind" do
    directory = File.tempname("d4-plot-svg-atomic")
    Dir.mkdir(directory)
    begin
      destination = File.join(directory, "plot.svg")
      region = D4Plot::Region.new("chr1", 1_u32, 10_u32)
      export = D4Plot::SvgExport.new(destination, [] of String, region, [] of D4Plot::TrackLayer,
        nil, D4Plot::PlotSettings.new, 10_u32, 800, 220.0, false, nil)

      export.write

      Dir.children(directory).should eq(["plot.svg"])
      File.read(destination).should contain("<svg")
    ensure
      FileUtils.rm_rf(directory)
    end
  end

  it "removes its temporary file when publication fails" do
    directory = File.tempname("d4-plot-svg-atomic-failure")
    Dir.mkdir(directory)
    begin
      destination = File.join(directory, "occupied")
      Dir.mkdir(destination)
      region = D4Plot::Region.new("chr1", 1_u32, 10_u32)
      export = D4Plot::SvgExport.new(destination, [] of String, region, [] of D4Plot::TrackLayer,
        nil, D4Plot::PlotSettings.new, 10_u32, 800, 220.0, false, nil)

      expect_raises(File::Error) { export.write }
      Dir.children(directory).should eq(["occupied"])
    ensure
      FileUtils.rm_rf(directory)
    end
  end
end
