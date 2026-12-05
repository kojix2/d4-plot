require "./spec_helper"
require "../src/d4_plot/assembly_chain"
require "../src/d4_plot/annotation_http"

private def assembly_chain(text : String) : D4Plot::AssemblyChain
  D4Plot::AssemblyChain.read(IO::Memory.new(text))
end

private def chain_span(chromosome, start0, end0)
  D4Plot::GenomicSpan.new(chromosome, start0.to_u32, end0.to_u32)
end

describe D4Plot::AssemblyChain do
  it "clips a half-open query to the aligned blocks on each side of a gap" do
    chain = assembly_chain(<<-CHAIN)
      chain 100 chr1 1000 + 100 200 chr1 1000 + 300 410 1
      50 5 15
      45
      CHAIN
    spans = [] of D4Plot::GenomicSpan
    chain.each_projection(chain_span("chr1", 149, 156)) { |mapping| spans << mapping.span }
    spans.should eq([chain_span("chr1", 349, 350), chain_span("chr1", 365, 366)])
    chain.unique_mapping(chain_span("chr1", 149, 156)).should be_nil
    chain.unique_mapping(chain_span("chr1", 199, 200)).try(&.span).should eq(chain_span("chr1", 409, 410))
    chain.unique_mapping(chain_span("chr1", 200, 201)).should be_nil
  end

  it "maps reverse chains into ascending forward coordinates" do
    chain = assembly_chain("chain 100 chr1 1000 + 100 130 chr2 1000 - 300 330 1\n30\n")
    result = chain.unique_mapping(chain_span("chr1", 102, 108)) || raise "No mapping for reversed interval"
    result.span.should eq(chain_span("chr2", 692, 698))
    result.reverse.should be_true
  end

  it "uses contig names from the chain and applies a filter only if configured" do
    text = <<-CHAIN
      chain 100 scaffold_5 1000 + 100 130 CM0005.2 1000 + 300 330 1
      30

      chain 50 scaffold_5 1000 + 100 130 alternate_5 1000 + 400 430 2
      30
      CHAIN
    span = chain_span("scaffold_5", 102, 108)
    assembly_chain(text).unique_mapping(span).should be_nil
    filtered = D4Plot::AssemblyChain.read(IO::Memory.new(text), chromosome_filter: ->(name : String) { name != "alternate_5" })
    filtered.unique_mapping(span).try(&.span).should eq(chain_span("CM0005.2", 302, 308))
    empty = D4Plot::AssemblyChain.read(IO::Memory.new(text), chromosome_filter: ->(_name : String) { false })
    empty.unique_mapping(span).should be_nil
  end

  it "keeps an earlier enclosing block in searches and rejects multiple placements" do
    chain = assembly_chain(<<-CHAIN)
      chain 100 chr1 1000 + 100 200 chr1 1000 + 300 400 1
      100

      chain 90 chr1 1000 + 110 120 chr1 1000 + 510 520 2
      10

      chain 85 chr1 1000 + 130 140 chr1 1000 + 330 340 3
      10
      CHAIN
    chain.unique_mapping(chain_span("chr1", 112, 115)).should be_nil
    chain.unique_mapping(chain_span("chr1", 132, 135)).try(&.span).should eq(chain_span("chr1", 332, 335))
    chain.unique_mapping(chain_span("chr1", 180, 182)).try(&.span).should eq(chain_span("chr1", 380, 382))
  end

  it "rejects truncated, oversized and out-of-bounds chain records" do
    header = "chain 100 chr1 1000 + 100 130 chr1 1000 + 300 330 1\n"
    ["", "29\n", "31\n", "20 0 11\n10\n", "20 -1 1\n10\n", "1" * 257].each do |body|
      expect_raises(ArgumentError, /Invalid UCSC assembly chain/) { assembly_chain(header + body) }
    end
  end

  it "honors cancellation before parsing" do
    cancellation = D4Plot::AnnotationHTTP::Cancellation.new
    cancellation.cancel
    expect_raises(D4Plot::AnnotationHTTP::Cancelled) do
      D4Plot::AssemblyChain.read(IO::Memory.new, ->cancellation.check!)
    end
  end
end
