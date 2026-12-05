require "./genomic_span"

module D4Plot
  # UCSC chain coordinates are zero-based and half-open. Keep them that way
  # until an annotation is handed back to the viewer.
  class AssemblyChain
    record Mapping, span : GenomicSpan, reverse : Bool

    private record Block, start0 : UInt32, end0 : UInt32, target_start0 : UInt32, target_id : UInt16, reverse : Bool do
      def map(chromosome : String, first : UInt32, last : UInt32) : Mapping
        left = target_start0 + (reverse ? end0 - last : first - start0)
        Mapping.new(GenomicSpan.new(chromosome, left, left + (last - first)), reverse)
      end
    end

    private class ChromosomeIndex
      getter blocks : Array(Block)
      getter prefix_ends : Array(UInt32)

      def initialize(@blocks : Array(Block))
        @blocks.sort_by!(&.start0)
        last = 0_u32
        @prefix_ends = @blocks.map { |block| last = Math.max(last, block.end0) }
      end
    end

    @indexes : Hash(String, ChromosomeIndex)

    private def initialize(blocks : Hash(String, Array(Block)), @target_names : Array(String))
      @indexes = blocks.transform_values { |entries| ChromosomeIndex.new(entries) }
    end

    def self.read(io : IO, check_cancelled : Proc(Nil) = -> { }, *, chromosome_filter : Proc(String, Bool)? = nil) : self
      reader = Reader.new(io, check_cancelled, chromosome_filter)
      new(reader.read, reader.target_names)
    end

    def each_projection(span : GenomicSpan, & : Mapping ->) : Nil
      each_overlap(span) do |block|
        yield block.map(@target_names[block.target_id], Math.max(span.start0, block.start0), Math.min(span.end0, block.end0))
      end
    end

    # Keep only a single contiguous placement. A cCRE spanning an alignment
    # gap, or with different complete placements, is not a reliable overlay.
    def unique_mapping(span : GenomicSpan) : Mapping?
      result : Mapping? = nil
      each_overlap(span) do |block|
        next unless block.start0 <= span.start0 && span.end0 <= block.end0
        mapped = block.map(@target_names[block.target_id], span.start0, span.end0)
        return if result && result != mapped
        result = mapped
      end
      result
    end

    private def each_overlap(span : GenomicSpan, & : Block ->) : Nil
      return unless span.start0 < span.end0 && (index = @indexes[span.chromosome]?)
      return unless position = index.prefix_ends.bsearch_index { |ending| ending > span.start0 }

      while block = index.blocks[position]?
        break if block.start0 >= span.end0
        yield block if block.end0 > span.start0
        position += 1
      end
    end

    private class Reader
      private record Header, source_name : String, source_start : Int64, source_end : Int64,
        target_name : String, target_size : Int64, target_start : Int64, target_end : Int64, reverse : Bool

      private MAX_LINE = 256
      private MAX_TEXT = 24 * 1024 * 1024
      @bytes_read = 0
      @lines_read = 0
      @target_ids = {} of String => UInt16
      getter target_names = [] of String

      def initialize(@io : IO, @check_cancelled : Proc(Nil), @chromosome_filter : Proc(String, Bool)?); end

      def read : Hash(String, Array(Block))
        blocks = {} of String => Array(Block)
        parsed = false
        @check_cancelled.call
        while line = next_line
          next if line.empty? || line.starts_with?('#')
          read_chain(line.split, blocks)
          parsed = true
        end
        @check_cancelled.call
        invalid unless parsed
        blocks
      end

      private def next_line : String?
        return unless line = @io.gets(MAX_LINE + 1, chomp: true)
        @bytes_read += line.bytesize + 1
        @lines_read += 1
        invalid if line.bytesize > MAX_LINE || @bytes_read > MAX_TEXT
        @check_cancelled.call if @lines_read % 1024 == 0
        line.strip
      end

      private def read_chain(fields, blocks) : Nil
        header = parse_header(fields)
        source, target = header.source_start, header.target_start
        index = indexing_target(header, blocks)

        loop do
          length, gaps = parse_block
          invalid unless length <= Math.min(header.source_end - source, header.target_end - target)
          if index
            entries, target_id = index
            left = header.reverse ? header.target_size - target - length : target
            entries << Block.new(source.to_u32, (source + length).to_u32, left.to_u32, target_id, header.reverse)
          end
          source += length
          target += length
          break unless gaps
          source += gaps[0]
          target += gaps[1]
        end
        invalid unless source == header.source_end && target == header.target_end
      end

      private def parse_header(fields : Array(String)) : Header
        invalid unless fields.size == 13 && fields[0] == "chain" && fields[4] == "+" && {"+", "-"}.includes?(fields[9])
        source, source_end = coordinate(fields[5]), coordinate(fields[6])
        target, target_end, target_size = coordinate(fields[10]), coordinate(fields[11]), coordinate(fields[8])
        invalid unless source < source_end <= coordinate(fields[3]) && target < target_end <= target_size
        Header.new(fields[2], source, source_end, fields[7], target_size, target, target_end, fields[9] == "-")
      end

      private def indexing_target(header, blocks) : Tuple(Array(Block), UInt16)?
        if filter = @chromosome_filter
          return unless filter.call(header.source_name) && filter.call(header.target_name)
        end
        {blocks[header.source_name] ||= [] of Block, target_id(header.target_name)}
      end

      private def target_id(chromosome : String) : UInt16
        @target_ids[chromosome] ||= begin
          invalid if @target_names.size > UInt16::MAX
          id = @target_names.size.to_u16
          @target_names << chromosome
          id
        end
      end

      private def parse_block : Tuple(Int64, Tuple(Int64, Int64)?)
        parts = (next_line || invalid).split
        invalid unless parts.size.in?(1, 3)
        length = coordinate(parts[0])
        invalid unless length > 0
        {length, parts.size == 3 ? {coordinate(parts[1]), coordinate(parts[2])} : nil}
      end

      private def coordinate(text : String) : Int64
        value = text.to_i64?
        invalid unless value && 0 <= value <= UInt32::MAX
        value
      end

      private def invalid : NoReturn
        raise ArgumentError.new("Invalid UCSC assembly chain at line #{@lines_read}")
      end
    end
  end
end
