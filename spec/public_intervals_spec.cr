require "./spec_helper"
require "../src/d4_plot/public_intervals"

private def fetch_intervals(kind : D4Plot::PublicIntervalKind, body : String, limit = 10)
  region = D4Plot::Region.new("10", 101_u32, 200_u32)
  D4Plot::PublicIntervalTrack.fetch(kind, "hg38", region, limit, ->(uri : URI, _source : String) {
    uri.query_params["chrom"].should eq("chr10")
    uri.query_params["start"].should eq("100")
    uri.query_params["track"].should eq(kind.table)
    body
  })
end

describe D4Plot::PublicIntervalTrack do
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

  it "distinguishes an empty interval, a truncated result and a broken schema" do
    fetch_intervals(:repeats, %({"rmsk":[]})).notice.should eq(D4Plot.t("annotation.no_overlap"))
    fetch_intervals(:repeats, %({"rmsk":[{}],"maxItemsLimit":true})).notice.should eq(D4Plot.t("annotation.too_many", limit: 10))
    expect_raises(D4Plot::UCSC::ResponseError) { fetch_intervals(:repeats, %({"rmsk":[{"start":100,"end":200}]})) }
  end
end
