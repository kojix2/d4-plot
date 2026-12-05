module D4Plot
  # A genomic range in BED/UCSC coordinates, zero-based and half-open.
  record GenomicSpan, chromosome : String, start0 : UInt32, end0 : UInt32 do
    def overlaps?(other : self) : Bool
      chromosome == other.chromosome && Math.max(start0, other.start0) < Math.min(end0, other.end0)
    end

    def length : Int64
      end0.to_i64 - start0.to_i64
    end
  end
end
