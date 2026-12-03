require "./axis_spacing"
require "./plot_geometry"
require "./view"

module D4Plot
  module XAxis
    record Tick, position : Int64, x : Float64, label : String, label_left : Float64, label_width : Float64 do
      def label_right : Float64
        label_left + label_width
      end
    end

    private LABEL_GAP       = 10.0
    private IDEAL_INTERVALS =  5.0
    # Largest label allowed by a UInt32 coordinate. A fixed spacing budget
    # keeps the step stable when a pan crosses a digit or unit boundary.
    private LONGEST_INTERIOR_LABEL = "4.294967295 Gb"

    def self.ticks(region : Region, layout : PlotGeometry, canvas_width : Float64, scaled : Bool) : Array(Tick)
      start = region.start1.to_i64
      finish = region.end1.to_i64
      start_x = layout.x_for_base(start, region)
      start_label = endpoint_label(start, scaled)
      if start == finish
        return [endpoint(start, start_x, start_label, 0.0, canvas_width)]
      end

      # Reserve room for both exact endpoints, even when only a few bases are visible.
      middle = canvas_width / 2
      first = endpoint(start, start_x, start_label, 0.0, middle - LABEL_GAP / 2)
      last = endpoint(finish, layout.x_for_base(finish, region), endpoint_label(finish, scaled), middle + LABEL_GAP / 2, canvas_width)
      ticks = [first]

      spacing = estimate_width(LONGEST_INTERIOR_LABEL) + LABEL_GAP
      minimum = Math.max(region.length / IDEAL_INTERVALS, region.length * (spacing / layout.width))
      step = nice_step(minimum.ceil.to_i64)

      # Use chromosome-wide multiples so the grid does not drift when panning.
      position = (start // step + 1) * step
      while position < finish
        x = layout.x_for_base(position, region)
        label = scaled ? DisplayFormat.scaled_position(position, finish) : DisplayFormat.position(position)
        width = estimate_width(label)
        tick = Tick.new(position, x, label, x - width / 2, width)
        if tick.label_left >= ticks.last.label_right + LABEL_GAP && tick.label_right + LABEL_GAP <= last.label_left
          ticks << tick
        end
        position += step
      end
      ticks << last
    end

    private def self.nice_step(minimum : Int64) : Int64
      unit = 1_i64
      while unit * 10 <= minimum
        unit *= 10
      end
      unit * AxisSpacing.factor(minimum / unit, ceiling: true)
    end

    private def self.endpoint(position : Int64, x : Float64, label : String, left : Float64, right : Float64) : Tick
      width = Math.min(estimate_width(label), right - left)
      label_left = (x - width / 2).clamp(left, right - width)
      Tick.new(position, x, label, label_left, width)
    end

    private def self.endpoint_label(position : Int64, scaled : Bool) : String
      number = DisplayFormat.position(position)
      scaled ? D4Plot.t("plot.bases", number: number) : number
    end

    private def self.estimate_width(label : String) : Float64
      # A conservative per-character budget at 11 pt keeps the layout the
      # same in the native renderer and SVG, independent of font metrics.
      4.0 + 7.0 * label.size
    end
  end
end
