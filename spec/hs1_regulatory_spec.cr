require "./spec_helper"
require "file_utils"
require "../src/d4_plot/public_interval_fetcher"

private class Hs1IntervalFixtures
  REVERSE = <<-CHAIN
    chain 100 chr10 1000 + 100 200 chr10 1000 + 300 410 1
    50 5 15
    45

    chain 100 chr10 1000 + 220 250 chr11 1000 - 300 330 2
    30
    CHAIN

  FORWARD = <<-CHAIN
    chain 100 chr10 1000 + 300 410 chr10 1000 + 100 200 1
    50 15 5
    45

    chain 100 chr11 1000 + 670 700 chr10 1000 - 750 780 2
    30

    chain 10 chr10 1000 + 330 334 chr10 1000 + 700 704 3
    4
    CHAIN

  POSITIVE_RESPONSE = <<-JSON
    {"cCREregistry":[
      {"chrom":"chr10","chromStart":345,"chromEnd":367,"name":"GAP","cCRE_class":"Distal enhancer"},
      {"chrom":"chr10","chromStart":330,"chromEnd":334,"name":"AMBIGUOUS","cCRE_class":"Distal enhancer"},
      {"chrom":"chr10","chromStart":303,"chromEnd":307,"name":"P","cCRE_class":"Promoter","reserved":"255,0,0"},
      {"chrom":"chr10","chromStart":303,"chromEnd":307,"name":"P","cCRE_class":"Promoter","reserved":"255,0,0"}
    ]}
    JSON

  NEGATIVE_RESPONSE = <<-JSON
    {"cCREregistry":[
      {"chrom":"chr11","chromStart":672,"chromEnd":678,"name":"E","strand":"+","cCRE_class":"Distal enhancer","reserved":"255,205,0"}
    ]}
    JSON

  getter downloads = [] of String
  getter queries = [] of Tuple(String, String, String)

  def initialize(@reverse = REVERSE, @forward = FORWARD, @positive_response = POSITIVE_RESPONSE, @data_genome = "hg38"); end

  def get(uri : URI, _source : String) : String
    if uri.path.ends_with?(".chain.gz")
      name = File.basename(uri.path)
      @downloads << name
      chain = case name
              when "hs1ToHg38.over.chain.gz" then @reverse
              when "hg38ToHs1.over.chain.gz" then @forward
              else                                raise "Unknown chain: #{name}"
              end
      return String.build { |io| Compress::Gzip::Writer.open(io, &.print(chain)) }
    end

    params = uri.query_params
    params["genome"].should eq(@data_genome)
    params["track"].should eq("cCREregistry")
    @queries << {params["chrom"], params["start"], params["end"]}
    params["chrom"] == "chr10" ? @positive_response : NEGATIVE_RESPONSE
  end

  def fetch(region = D4Plot::Region.new("10", 101_u32, 250_u32), *, limit = 10,
            fetcher = D4Plot::PublicIntervalFetcher.new, source : D4Plot::PublicIntervalSource? = nil)
    source ||= D4Plot::PublicIntervalKind::Regulatory.source_for("hs1") || raise "Missing hs1 cCRE source"
    fetcher.fetch(source, region, limit, ->get(URI, String))
  end
end

