require "./spec_helper"
require "../src/d4_plot/y_axis"

describe D4Plot::YAxis do
  it "chooses intervals of 100, 200, or 500 as the range grows" do
    D4Plot::YAxis.ticks({0.0, 550.0}, 128.0).map(&.label).should eq(%w[0 100 200 300 400 500])
    D4Plot::YAxis.ticks({0.0, 1050.0}, 128.0).map(&.label).should eq(["0", "200", "400", "600", "800", "1,000"])
    D4Plot::YAxis.ticks({0.0, 2280.0}, 128.0).map(&.label).should eq(["0", "500", "1,000", "1,500", "2,000"])
  end

  it "uses fewer ticks on compact tracks without inventing new endpoints" do
    ticks = D4Plot::YAxis.ticks({123.0, 1173.0}, 68.0)
    ticks.map(&.label).should eq(["500", "1,000"])
  end

  it "labels negative and fractional ticks in plain decimal, including endpoints" do
    D4Plot::YAxis.ticks({-1050.0, 1050.0}, 128.0).map(&.label).should eq(["-1,000", "-500", "0", "500", "1,000"])
    D4Plot::YAxis.ticks({-0.01, 0.01}, 128.0).map(&.label).should eq(%w[-0.01 -0.005 0 0.005 0.01])
    D4Plot::YAxis.ticks({0.0, 0.3}, 128.0).map(&.label).should eq(%w[0 0.1 0.2 0.3])
  end

  it "keeps ticks finite and distinct even when the span overflows or is subnormal" do
    [{-1e308, 1e308}, {1e308.prev_float, 1e308}, {0.0, 9e-320}].each do |range|
      ticks = D4Plot::YAxis.ticks(range, 128.0)
      ticks.should_not be_empty
      values = ticks.map(&.value)
      values.all? { |value| value.finite? && range[0] <= value <= range[1] }.should be_true
      values.should eq(values.sort.uniq!)
      ticks.all? { |tick| tick.label.matches?(/\A-?[0-9,]+(?:\.[0-9]+)?\z/) }.should be_true
    end
  end
end
