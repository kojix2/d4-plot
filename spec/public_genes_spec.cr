require "./spec_helper"
require "../src/d4_plot/public_genes"
require "../src/d4_plot/reference"

private def await_genes(loader : D4Plot::PublicGeneLoader, id : Int32) : D4Plot::PublicGeneResult
  deadline = Time.instant + 3.seconds
  loop do
    if result = loader.poll
      return result if result.request.id == id
    end
    raise "Timed out waiting for public genes" if Time.instant >= deadline
    sleep 1.millisecond
  end
end

private def fetch_ucsc_genes(body : String, genome : String, chromosome : String, limit = 10)
  region = D4Plot::Region.new(chromosome, 1_u32, 100_001_u32)
  D4Plot::PublicGenes.fetch("ucsc", genome, chromosome, region, limit, ->(_uri : URI, _source : String) { body })
end

describe D4Plot::PublicGenes do
  it "keeps desktop choices aligned with IGV presets" do
    choices = D4Plot::PublicGenes::GENOME_CHOICES
    choices.map(&.[0]).to_a.uniq.size.should eq(choices.size)
    choices.map(&.[1]).to_a.uniq.size.should eq(choices.size)
    choices.each do |id, label, track|
      label.should start_with(id)
      D4Plot::PublicGenes.track_for(id).should eq(track)
      D4Plot::PresetRegistry.default.fetch(id).id.should eq(id)
    end
  end

  it "maps supported assemblies and conventional chromosome names" do
    {"hg38", "hg19", "mm39", "mm10"}.each { |genome| D4Plot::PublicGenes.track_for(genome).should eq("knownGene") }
    {"hs1", "rn7", "danRer11", "dm6", "ce11", "sacCer3"}.each { |genome| D4Plot::PublicGenes.track_for(genome).should eq("ncbiRefSeq") }
    D4Plot::UCSCAnnotations.chromosome("1").should eq("chr1")
    D4Plot::UCSCAnnotations.chromosome("MT").should eq("chrM")
    D4Plot::UCSCAnnotations.chromosome("chrX").should eq("chrX")
    D4Plot::UCSCAnnotations.chromosome("2L", "dm6").should eq("chr2L")
    D4Plot::UCSCAnnotations.chromosome("chr3R", "dm6").should eq("chr3R")
    D4Plot::UCSCAnnotations.chromosome("III", "ce11").should eq("chrIII")
    D4Plot::UCSCAnnotations.chromosome("chrXVI", "sacCer3").should eq("chrXVI")
    D4Plot::UCSCAnnotations.chromosome("2L", "hg38").should be_nil
    D4Plot::UCSCAnnotations.chromosome("XVI", "ce11").should be_nil
    D4Plot::UCSCAnnotations.chromosome("contig1").should be_nil
    region = D4Plot::Region.new("1", 11_u32, 20_u32)
    D4Plot::PublicGenes.ensembl_host("hg19").should eq("https://grch37.rest.ensembl.org")
    {"hg38", "mm39"}.each { |genome| D4Plot::PublicGenes.ensembl_host(genome).should eq("https://rest.ensembl.org") }
    {"hs1", "mm10", "rn7", "danRer11", "dm6", "ce11", "sacCer3"}.each { |genome| D4Plot::PublicGenes.ensembl_supported?(genome).should be_false }
    D4Plot::PublicGenes.ensembl_chromosome("chr1").should eq("1")
    D4Plot::PublicGenes.ensembl_chromosome("chrM").should eq("MT")
    D4Plot::PublicGenes.ensembl_path("mm39", "1", region).should contain("/mus_musculus/1:11-20")
    D4Plot::PublicGenes.ensembl_path("hg38", "1", region).should contain("feature=exon")
  end

  it "requests one extra UCSC entry to distinguish an exact fit from a capped result" do
    get = ->(uri : URI, source : String) {
      source.should eq("UCSC")
      uri.query_params["track"].should eq("knownGene")
      uri.query_params["chrom"].should eq("chr1")
      uri.query_params["start"].should eq("10")
      uri.query_params["end"].should eq("20")
      uri.query_params["maxItemsOutput"].should eq("2")
      %({"knownGene":[{"txStart":10,"txEnd":20,"name":"GENE1"}]})
    }
    region = D4Plot::Region.new("1", 11_u32, 20_u32)
    D4Plot::PublicGenes.fetch("ucsc", "hg38", "chr1", region, 1, get).genes.first.chromosome.should eq("1")
    body = %({"knownGene":[{"txStart":10,"txEnd":20,"name":"GENE1"}],"maxItemsLimit":true})
    fetch_ucsc_genes(body, "hg38", "chr1").notice.should eq(D4Plot.t("annotation.too_many", limit: 10))
  end

  it "converts genePred transcript and exon boundaries into inclusive coordinates" do
    body = %({"knownGene":[{"chrom":"chr1","txStart":10,"txEnd":40,"exonStarts":"10,30,","exonEnds":"20,40,","name":"ENST1","geneName":"GENE1","strand":"+"}]})
    track = fetch_ucsc_genes(body, "hg38", "1")
    gene = track.genes.first
    {gene.chromosome, gene.start1, gene.end1, gene.name, gene.strand}.should eq({"1", 11_u32, 40_u32, "GENE1", "+"})
    gene.exons.should eq([{11_u32, 20_u32}, {31_u32, 40_u32}])
  end

  it "uses a transcript identifier when mm10 knownGene has no gene name" do
    body = %({"knownGene":[{"name":"ENSMUST00000124874.7","chrom":"chr1","strand":"-","txStart":10,"txEnd":40,"exonStarts":"10,30,","exonEnds":"20,40,"}]})
    gene = fetch_ucsc_genes(body, "mm10", "chr1").genes.first
    {gene.name, gene.start1, gene.end1, gene.strand}.should eq({"ENSMUST00000124874.7", 11_u32, 40_u32, "-"})
    gene.exons.should eq([{11_u32, 20_u32}, {31_u32, 40_u32}])
  end

  it "falls back to a complete coordinate pair without mixing UCSC field sets" do
    body = %({"knownGene":[{"txStart":12,"txEnd":null,"chromStart":"10","chromEnd":"40","extra":{},"name":"GENE1"}]})
    gene = fetch_ucsc_genes(body, "hg38", "chr1").genes.first
    {gene.start1, gene.end1}.should eq({11_u32, 40_u32})
    gene.exons.should be_empty

    body = %({"knownGene":[{"txStart":12,"chromEnd":40,"name":"GENE1"}]})
    expect_raises(D4Plot::UCSC::ResponseError, "No valid transcript coordinates") do
      fetch_ucsc_genes(body, "hg38", "chr1")
    end
  end

  it "reads bigGenePred block coordinates and reports a capped response" do
    body = %({"ncbiRefSeq":[{"chromStart":100,"chromEnd":150,"blockSizes":"10,20,","chromStarts":"0,30,","name":"NM_1","geneName":"NM_1","geneName2":"ABC"}]})
    gene = fetch_ucsc_genes(body, "hs1", "chr2").genes.first
    gene.name.should eq("ABC")
    gene.exons.should eq([{101_u32, 110_u32}, {131_u32, 150_u32}])
    fetch_ucsc_genes(body, "hs1", "chr2", 0).notice.should eq(D4Plot.t("annotation.too_many", limit: 0))
  end

  it "uses RefSeq gene symbols for the added species" do
    body = %({"ncbiRefSeq":[{"name":"NM_134645.3","name2":"Zir","txStart":94738,"txEnd":102086,"exonStarts":"94738,100000,","exonEnds":"95000,102086,","strand":"+"}]})
    gene = fetch_ucsc_genes(body, "dm6", "2L").genes.first
    {gene.chromosome, gene.name, gene.start1, gene.end1}.should eq({"2L", "Zir", 94739_u32, 102086_u32})
    gene.exons.should eq([{94739_u32, 95000_u32}, {100001_u32, 102086_u32}])
  end

  it "groups Ensembl transcripts and exons by parent and keeps inclusive coordinates" do
    body = %([{"feature_type":"exon","Parent":"ENST1","start":11,"end":20},{"feature_type":"transcript","id":"ENST1","Parent":"ENSG1","start":10,"end":40,"strand":-1},{"feature_type":"gene","id":"ENSG1","external_name":"GENE1"},{"feature_type":"exon","Parent":"ENST1","start":30,"end":40}])
    track = D4Plot::PublicGenes.parse_ensembl(body, "chr1", 10)
    gene = track.genes.first
    {gene.chromosome, gene.start1, gene.end1, gene.name, gene.strand}.should eq({"chr1", 10_u32, 40_u32, "GENE1", "-"})
    gene.exons.should eq([{11_u32, 20_u32}, {30_u32, 40_u32}])
    D4Plot::PublicGenes.parse_ensembl(body, "chr1", 0).notice.should eq(D4Plot.t("annotation.too_many", limit: 0))
  end
