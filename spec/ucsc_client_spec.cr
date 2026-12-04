require "spec"
require "../src/d4_plot/ucsc_client"

describe D4Plot::UCSC::Client do
  it "retrieves interval tracks without translating their fields" do
    get = ->(uri : URI) {
      uri.scheme.should eq("https")
      uri.host.should eq("api.genome.ucsc.edu")
      uri.path.should eq("/getData/track")
      params = uri.query_params
      params["genome"].should eq("hg38")
      params["chrom"].should eq("chr10")
      params["start"].should eq("68155000")
      params["end"].should eq("68161000")
      params["maxItemsOutput"].should eq("1")
      case params["track"]
      when "cCREregistry"
        %({"cCREregistry":[{"chromStart":68158077,"chromEnd":68158405,"cCRE_class":"Proximal enhancer"}],"maxItemsLimit":true})
      when "rmsk"
        %({"rmsk":[{"genoStart":68155200,"genoEnd":68155230,"repClass":"SINE","repFamily":"Alu"}],"maxItemsLimit":false,"newMetadata":{"source":"UCSC"}})
      else
        raise "Unexpected UCSC track"
      end
    }
    client = D4Plot::UCSC::Client.new(get)
    ccre = client.fetch_track("hg38", "cCREregistry", "chr10", 68_155_000, 68_161_000, 1)
    ccre.entries.first["cCRE_class"].as_s.should eq("Proximal enhancer")
    ccre.truncated?.should be_true
    repeats = client.fetch_track("hg38", "rmsk", "chr10", 68_155_000, 68_161_000, 1)
    repeats.entries.first["repFamily"].as_s.should eq("Alu")
    repeats.truncated?.should be_false
  end

  it "reads positional rows by column name and keeps new fields" do
    body = %({"columnTypes":{"rmsk":[{"name":"repFamily"},{"name":"newField"},{"name":"genoStart"}]},"rmsk":[["Alu","extra",68155200]],"maxItemsLimit":"true"})
    client = D4Plot::UCSC::Client.new(->(_uri : URI) { body })
    data = client.fetch_track("hg38", "rmsk", "chr10", 68_155_000, 68_161_000, 10)
    data.entries.first["repFamily"].as_s.should eq("Alu")
    data.entries.first["genoStart"].as_i.should eq(68_155_200)
    data.entries.first["newField"].as_s.should eq("extra")
    data.truncated?.should be_true

    body = %({"columnTypes":{"rmsk":[{"name":"repFamily"},{"name":"genoStart"}]},"rmsk":[["Alu"]]})
    expect_raises(D4Plot::UCSC::ResponseError, "row width does not match") do
      client.fetch_track("hg38", "rmsk", "chr10", 0, 1, 10)
    end
  end

  it "treats an exact limit without a truncation flag as possibly incomplete" do
    body = %({"rmsk":[{"repFamily":"Alu"}]})
    client = D4Plot::UCSC::Client.new(->(_uri : URI) { body })
    client.fetch_track("hg38", "rmsk", "chr10", 0, 1, 1).truncated?.should be_true
    client.fetch_track("hg38", "rmsk", "chr10", 0, 1, 2).truncated?.should be_false
  end

  it "distinguishes an empty track from an API error or missing data" do
    body = %({"rmsk":[],"itemsReturned":0})
    client = D4Plot::UCSC::Client.new(->(_uri : URI) { body })
    result = client.fetch_track("hg38", "rmsk", "chr10", 0, 1, 10)
    result.entries.should be_empty
    result.truncated?.should be_false

    body = %({"track":"rmsk","itemsReturned":"0"})
    client.fetch_track("hg38", "rmsk", "chr10", 0, 1, 10).entries.should be_empty

    body = %({"error":"Unknown track"})
    expect_raises(D4Plot::UCSC::ResponseError, "Unknown track") do
      client.fetch_track("hg38", "rmsk", "chr10", 0, 1, 10)
    end
    body = %({"track":"differentTrack","differentTrack":[],"itemsReturned":0})
    expect_raises(D4Plot::UCSC::ResponseError, "UCSC response has no data array for rmsk") do
      client.fetch_track("hg38", "rmsk", "chr10", 0, 1, 10)
    end
  end
end