describe D4Plot::AssemblyProjection do
  it "fetches only mapped hg38 windows and displays unique hs1 placements with their ENCODE colors" do
    fixture = Hs1IntervalFixtures.new
    track = fixture.fetch
    fixture.queries.should eq([{"chr10", "300", "410"}, {"chr11", "670", "700"}])
    track.title.should contain("ENCODE cCRE (UCSC) · hg38 → hs1")
    track.notice.should be_nil
    track.intervals.should eq([
      D4Plot::PublicInterval.new("10", 104_u32, 107_u32, "P", "Promoter", nil, 0xff0000, "Promoter"),
      D4Plot::PublicInterval.new("10", 243_u32, 248_u32, "E", "Distal enhancer", "-", 0xffcd00, "Distal enhancer"),
    ])
  end

  it "does not query hg38 when the view does not align" do
    fixture = Hs1IntervalFixtures.new
    track = fixture.fetch(D4Plot::Region.new("chr10", 201_u32, 220_u32))
    track.notice.should eq(D4Plot.t("annotation.no_source_alignment", genome: "hg38"))
    fixture.queries.should be_empty
    fixture.downloads.should eq(["hs1ToHg38.over.chain.gz"])
  end

  it "does not load the forward chain when an aligned view has no features" do
    fixture = Hs1IntervalFixtures.new(positive_response: %({"cCREregistry":[]}))
    track = fixture.fetch(D4Plot::Region.new("chr10", 101_u32, 150_u32))
    track.notice.should eq(D4Plot.t("annotation.no_overlap"))
    fixture.queries.should eq([{"chr10", "300", "350"}])
    fixture.downloads.should eq(["hs1ToHg38.over.chain.gz"])
  end

  it "does not display non-reciprocal placements" do
    forward = "chain 100 chr10 1000 + 300 350 chr10 1000 + 101 151 1\n50\n"
    fixture = Hs1IntervalFixtures.new(forward: forward)
    track = fixture.fetch(D4Plot::Region.new("chr10", 101_u32, 150_u32))
    track.intervals.should be_empty
    track.notice.should eq(D4Plot.t("annotation.no_overlap"))
  end

  it "distinguishes a wide or fragmented request from an empty alignment" do
    chain = "chain 100 chr10 100000 + 0 90 chr10 100000 + 0 40090 1\n" + "10 0 5000\n" * 8 + "10\n"
    fixture = Hs1IntervalFixtures.new(reverse: chain)
    fixture.fetch(D4Plot::Region.new("chr10", 1_u32, 90_u32)).notice.should eq(D4Plot.t("annotation.interval_zoom"))
    fixture.fetch(D4Plot::Region.new("chr10", 1_u32, 5_000_001_u32)).notice.should eq(D4Plot.t("annotation.interval_zoom"))
    fixture.queries.should be_empty
    fixture.downloads.size.should eq(1)
  end

  it "does not present a partially fetched track as complete" do
    fixture = Hs1IntervalFixtures.new(positive_response: %({"cCREregistry":[{}],"maxItemsLimit":true}))
    track = fixture.fetch
    track.intervals.should be_empty
    track.notice.should eq(D4Plot.t("annotation.too_many", limit: 10))
    limited = Hs1IntervalFixtures.new.fetch(limit: 1)
    limited.intervals.should be_empty
    limited.notice.should eq(D4Plot.t("annotation.too_many", limit: 1))
  end

  it "reuses valid chains between views and replaces a corrupt disk cache" do
    directory = File.tempname("d4-plot-hs1-chains")
    fixture = Hs1IntervalFixtures.new
    fetcher = D4Plot::PublicIntervalFetcher.new(directory)
    fixture.fetch(fetcher: fetcher).intervals.size.should eq(2)
    fixture.fetch(fetcher: fetcher).intervals.size.should eq(2)
    fixture.downloads.should eq(["hs1ToHg38.over.chain.gz", "hg38ToHs1.over.chain.gz"])

    paths = Dir.glob(File.join(directory, "*.chain.gz"))
    paths.size.should eq(2)
    paths.each { |path| File.write(path, "incomplete") }
    repaired = Hs1IntervalFixtures.new
    repaired.fetch(fetcher: D4Plot::PublicIntervalFetcher.new(directory)).intervals.size.should eq(2)
    repaired.downloads.should eq(fixture.downloads)

    reopened = Hs1IntervalFixtures.new
    reopened.fetch(fetcher: D4Plot::PublicIntervalFetcher.new(directory)).intervals.size.should eq(2)
    reopened.downloads.should be_empty
  ensure
    FileUtils.rm_rf(directory) if directory
  end

  it "keeps different assembly pairs separate even if their chain filenames match" do
    directory = File.tempname("d4-plot-distinct-chains")
    fetcher = D4Plot::PublicIntervalFetcher.new(directory)
    hs1 = Hs1IntervalFixtures.new
    region = D4Plot::Region.new("chr10", 101_u32, 150_u32)
    hs1.fetch(region, fetcher: fetcher).intervals.size.should eq(1)

    route = D4Plot::AssemblyProjectionRoute.new("viewer-test", "data-test",
      "https://test.example/hs1ToHg38.over.chain.gz", "https://test.example/hg38ToHs1.over.chain.gz")
    source = D4Plot::PublicIntervalSource.new(route, "cCREregistry", :ccre)
    other = Hs1IntervalFixtures.new(data_genome: "data-test",
      forward: "chain 100 chr10 1000 + 300 350 chr10 1000 + 101 151 1\n50\n")
    track = other.fetch(region, fetcher: fetcher, source: source)
    track.title.should contain("data-test → viewer-test")
    track.notice.should eq(D4Plot.t("annotation.no_overlap"))
    other.downloads.should eq(hs1.downloads)
    Dir.glob(File.join(directory, "*.chain.gz")).size.should eq(4)

    hs1.fetch(region, fetcher: fetcher).intervals.size.should eq(1)
    hs1.downloads.size.should eq(2)
  ensure
    FileUtils.rm_rf(directory) if directory
  end
end
