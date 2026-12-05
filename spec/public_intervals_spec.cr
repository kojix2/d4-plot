require "./spec_helper"
require "../src/d4_plot/public_interval_fetcher"

private def fetch_intervals(kind : D4Plot::PublicIntervalKind, body : String, limit = 10, *, genome = "hg38", track = kind.regulatory? ? "cCREregistry" : "rmsk")
  region = D4Plot::Region.new("10", 101_u32, 200_u32)
  source = kind.source_for(genome) || raise "Missing test annotation source"
  D4Plot::PublicIntervalFetcher.new.fetch(source, region, limit, ->(uri : URI, _source : String) {
    uri.query_params["genome"].should eq(genome)
    uri.query_params["chrom"].should eq("chr10")
    uri.query_params["start"].should eq("100")
    uri.query_params["track"].should eq(track)
    body
  })
end

describe D4Plot::PublicIntervalFetcher do
  it "maps UCSC BED boundaries and itemRgb into the local cCRE track" do
    track = fetch_intervals(:regulatory, %({"cCREregistry":[{"chromStart":"100","chromEnd":101,"cCRE_class":"Promoter","name":"E1","reserved":"255,0,0"}]}))
    item = track.intervals.first
    {item.chromosome, item.start1, item.end1, item.color, item.classification}.should eq({"10", 101_u32, 101_u32, 0xff0000, "Promoter"})
  end

  it "retains repeat class, family and strand" do
    track = fetch_intervals(:repeats, %({"rmsk":[{"genoStart":99,"genoEnd":125,"repClass":"SINE","repFamily":"Alu","repName":"AluY","strand":"-"}]}))
    item = track.intervals.first
    {item.start1, item.end1, item.name, item.classification, item.strand}.should eq({100_u32, 125_u32, "AluY", "SINE / Alu", "-"})
  end

  it "falls back to the default cCRE color for malformed RGB values" do
    ["255,0", "255,invalid,0", "255,invalid,0,0", "256,0,0"].each do |rgb|
      track = fetch_intervals(:regulatory, %({"cCREregistry":[{"chromStart":100,"chromEnd":101,"reserved":"#{rgb}"}]}))
      track.intervals.first.color.should eq(0x64748b)
    end
  end

  it "distinguishes hs1 projected cCRE provenance from native RepeatMasker" do
    ccre = D4Plot::PublicIntervalKind::Regulatory.source_for("hs1") || raise "Missing hs1 cCRE source"
    repeats = D4Plot::PublicIntervalKind::Repeats.source_for("hs1") || raise "Missing hs1 repeat source"
    {ccre.data_genome, ccre.genome, ccre.table}.should eq({"hg38", "hs1", "cCREregistry"})
    ccre.projected?.should be_true
    {repeats.data_genome, repeats.genome, repeats.table}.should eq({"hs1", "hs1", "t2tRepeatMasker"})
    repeats.projected?.should be_false
    D4Plot::PublicIntervalKind::Regulatory.source_for("hg19").should be_nil
  end

  it "displays only the aligned blocks of an hs1 repeat" do
    body = %({"t2tRepeatMasker":[{"chromStart":90,"chromEnd":180,"name":"L1MA7#LINE/L1","strand":"-","blockCount":5,"blockSizes":"15,20,-2,10,12,","blockStarts":"-1,15,-1,55,-1,"}]})
    track = fetch_intervals(:repeats, body, genome: "hs1", track: "t2tRepeatMasker")
    track.intervals.map { |item| {item.chromosome, item.start1, item.end1} }.should eq([
      {"10", 106_u32, 125_u32}, {"10", 146_u32, 155_u32},
    ])
    item = track.intervals.first
    {item.name, item.classification, item.legend_class, item.strand}.should eq({"L1MA7", "LINE / L1", "LINE", "-"})
  end

  it "treats a hit on an unaligned extension as empty" do
    body = %({"t2tRepeatMasker":[{"chromStart":20,"chromEnd":110,"name":"L1MA7#LINE/L1","blockCount":2,"blockSizes":"10,80","blockStarts":"0,-1"}]})
    track = fetch_intervals(:repeats, body, genome: "hs1", track: "t2tRepeatMasker")
    track.notice.should eq(D4Plot.t("annotation.no_overlap"))
  end

  it "distinguishes an empty interval, a truncated result and a broken schema" do
    fetch_intervals(:repeats, %({"rmsk":[]})).notice.should eq(D4Plot.t("annotation.no_overlap"))
    fetch_intervals(:repeats, %({"rmsk":[{}],"maxItemsLimit":true})).notice.should eq(D4Plot.t("annotation.too_many", limit: 10))
    expect_raises(D4Plot::UCSC::ResponseError) { fetch_intervals(:repeats, %({"rmsk":[{"start":100,"end":200}]})) }
  end
end