end

describe D4Plot::PublicGeneLoader do
  it "closes a stalled HTTP request before fetching the replacement region" do
    server = TCPServer.new("127.0.0.1", 0)
    origin = "http://127.0.0.1:#{server.local_address.port}"
    reading_first = Channel(Nil).new(1)
    server_error = Channel(Exception?).new(1)
    spawn do
      server.accept do |socket|
        socket.read_timeout = 4.seconds
        request = HTTP::Request.from_io(socket).as(HTTP::Request)
        request.query_params["start"].should eq("0")
        reading_first.send(nil)
        # Don't send headers. The client must release the connection itself.
        socket.read_byte.should be_nil
      end
      server.accept do |socket|
        socket.read_timeout = 4.seconds
        request = HTTP::Request.from_io(socket).as(HTTP::Request)
        request.query_params["start"].should eq("10")
        body = %({"knownGene":[{"txStart":10,"txEnd":20,"name":"NEW"}]})
        socket << "HTTP/1.1 200 OK\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n" << body
      end
      server_error.send(nil)
    rescue ex
      server_error.send(ex)
    end

    get = ->(uri : URI, source : String, cancellation : D4Plot::AnnotationHTTP::Cancellation) {
      D4Plot::AnnotationHTTP.get(URI.parse(origin + uri.request_target), source, cancellation)
    }
    loader = D4Plot::PublicGeneLoader.new(get)
    begin
      loader.submit("ucsc", "hg38", D4Plot::Region.new("chr1", 1_u32, 10_u32), 10)
      select
      when reading_first.receive
      when error = server_error.receive
        raise error || "The first request was never received"
      when timeout(3.seconds)
        raise "Timed out waiting for the first HTTP request"
      end
      latest = loader.submit("ucsc", "hg38", D4Plot::Region.new("chr1", 11_u32, 20_u32), 10)
      await_genes(loader, latest).track.genes.first.name.should eq("NEW")
      if error = server_error.receive
        raise error
      end
    ensure
      loader.close
      server.close
      loader.wait
    end
  end

  it "fetches the same interval again after a repeat request" do
    calls = Atomic(Int32).new(0)
    get = ->(_uri : URI, _source : String, _cancellation : D4Plot::AnnotationHTTP::Cancellation) {
      # HTTPS reads crash Crystal 1.22's isolated event loop. Keep network jobs
      # on the concurrent context even when the fetcher is replaced in tests.
      Fiber::ExecutionContext.current.should be_a(Fiber::ExecutionContext::Concurrent)
      calls.add(1)
      %({"knownGene":[]})
    }
    loader = D4Plot::PublicGeneLoader.new(get)
    begin
      region = D4Plot::Region.new("chr1", 1_u32, 10_u32)
      2.times do
        id = loader.submit("ucsc", "hg38", region, 10)
        await_genes(loader, id).track.notice.should eq(D4Plot.t("annotation.no_overlap"))
      end
      calls.get.should eq(2)
    ensure
      loader.close
      loader.wait
    end
  end

  it "keeps only the latest region and converts communication errors to a visible notice" do
    first_started = Atomic(Bool).new(false)
    get = ->(uri : URI, _source : String, _cancellation : D4Plot::AnnotationHTTP::Cancellation) {
      start0 = uri.query_params["start"].to_i
      if start0 == 0
        first_started.set(true)
        sleep 30.milliseconds
      end
      raise "offline" if start0 == 29
      %({"knownGene":[{"txStart":#{start0},"txEnd":#{uri.query_params["end"]},"name":"NEW"}]})
    }
    loader = D4Plot::PublicGeneLoader.new(get)
    begin
      loader.submit("ucsc", "hg38", D4Plot::Region.new("chr1", 1_u32, 10_u32), 10)
      deadline = Time.instant + 1.second
      until first_started.get
        raise "First public request did not start" if Time.instant >= deadline
        sleep 1.millisecond
      end
      latest = D4Plot::Region.new("chr1", 11_u32, 20_u32)
      id = loader.submit("ucsc", "hg38", latest, 10)
      result = await_genes(loader, id)
      result.request.region.should eq(latest)
      result.track.genes.first.start1.should eq(11_u32)
      id = loader.submit("ucsc", "hg38", D4Plot::Region.new("chr1", 30_u32, 40_u32), 10)
      await_genes(loader, id).track.notice.as(String).should contain("offline")
      id = loader.submit("ucsc", "hg38", D4Plot::Region.new("chr1", 1_u32, 5_000_002_u32), 10)
      await_genes(loader, id).track.notice.should eq(D4Plot.t("annotation.zoom_in"))
    ensure
      loader.close
      loader.wait
    end
  end

  it "discards a stale source response and reports unsupported Ensembl assemblies" do
    started = Atomic(Bool).new(false)
    get = ->(uri : URI, source : String, _cancellation : D4Plot::AnnotationHTTP::Cancellation) {
      if source == "UCSC"
        started.set(true)
        sleep 30.milliseconds
        %({"knownGene":[]})
      else
        uri.host.should eq("rest.ensembl.org")
        uri.request_target.should eq("/overlap/region/homo_sapiens/1:1-10?feature=gene;feature=transcript;feature=exon;content-type=application/json")
        %([{"feature_type":"transcript","id":"ENST1","start":2,"end":9}])
      end
    }
    loader = D4Plot::PublicGeneLoader.new(get)
    begin
      region = D4Plot::Region.new("1", 1_u32, 10_u32)
      loader.submit("ucsc", "hg38", region, 10)
      deadline = Time.instant + 1.second
      until started.get
        raise "First public request did not start" if Time.instant >= deadline
        sleep 1.millisecond
      end
      id = loader.submit("ensembl", "hg38", region, 10)
      result = await_genes(loader, id)
      result.request.source.should eq("ensembl")
      result.track.genes.first.start1.should eq(2_u32)
      id = loader.submit("ensembl", "hs1", region, 10)
      await_genes(loader, id).track.notice.as(String).should contain("UCSC")
      id = loader.submit("ensembl", "mm10", region, 10)
      await_genes(loader, id).track.notice.as(String).should contain("UCSC")
      id = loader.submit("ucsc", "hg38", D4Plot::Region.new("contig1", 1_u32, 10_u32), 10)
      await_genes(loader, id).track.notice.should eq(D4Plot.t("annotation.public_chromosome_unsupported", chromosome: "contig1".inspect))
    ensure
      loader.close
      loader.wait
    end
  end
end
