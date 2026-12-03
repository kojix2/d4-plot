require "./spec_helper"
require "../src/d4_plot/x_axis"

private def x_ticks(start : UInt32, finish : UInt32, width = 900.0, scaled = false)
  layout = D4Plot::PlotGeometry.new(width, 220.0, 0.0)
  D4Plot::XAxis.ticks(D4Plot::Region.new("chr1", start, finish), layout, width, scaled)
end

describe D4Plot::XAxis do
  it "keeps both chosen endpoints and omits a round label that would overlap one" do
    ticks = x_ticks(1_003_421_u32, 1_081_286_u32)
    ticks.map(&.label).should eq(["1,003,421", "1,020,000", "1,040,000", "1,060,000", "1,081,286"])
    ticks.each_cons_pair { |left, right| left.label_right.should be < right.label_left }
  end

  it "keeps interior ticks anchored to the genome while panning" do
    original = x_ticks(1_003_421_u32, 1_081_286_u32)
    panned = x_ticks(1_007_421_u32, 1_085_286_u32)
    original[1...-1].map(&.position).should eq(panned[1...-1].map(&.position))
    panned[1].x.should be < original[1].x
  end

  it "adapts to a narrow viewport and does not duplicate a single-base range" do
    narrow = x_ticks(1_003_421_u32, 1_081_286_u32, width: 240.0)
    narrow.map(&.position).should eq([1_003_421_i64, 1_081_286_i64])

    near_limit = x_ticks(UInt32::MAX - 1, UInt32::MAX, width: 240.0, scaled: true)
    near_limit.map(&.label).should eq(["4,294,967,294 bp", "4,294,967,295 bp"])
    near_limit[0].label_right.should be < near_limit[1].label_left

    x_ticks(12_u32, 12_u32).map(&.label).should eq(["12"])
  end

  it "uses one scaled unit for interior ticks while keeping exact bp endpoints" do
    ticks = x_ticks(1_003_421_u32, 1_081_286_u32, scaled: true)
    ticks.map(&.label).should eq(["1,003,421 bp", "1.02 Mb", "1.04 Mb", "1.06 Mb", "1,081,286 bp"])
    D4Plot::DisplayFormat.scaled_position(1_234, 10_000).should eq("1.234 kb")
    D4Plot::DisplayFormat.scaled_position(999_800, 1_000_100).should eq("0.9998 Mb")
    D4Plot::DisplayFormat.scaled_position(4_294_967_294_u32, UInt32::MAX).should eq("4.294967294 Gb")
  end
end
