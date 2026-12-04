require "./annotation"
require "./public_intervals"

module D4Plot
  class AnnotationLaneAllocator
    def initialize(@max_lanes : Int32)
      @lane_ends = [] of UInt32
    end

    def lane_count : Int32
      @lane_ends.size
    end

    def assign(feature : AnnotationFeature) : Int32?
      assign(feature.start1, feature.end1)
    end

    def assign(start1 : UInt32, end1 : UInt32) : Int32?
      @lane_ends.each_with_index do |lane_end, index|
        if start1 > lane_end
          @lane_ends[index] = end1
          return index
        end
      end

      return if @lane_ends.size >= @max_lanes

      @lane_ends << end1
      @lane_ends.size - 1
    end
  end

  # The renderer and pointer inspection share the projected coordinates and
  # lane assignment. Features suppressed by the lane limit aren't hit targets.
  class AnnotationTrackLayout
    alias Track = AnnotationTrack | GeneTrack | PublicIntervalTrack

    COMPACT_HEIGHT = 44.0

    LANE          =  24.0
    HEADER_HEIGHT =  24.0
    HEIGHT        = 144.0

    private HORIZONTAL_TOLERANCE = 3.0
    private VERTICAL_TOLERANCE   = 8.0 # Less than half the lane spacing.

    record Item, feature : AnnotationFeature | GeneModel | PublicInterval, left : Float64, right : Float64, y : Float64 do
      def name : String
        model = feature
        model.is_a?(AnnotationFeature) ? (model.name.try(&.presence) || model.kind) : model.name
      end
    end

    record Hover, layout : AnnotationTrackLayout, items : Array(Item), x : Float64

    record LegendEntry, label : String, color : Int32
    getter legend = [] of LegendEntry

    getter track : Track, left : Float64, top : Float64, width : Float64
    getter items = [] of Item
    getter hidden = 0

    def initialize(@track : Track, @region : Region, @left : Float64, @top : Float64, @width : Float64)
      return if @track.notice || @width <= 0

      lanes = AnnotationLaneAllocator.new(((HEIGHT - HEADER_HEIGHT) / LANE).floor.to_i - 1)
      case track = @track
      when PublicIntervalTrack
        classes = Set(LegendEntry).new
        track.intervals.each do |feature|
          next unless feature.chromosome == @region.chromosome && feature.start1 <= @region.end1 && feature.end1 >= @region.start1
          @items << Item.new(feature, x_for(feature.start1.to_i64 - 1), x_for(feature.end1.to_i64), @top + 36.0)
          if label = feature.legend_class.try(&.presence)
            classes << LegendEntry.new(label, feature.color)
          end
        end
        @legend = classes.to_a.sort_by { |entry| {entry.label, entry.color} }
      when GeneTrack
        track.genes.sort_by { |gene| {gene.start1, gene.end1} }.each { |gene| add(gene, lanes) }
      when AnnotationTrack
        track.features.sort_by { |feature| {feature.start1, feature.end1, feature.kind} }.each { |feature| add(feature, lanes) }
      end
    end

    def height
      @track.is_a?(PublicIntervalTrack) ? COMPACT_HEIGHT : HEIGHT
    end

    # Fit complete swatch/label pairs on one line. Native and SVG renderers
    # supply their own font metrics. Reserve room for the remaining count.
    def each_legend_label(title_width : Float64, measure : Proc(String, Float64), &)
      x = @left + title_width + 16.0
      right = @left + @width
      @legend.each_with_index do |entry, i|
        remaining = @legend.size - i - 1
        label_width = measure.call(entry.label)
        next_x = x + 12.0 + label_width + 12.0
        reserve = remaining > 0 ? 12.0 + measure.call("+#{remaining}") : 0.0
        if next_x - 12.0 + reserve > right
          count = "+#{remaining + 1}"
          yield x, count, nil if x + measure.call(count) <= right
          break
        end
        yield x, entry.label, entry.color
        x = next_x
      end
    end

    def matches?(track : Track, region : Region, left : Float64, top : Float64, width : Float64) : Bool
      @track.same?(track) && @region == region && @left == left && @top == top && @width == width
    end

    def x_for(boundary : Int64) : Float64
      (@left + (boundary - @region.start0).to_f / @region.length * @width).clamp(@left, @left + @width)
    end

    def hover_at(x : Float64, y : Float64) : Hover?
      return unless @left <= x <= @left + @width && @top <= y < @top + height

      exact = [] of Item
      nearby = [] of Item
      @items.each do |item|
        next if (item.y - y).abs > VERTICAL_TOLERANCE
        if item.left <= x <= item.right
          exact << item
        elsif item.left - HORIZONTAL_TOLERANCE <= x <= item.right + HORIZONTAL_TOLERANCE
          nearby << item
        end
      end
      targets = exact.empty? ? nearby : exact
      Hover.new(self, targets, x) unless targets.empty?
    end

    private def add(feature : AnnotationFeature | GeneModel, lanes : AnnotationLaneAllocator) : Nil
      return unless feature.chromosome == @region.chromosome && feature.start1 <= @region.end1 && feature.end1 >= @region.start1

      if lane = lanes.assign(feature.start1, feature.end1)
        x1 = x_for(feature.start1.to_i64 - 1)
        x2 = x_for(feature.end1.to_i64)
        @items << Item.new(feature, x1, x2, @top + HEADER_HEIGHT + 18.0 + lane * LANE)
      else
        @hidden += 1
      end
    end
  end
end
