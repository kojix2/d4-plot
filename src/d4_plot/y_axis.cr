module D4Plot
  # Share the same round-number grid and decimal labels between the native
  # plot and SVG. The plot range itself (including fixed limits) is unchanged.
  module YAxis
    record Tick, value : Float64, label : String

    def self.ticks(range : Tuple(Float64, Float64), height : Float64) : Array(Tick)
      low, high = range
      ticks = [] of Tick
      return ticks unless low.finite? && high.finite? && low < high

      intervals = (height / 30.0).round.to_i.clamp(2, 5)
      span = high - low
      # Avoid overflowing for opposite-signed extremes or losing a subnormal span.
      rough_step = span.finite? ? span / intervals : high / intervals - low / intervals
      rough_step = span if rough_step == 0.0
      exponent = Math.log10(rough_step).floor.to_i.clamp(-323, 308)
      # The integer power can underflow via an overflowing intermediate reciprocal.
      unit = 10.0 ** exponent.to_f64
      ratio = rough_step / unit
      factor = if ratio < Math.sqrt(2.0)
                 1
               elsif ratio < Math.sqrt(10.0)
                 2
               elsif ratio < Math.sqrt(50.0)
                 5
               else
                 10
               end
      factor = 1 unless (unit * factor).finite?
      step = unit * factor

      # Try the neighboring multiples too, then check the actual tick values.
      # This includes decimal endpoints even when division by step rounds up.
      first = (low / step).floor.to_i64
      last = (high / step).ceil.to_i64
      divisor = 10.0 ** -exponent.to_f64 if -308 <= exponent < 0
      (first..last).each do |index|
        multiple = index * factor
        value = divisor ? multiple / divisor : multiple * unit
        next unless low <= value <= high
        next if ticks.last?.try(&.value) == value
        ticks << Tick.new(value, decimal_label(multiple, exponent))
      end
      ticks
    end

    def self.label_size(ticks : Array(Tick), width : Float64) : Float64
      # Decimal labels can be wider than the old %g output. Give long labels
      # room in the gutter without wrapping or changing the plot geometry.
      characters = ticks.max_of?(&.label.size) || 1
      Math.min(11.0, width / (characters * 0.65))
    end

    private def self.decimal_label(multiple : Int64, exponent : Int32) : String
      return "0" if multiple == 0
      digits = multiple.abs.to_s
      whole = digits
      decimal = ""
      if exponent >= 0
        whole += "0" * exponent
      else
        digits = digits.rjust(1 - exponent, '0')
        split = digits.size + exponent
        whole = digits[0, split]
        decimal = digits[split..].rstrip('0')
      end
      whole = whole.reverse.gsub(/(\d{3})(?=\d)/, "\\1,").reverse
      label = decimal.empty? ? whole : "#{whole}.#{decimal}"
      multiple < 0 ? "-#{label}" : label
    end
  end
end
