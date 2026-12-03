require "./spec_helper"
require "../src/d4_plot/annotation_renderer"
require "../src/d4_plot/plot_renderer"

describe D4Plot::AnnotationLaneAllocator do
  it "keeps only visible lanes for a dense annotation region" do
    lanes = D4Plot::AnnotationLaneAllocator.new(4)
    overlapping = D4Plot::AnnotationFeature.new("chr1", 1_u32, 10_u32, "gene", nil, nil)

    assignments = Array.new(5_000) { lanes.assign(overlapping) }
    assignments.first(4).should eq([0, 1, 2, 3])
    assignments[4..].all?(Nil).should be_true
    lanes.lane_count.should eq(4)

    later = D4Plot::AnnotationFeature.new("chr1", 11_u32, 20_u32, "gene", nil, nil)
    lanes.assign(later).should eq(0)
    lanes.lane_count.should eq(4)
  end

  it "returns no lane when the annotation area has no room" do
    lanes = D4Plot::AnnotationLaneAllocator.new(0)
    feature = D4Plot::AnnotationFeature.new("chr1", 1_u32, 10_u32, "gene", nil, nil)
    lanes.assign(feature).should be_nil
    lanes.lane_count.should eq(0)
  end
end

describe D4Plot::AnnotationTrackLayout do
  it "finds a gene whose projected width is too small for an inline label" do
    region = D4Plot::Region.new("chr1", 1_u32, 1_000_000_u32)
    gene = D4Plot::GeneModel.new("chr1", 100_001_u32, 100_010_u32, "Tiny", "+", [] of Tuple(UInt32, UInt32))
    layout = D4Plot::AnnotationTrackLayout.new(D4Plot::GeneTrack.new([gene]), region, 82.0, 240.0, 1000.0)
    item = layout.items.first

    (item.right - item.left).should be < 1.0
    layout.hover_at(item.right + 2.0, item.y).not_nil!.items.map(&.name).should eq(["Tiny"])
    layout.hover_at(item.right + 4.0, item.y).should be_nil
  end

  it "uses the Y coordinate to separate loci that overlap on X" do
    region = D4Plot::Region.new("chr1", 1_u32, 100_u32)
    features = [
      D4Plot::AnnotationFeature.new("chr1", 20_u32, 40_u32, "gene", "A", nil),
      D4Plot::AnnotationFeature.new("chr1", 25_u32, 42_u32, "gene", "B", nil),
    ]
    layout = D4Plot::AnnotationTrackLayout.new(D4Plot::AnnotationTrack.features(features), region, 82.0, 240.0, 1000.0)
    first, second = layout.items
    x = (second.left + first.right) / 2

    layout.hover_at(x, first.y).not_nil!.items.map(&.name).should eq(["A"])
    layout.hover_at(x, second.y).not_nil!.items.map(&.name).should eq(["B"])
    layout.hover_at(x, (first.y + second.y) / 2).should be_nil
  end

  it "lists candidates only when same-lane padding is ambiguous, preferring an exact hit" do
    region = D4Plot::Region.new("chr1", 1_u32, 1000_u32)
    first = D4Plot::AnnotationFeature.new("chr1", 201_u32, 202_u32, "gene", "A", nil)
    second = D4Plot::AnnotationFeature.new("chr1", 205_u32, 206_u32, "gene", "B", nil)
    layout = D4Plot::AnnotationTrackLayout.new(D4Plot::AnnotationTrack.features([first, second]), region, 0.0, 240.0, 1000.0)
    y = layout.items.first.y

    layout.hover_at(201.0, y).not_nil!.items.map(&.name).should eq(["A"])
    layout.hover_at(203.0, y).not_nil!.items.map(&.name).should eq(["A", "B"])
  end

  it "ignores offscreen and lane-limited features instead of targeting an edge or a hidden lane" do
    region = D4Plot::Region.new("chr1", 100_u32, 200_u32)
    left = D4Plot::AnnotationFeature.new("chr1", 50_u32, 99_u32, "gene", "Offscreen", nil)
    overlapping = (1..5).map { |i| D4Plot::AnnotationFeature.new("chr1", 120_u32, 140_u32, "gene", i.to_s, nil) }
    layout = D4Plot::AnnotationTrackLayout.new(D4Plot::AnnotationTrack.features([left] + overlapping), region, 82.0, 240.0, 1000.0)
    layout.hidden.should eq(1)
    layout.items.size.should eq(4)
    layout.hover_at(layout.left, layout.items.first.y).should be_nil
    layout.hover_at(layout.items.last.left, layout.items.last.y + D4Plot::AnnotationTrackLayout::LANE).should be_nil
  end
end

describe D4Plot::PlotRenderer do
  it "inspects public and local annotations on their own tracks at the same X coordinate" do
    region = D4Plot::Region.new("chr1", 1_u32, 100_u32)
    feature = D4Plot::AnnotationFeature.new("chr1", 20_u32, 40_u32, "gene", "Local", nil)
    gene = D4Plot::GeneModel.new("chr1", 20_u32, 40_u32, "Public", nil, [] of Tuple(UInt32, UInt32))
    local_track = D4Plot::AnnotationTrack.features([feature])
    public_track = D4Plot::GeneTrack.new([gene])
    renderer = D4Plot::PlotRenderer.new
    stack = D4Plot::StackGeometry.new(900.0, 220.0, 2)
    x = stack.plot(0).x_for_base(30_i64, region)
    y = stack.annotation_top + D4Plot::AnnotationTrackLayout::HEADER_HEIGHT + 18.0

    renderer.annotation_at(x, y, stack, region, local_track, public_track).not_nil!.items.first.name.should eq("Public")
    renderer.annotation_at(x, y + D4Plot::AnnotationTrackLayout::HEIGHT, stack, region, local_track, public_track).not_nil!.items.first.name.should eq("Local")
    renderer.annotation_at(x, y, stack, region, local_track, nil).not_nil!.items.first.name.should eq("Local")
  end
end
