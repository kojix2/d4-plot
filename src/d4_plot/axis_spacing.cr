module D4Plot
  module AxisSpacing
    private FACTORS = {1, 2, 5, 10}

    # X rounds up to reserve horizontal space for labels. Y chooses the
    # closest factor on a log scale to keep a useful number of grid lines.
    def self.factor(ratio : Float64, *, ceiling : Bool) : Int32
      FACTORS.each_with_index do |factor, index|
        return factor unless next_factor = FACTORS[index + 1]?
        if ceiling ? ratio <= factor : ratio < Math.sqrt(factor * next_factor)
          return factor
        end
      end
      10
    end
  end
end
